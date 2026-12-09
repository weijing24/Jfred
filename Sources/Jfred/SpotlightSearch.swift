import CoreServices
import Foundation
import JfredCore

/// Spotlight-backed file search for quick search and the `open`, `find`, `in`
/// and `tags` keywords.
///
/// One query runs at a time. A new request stops the running query, which then
/// returns at once, and requests that were waiting behind it are dropped, so the
/// newest request always runs next.
final class SpotlightSearch: @unchecked Sendable {
    static let shared = SpotlightSearch()

    /// Files returned per query: more than the launcher shows after ranking.
    static let hitLimit = 200
    /// Paths resolved per query. Each path costs about 8 µs.
    static let resolveLimit = 1500

    /// How long resolved scope roots are reused. Listing them reads the home
    /// folder and checks every child, which is too slow for every keystroke.
    static let scopeLifetime: TimeInterval = 30

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "dev.jim.jfred.spotlight", qos: .userInitiated)
    private var ticket = 0
    private var running: MDQuery?
    /// Only touched on `queue`.
    private var scopeCache: (key: [String], roots: [String], date: Date)?

    /// Files for `query`, or nil when a newer request or `cancel()` superseded it.
    func search(_ query: FileQuery, preferences: Preferences) async -> [FileHit]? {
        let mine = supersede()
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.run(query, preferences: preferences, ticket: mine))
            }
        }
    }

    /// Stops the running query and drops waiting ones.
    func cancel() {
        _ = supersede()
        _ = supersedeFileFilter()
    }

    /// Spotlight lookup for an Alfred File Filter. A newer call cancels the one
    /// in flight and that call returns nil. Results are capped and the query is
    /// stopped if it runs longer than `timeout`.
    func searchFileFilter(_ spec: FileFilterSpec, limit: Int = 40, timeout: TimeInterval = 0.8) async -> [URL]? {
        let mine = supersedeFileFilter()
        return await withCheckedContinuation { continuation in
            fileFilterQueue.async {
                continuation.resume(returning: self.runFileFilter(spec, limit: limit, timeout: timeout, ticket: mine))
            }
        }
    }

    /// Blocking File Filter lookup for workflow-graph execution. Independent of
    /// the interactive ticket so a keystroke cannot drop an in-graph search.
    func fileFilterURLs(_ spec: FileFilterSpec, limit: Int = 40, timeout: TimeInterval = 1.0) -> [URL] {
        fileFilterQueue.sync {
            self.executeFileFilter(spec, limit: limit, timeout: timeout)
        }
    }

    private let fileFilterQueue = DispatchQueue(label: "dev.jim.jfred.spotlight.filefilter", qos: .userInitiated)
    private var fileFilterTicket = 0
    private var fileFilterRunning: MDQuery?

    private func supersedeFileFilter() -> Int {
        lock.lock()
        defer { lock.unlock() }
        fileFilterTicket += 1
        if let fileFilterRunning { MDQueryStop(fileFilterRunning) }
        return fileFilterTicket
    }

    private func fileFilterIsCurrent(_ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return mine == fileFilterTicket
    }

    private func runFileFilter(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval, ticket mine: Int) -> [URL]? {
        guard fileFilterIsCurrent(mine) else { return nil }
        let urls = executeFileFilter(spec, limit: limit, timeout: timeout)
        return fileFilterIsCurrent(mine) ? urls : nil
    }

    private func executeFileFilter(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) -> [URL] {
        let predicate = Self.fileFilterPredicate(spec)
        let roots = Self.fileFilterScopes(spec)
        guard !roots.isEmpty else { return [] }
        guard let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, roots as CFArray, 0)
        MDQuerySetMaxCount(query, limit)
        lock.lock()
        fileFilterRunning = query
        lock.unlock()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler { MDQueryStop(query) }
        timer.resume()
        _ = MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue))
        timer.cancel()
        lock.lock()
        fileFilterRunning = nil
        lock.unlock()
        defer { MDQueryStop(query) }
        let count = min(MDQueryGetResultCount(query), limit)
        var urls: [URL] = []
        urls.reserveCapacity(count)
        for index in 0..<count {
            guard let path = Self.path(query, index) else { continue }
            if !spec.includeSystem, Self.isSystemPath(path) { continue }
            urls.append(URL(fileURLWithPath: path))
            if urls.count >= limit { break }
        }
        return urls
    }

    static func fileFilterPredicate(_ spec: FileFilterSpec) -> String {
        var clauses: [String] = []
        if !spec.types.isEmpty {
            let types = spec.types
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { "kMDItemContentTypeTree == \"\(SpotlightPredicate.escape($0))\"cd" }
            if !types.isEmpty {
                clauses.append("(" + types.joined(separator: " || ") + ")")
            }
        }
        let query = spec.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            let term = SpotlightPredicate.escape(query)
            clauses.append("(kMDItemDisplayName == \"\(term)*\"cdw || kMDItemFSName == \"\(term)*\"cdw)")
        }
        for (field, raw) in spec.fields {
            let expanded = raw.replacingOccurrences(of: "{query}", with: query)
            let value = expanded.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            let attribute = fileFilterAttribute(field)
            let escaped = SpotlightPredicate.escape(value)
            let pattern = spec.anchorFields ? "\(escaped)*" : "*\(escaped)*"
            clauses.append("\(attribute) == \"\(pattern)\"cd")
        }
        if clauses.isEmpty {
            return "kMDItemFSName == \"*\"cd"
        }
        return clauses.joined(separator: " && ")
    }

    private static func fileFilterAttribute(_ field: String) -> String {
        let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("kMD") { return trimmed }
        return "kMDItem\(trimmed)"
    }

    private static func fileFilterScopes(_ spec: FileFilterSpec) -> [String] {
        let configured = spec.scopes.map { ($0 as NSString).expandingTildeInPath }.filter { $0.hasPrefix("/") }
        if !configured.isEmpty { return configured }
        if spec.includeSystem { return ["/"] }
        let home = NSHomeDirectory()
        return [home, "/Applications", "/System/Applications"]
    }

    private static func isSystemPath(_ path: String) -> Bool {
        if path.hasPrefix("/System/Applications/") || path == "/System/Applications" { return false }
        let prefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/", "/private/"]
        if prefixes.contains(where: { path.hasPrefix($0) }) { return true }
        return path == "/System" || path == "/usr" || path == "/bin" || path == "/sbin" || path == "/Library"
    }

    private func supersede() -> Int {
        lock.lock()
        defer { lock.unlock() }
        ticket += 1
        // Stopping returns a synchronous MDQueryExecute on the worker at once.
        // A query stopped before it starts executes as a no-op.
        if let running { MDQueryStop(running) }
        return ticket
    }

    private func isCurrent(_ mine: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return mine == ticket
    }

    private func run(_ request: FileQuery, preferences: Preferences, ticket mine: Int) -> [FileHit]? {
        guard isCurrent(mine) else { return nil }
        guard let predicate = SpotlightPredicate.make(for: request) else { return [] }
        let roots = scopeRoots(preferences)
        // An empty scope would search the whole Mac; no scope means no files.
        guard !roots.isEmpty else { return [] }
        let attributes = [kMDItemFSName!, kMDItemDisplayName!, kMDItemLastUsedDate!] as CFArray
        guard let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, attributes, nil) else { return [] }
        MDQuerySetSearchScope(query, roots as CFArray, 0)
        MDQuerySetMaxCount(query, request.candidateLimit)

        lock.lock()
        guard mine == ticket else {
            lock.unlock()
            return nil
        }
        running = query
        lock.unlock()
        _ = MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue))
        lock.lock()
        running = nil
        let current = mine == ticket
        lock.unlock()
        defer { MDQueryStop(query) }
        guard current else { return nil }

        let count = MDQueryGetResultCount(query)
        var candidates: [FileCandidate] = []
        candidates.reserveCapacity(count)
        for index in 0..<count {
            let fileName = Self.string(query, kMDItemFSName, index) ?? ""
            let name = Self.string(query, kMDItemDisplayName, index) ?? fileName
            candidates.append(FileCandidate(name: name, fileName: fileName, lastUsed: Self.date(query, kMDItemLastUsedDate, index)))
        }
        let order: [Int]
        switch request.kind {
        case .name:
            order = Search.rankFileCandidates(query: request.text, candidates: candidates, preferences: preferences, now: Date())
        case .content, .tags:
            order = FileRanking.recentFirst(candidates)
        }

        let filter = FileScopeFilter(roots: roots)
        var hits: [FileHit] = []
        var resolved = 0
        for index in order {
            if hits.count >= Self.hitLimit || resolved >= Self.resolveLimit { break }
            resolved += 1
            guard let path = Self.path(query, index), !filter.excludes(path) else { continue }
            if Search.hidesFile(path, kind: request.kind, preferences: preferences) { continue }
            let candidate = candidates[index]
            let name = candidate.name.isEmpty ? (path as NSString).lastPathComponent : candidate.name
            hits.append(FileHit(path: path, name: name, lastUsed: candidate.lastUsed))
        }
        return isCurrent(mine) ? hits : nil
    }

    private func scopeRoots(_ preferences: Preferences) -> [String] {
        let key = [
            preferences.scopeApplications ? "apps" : "",
            preferences.scopeHome ? "home" : "",
            preferences.fileCustomHomeFolder,
        ] + preferences.scopePaths
        if let cache = scopeCache, cache.key == key, Date().timeIntervalSince(cache.date) < Self.scopeLifetime {
            return cache.roots
        }
        let roots = FileSearch.scopeRoots(preferences)
        scopeCache = (key, roots, Date())
        return roots
    }

    /// An attribute requested in `MDQueryCreate`; the query owns the value.
    private static func string(_ query: MDQuery, _ attribute: CFString, _ index: Int) -> String? {
        guard let raw = MDQueryGetAttributeValueOfResultAtIndex(query, attribute, index) else { return nil }
        let value = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        return value as? String
    }

    private static func date(_ query: MDQuery, _ attribute: CFString, _ index: Int) -> Date? {
        guard let raw = MDQueryGetAttributeValueOfResultAtIndex(query, attribute, index) else { return nil }
        let value = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        return value as? Date
    }

    /// Spotlight does not return kMDItemPath as a query value, so read it from the item.
    private static func path(_ query: MDQuery, _ index: Int) -> String? {
        guard let raw = MDQueryGetResultAtIndex(query, index) else { return nil }
        let item = Unmanaged<MDItem>.fromOpaque(UnsafeRawPointer(raw)).takeUnretainedValue()
        guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, path.hasPrefix("/") else { return nil }
        return path
    }
}
