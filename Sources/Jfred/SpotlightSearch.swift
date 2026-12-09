import CoreServices
import Foundation
import JfredCore

/// Cancels one streaming Spotlight query. Safe to call more than once.
final class SpotlightToken: @unchecked Sendable {
    private let lock = NSLock()
    private var canceler: (@Sendable () -> Void)?

    init(cancel: @escaping @Sendable () -> Void = {}) {
        self.canceler = cancel
    }

    func cancel() {
        lock.lock()
        let canceler = self.canceler
        self.canceler = nil
        lock.unlock()
        canceler?()
    }
}

/// The launcher search surface. A test double can stream results without Spotlight.
protocol SpotlightSearching: Sendable {
    func search(_ query: FileQuery, preferences: Preferences) async -> [FileHit]?
    func cancel()
    func streamSearch(
        _ query: FileQuery,
        preferences: Preferences,
        debounceMs: Int,
        onUpdate: @escaping @Sendable ([FileHit], Bool) -> Void
    ) -> SpotlightToken
    func searchFileFilter(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) async -> [URL]?
    func fileFilterURLs(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) -> [URL]
    func streamFileFilter(
        _ spec: FileFilterSpec,
        limit: Int,
        timeout: TimeInterval,
        debounceMs: Int,
        onUpdate: @escaping @Sendable ([URL], Bool) -> Void
    ) -> SpotlightToken
}

/// Spotlight-backed file search for quick search and the `open`, `find`, `in`
/// and `tags` keywords.
///
/// Queries run on a dedicated thread whose run loop is always spinning, so
/// `MDQueryExecute` stays asynchronous and never blocks the main thread.
/// A newer interactive request stops the one in flight. Blocking workflow
/// lookups wait their turn and are not dropped by another blocking lookup.
final class SpotlightSearch: @unchecked Sendable, SpotlightSearching {
    static let shared = SpotlightSearch()

    /// Files returned per query: more than the launcher shows after ranking.
    static let hitLimit = 200
    /// Paths resolved per query. Each path costs about 8 µs.
    static let resolveLimit = 1500
    /// How long resolved scope roots are reused.
    static let scopeLifetime: TimeInterval = 30
    /// Progress notes closer together than this are coalesced.
    static let progressInterval: TimeInterval = 0.05
    /// Emit immediately once the result list grows by this many items.
    static let progressBatch = 40
    /// One-shot searches finish with a partial snapshot if Spotlight never does.
    static let safetyTimeout: TimeInterval = 20

    private let loop = SpotlightLoop()
    private let ticketLock = NSLock()
    private var searchSerial = 0
    private var searchEpoch = 0
    private var filterSerial = 0
    private var filterEpoch = 0
    private var deadSearchTickets: Set<Int> = []
    private var deadFilterTickets: Set<Int> = []

    /// Only touched on the spotlight run-loop thread.
    private var scopeCache: (key: [String], roots: [String], date: Date)?
    private var searchSubscriber: SearchSubscriber?
    private var searchSession: SpotlightSession?
    private var searchDebounce: ScheduledTimer?
    private var filterSubscriber: FilterSubscriber?
    private var filterSession: SpotlightSession?
    private var filterDebounce: ScheduledTimer?
    private var blockedFilters: [FilterJob] = []

    /// Files for `query`, or nil when a newer request or `cancel()` superseded it.
    func search(_ query: FileQuery, preferences: Preferences) async -> [FileHit]? {
        let claim = claimSearch()
        return await withCheckedContinuation { continuation in
            let once = OnceResume(continuation)
            loop.async { [self] in
                self.beginSearch(
                    ticket: claim.ticket,
                    epoch: claim.epoch,
                    query: query,
                    preferences: preferences,
                    debounceMs: 0,
                    liveUpdates: false,
                    onUpdate: { items, isFinal in
                        if isFinal { once.resume(items) }
                    },
                    onSuperseded: { once.resume(nil) }
                )
            }
        }
    }

    /// Stops the running query and drops waiting interactive ones.
    /// A blocking file-filter lookup that has not started yet still runs.
    func cancel() {
        ticketLock.lock()
        searchEpoch += 1
        filterEpoch += 1
        ticketLock.unlock()
        loop.async { [self] in
            self.retireSearch()
            self.retireFilter(superseded: true)
            self.pumpFilters()
        }
    }

    /// Incremental file search. Partial lists arrive while Spotlight gathers,
    /// then a final list on `kMDQueryDidFinishNotification`. Live updates keep
    /// arriving until the token is cancelled or a newer search replaces it.
    @discardableResult
    func streamSearch(
        _ query: FileQuery,
        preferences: Preferences,
        debounceMs: Int = 60,
        onUpdate: @escaping @Sendable ([FileHit], Bool) -> Void
    ) -> SpotlightToken {
        let claim = claimSearch()
        let token = SpotlightToken { [weak self] in
            self?.killSearch(claim.ticket)
        }
        loop.async { [self] in
            self.beginSearch(
                ticket: claim.ticket,
                epoch: claim.epoch,
                query: query,
                preferences: preferences,
                debounceMs: debounceMs,
                liveUpdates: true,
                onUpdate: onUpdate,
                onSuperseded: {}
            )
        }
        return token
    }

    /// Spotlight lookup for an Alfred File Filter. A newer interactive call
    /// cancels the one in flight and that call returns nil.
    func searchFileFilter(_ spec: FileFilterSpec, limit: Int = 40, timeout: TimeInterval = 0.8) async -> [URL]? {
        let claim = claimFilter()
        return await withCheckedContinuation { continuation in
            let once = OnceResume(continuation)
            loop.async { [self] in
                self.beginFilter(
                    FilterJob(
                        delivery: FilterSubscriber(
                            ticket: claim.ticket,
                            epoch: claim.epoch,
                            blocking: false,
                            onUpdate: { urls, isFinal in
                                if isFinal { once.resume(urls) }
                            },
                            onSuperseded: { _ in once.resume(nil) }
                        ),
                        spec: spec,
                        limit: limit,
                        timeout: timeout,
                        debounceMs: 0,
                        liveUpdates: false
                    )
                )
            }
        }
    }

    /// Blocking File Filter lookup for workflow-graph execution. Independent of
    /// the interactive ticket so a keystroke cannot drop an in-graph search
    /// that has not started. The lookup that is already inside Spotlight is
    /// stopped, and this call returns the paths collected so far.
    func fileFilterURLs(_ spec: FileFilterSpec, limit: Int = 40, timeout: TimeInterval = 1.0) -> [URL] {
        if loop.isCurrentThread {
            return inlineFileFilter(spec, limit: limit, timeout: timeout)
        }
        let claim = claimFilter()
        let gate = WaitGate<[URL]>()
        loop.async { [self] in
            self.blockedFilters.append(
                FilterJob(
                    delivery: FilterSubscriber(
                        ticket: claim.ticket,
                        epoch: claim.epoch,
                        blocking: true,
                        onUpdate: { urls, isFinal in
                            if isFinal { gate.finish(urls) }
                        },
                        onSuperseded: { urls in gate.finish(urls) }
                    ),
                    spec: spec,
                    limit: limit,
                    timeout: timeout,
                    debounceMs: 0,
                    liveUpdates: false
                )
            )
            self.pumpFilters()
        }
        return gate.wait(seconds: timeout + 2) ?? []
    }

    /// Incremental File Filter. A newer interactive filter cancels this one.
    @discardableResult
    func streamFileFilter(
        _ spec: FileFilterSpec,
        limit: Int = 40,
        timeout: TimeInterval = 0.8,
        debounceMs: Int = 0,
        onUpdate: @escaping @Sendable ([URL], Bool) -> Void
    ) -> SpotlightToken {
        let claim = claimFilter()
        let token = SpotlightToken { [weak self] in
            self?.killFilter(claim.ticket)
        }
        loop.async { [self] in
            self.beginFilter(
                FilterJob(
                    delivery: FilterSubscriber(
                        ticket: claim.ticket,
                        epoch: claim.epoch,
                        blocking: false,
                        onUpdate: onUpdate,
                        onSuperseded: { _ in }
                    ),
                    spec: spec,
                    limit: limit,
                    timeout: timeout,
                    debounceMs: debounceMs,
                    liveUpdates: true
                )
            )
        }
        return token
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

    private func claimSearch() -> (ticket: Int, epoch: Int) {
        ticketLock.lock()
        defer { ticketLock.unlock() }
        searchSerial += 1
        return (searchSerial, searchEpoch)
    }

    private func claimFilter() -> (ticket: Int, epoch: Int) {
        ticketLock.lock()
        defer { ticketLock.unlock() }
        filterSerial += 1
        return (filterSerial, filterEpoch)
    }

    private func killSearch(_ ticket: Int) {
        ticketLock.lock()
        deadSearchTickets.insert(ticket)
        deadSearchTickets = deadSearchTickets.filter { $0 >= ticket - 64 }
        ticketLock.unlock()
        loop.async { [self] in
            guard self.searchSubscriber?.ticket == ticket else { return }
            self.retireSearch()
        }
    }

    private func killFilter(_ ticket: Int) {
        ticketLock.lock()
        deadFilterTickets.insert(ticket)
        deadFilterTickets = deadFilterTickets.filter { $0 >= ticket - 64 }
        ticketLock.unlock()
        loop.async { [self] in
            guard self.filterSubscriber?.ticket == ticket else { return }
            self.retireFilter(superseded: true)
            self.pumpFilters()
        }
    }

    private func searchIsDead(_ ticket: Int, epoch: Int) -> Bool {
        ticketLock.lock()
        defer { ticketLock.unlock() }
        return epoch != searchEpoch || deadSearchTickets.contains(ticket)
    }

    private func filterIsDead(_ ticket: Int, epoch: Int, blocking: Bool) -> Bool {
        ticketLock.lock()
        defer { ticketLock.unlock() }
        if deadFilterTickets.contains(ticket) { return true }
        if blocking { return false }
        return epoch != filterEpoch
    }

    private func beginSearch(
        ticket: Int,
        epoch: Int,
        query: FileQuery,
        preferences: Preferences,
        debounceMs: Int,
        liveUpdates: Bool,
        onUpdate: @escaping @Sendable ([FileHit], Bool) -> Void,
        onSuperseded: @escaping @Sendable () -> Void
    ) {
        let subscriber = SearchSubscriber(
            ticket: ticket,
            epoch: epoch,
            query: query,
            preferences: preferences,
            liveUpdates: liveUpdates,
            onUpdate: onUpdate,
            onSuperseded: onSuperseded
        )
        guard !searchIsDead(ticket, epoch: epoch) else {
            onSuperseded()
            return
        }
        retireSearch()
        guard !searchIsDead(ticket, epoch: epoch) else {
            onSuperseded()
            return
        }
        searchSubscriber = subscriber
        let delay = max(0, debounceMs)
        guard delay > 0 else {
            openSearch(subscriber)
            return
        }
        searchDebounce = ScheduledTimer(after: Double(delay) / 1000) { [weak self] in
            guard let self else { return }
            self.searchDebounce = nil
            guard self.searchSubscriber === subscriber, !self.searchIsDead(ticket, epoch: epoch) else {
                if self.searchSubscriber === subscriber { self.retireSearch() }
                return
            }
            self.openSearch(subscriber)
        }
    }

    private func retireSearch() {
        searchDebounce?.invalidate()
        searchDebounce = nil
        let subscriber = searchSubscriber
        searchSubscriber = nil
        searchSession?.shutdown()
        searchSession = nil
        if let subscriber, !subscriber.gatheringDone {
            subscriber.gatheringDone = true
            subscriber.onSuperseded()
        }
    }

    private func openSearch(_ subscriber: SearchSubscriber) {
        guard searchSubscriber === subscriber, !searchIsDead(subscriber.ticket, epoch: subscriber.epoch) else {
            retireSearch()
            return
        }
        guard let predicate = SpotlightPredicate.make(for: subscriber.query) else {
            finishSearch([], subscriber: subscriber)
            return
        }
        let roots = scopeRoots(subscriber.preferences)
        guard !roots.isEmpty else {
            finishSearch([], subscriber: subscriber)
            return
        }
        let attributes = [kMDItemFSName!, kMDItemDisplayName!, kMDItemLastUsedDate!] as CFArray
        guard let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, attributes, nil) else {
            finishSearch([], subscriber: subscriber)
            return
        }
        MDQuerySetSearchScope(query, roots as CFArray, 0)
        MDQuerySetMaxCount(query, subscriber.query.candidateLimit)
        var batch = MDQueryGetBatchingParameters(query)
        batch.first_max_ms = 30
        batch.progress_max_ms = 50
        batch.first_max_num = 15
        batch.progress_max_num = 40
        MDQuerySetBatchingParameters(query, batch)
        let session = SpotlightSession(query: query, liveUpdates: subscriber.liveUpdates, owner: self, channel: .search)
        searchSession = session
        session.installObservers()
        session.armSafetyTimeout(subscriber.liveUpdates ? 0 : Self.safetyTimeout)
        let flags: CFOptionFlags = subscriber.liveUpdates ? CFOptionFlags(kMDQueryWantsUpdates.rawValue) : 0
        guard MDQueryExecute(query, flags) else {
            finishSearch([], subscriber: subscriber)
            return
        }
    }

    fileprivate func handleSearchProgress() {
        guard let session = searchSession, !session.closed, let subscriber = searchSubscriber, !subscriber.gatheringDone else { return }
        guard !searchIsDead(subscriber.ticket, epoch: subscriber.epoch) else {
            retireSearch()
            return
        }
        let count = MDQueryGetResultCount(session.query)
        let due = Date().timeIntervalSince(session.lastEmit) >= Self.progressInterval
        let grew = count >= session.lastCount + Self.progressBatch
        if due || grew || session.lastCount == 0 && count > 0 {
            session.cancelThrottle()
            emitSearch(session, subscriber: subscriber, isFinal: false, count: count)
            return
        }
        session.scheduleThrottle { [weak self] in
            guard let self, let session = self.searchSession, let subscriber = self.searchSubscriber, !subscriber.gatheringDone else { return }
            let count = MDQueryGetResultCount(session.query)
            self.emitSearch(session, subscriber: subscriber, isFinal: false, count: count)
        }
    }

    fileprivate func handleSearchFinished() {
        guard let session = searchSession, let subscriber = searchSubscriber, !session.closed else { return }
        session.cancelThrottle()
        session.cancelSafety()
        let items = collectHits(session.query, request: subscriber.query, preferences: subscriber.preferences)
        finishSearch(items, subscriber: subscriber)
    }

    fileprivate func handleSearchSafety() {
        guard let session = searchSession, let subscriber = searchSubscriber, !subscriber.gatheringDone else { return }
        let items = collectHits(session.query, request: subscriber.query, preferences: subscriber.preferences)
        finishSearch(items, subscriber: subscriber)
    }

    private func emitSearch(_ session: SpotlightSession, subscriber: SearchSubscriber, isFinal: Bool, count: Int) {
        guard !session.closed, searchSubscriber === subscriber else { return }
        let items = collectHits(session.query, request: subscriber.query, preferences: subscriber.preferences)
        session.lastEmit = Date()
        session.lastCount = count
        subscriber.onUpdate(items, isFinal)
    }

    private func finishSearch(_ items: [FileHit], subscriber: SearchSubscriber) {
        guard searchSubscriber === subscriber, !subscriber.gatheringDone else { return }
        subscriber.gatheringDone = true
        let live = subscriber.liveUpdates
        subscriber.onUpdate(items, true)
        guard searchSubscriber === subscriber else { return }
        if !live {
            searchSubscriber = nil
            searchSession?.shutdown()
            searchSession = nil
        }
    }

    fileprivate func handleSearchUpdate() {
        guard let session = searchSession, let subscriber = searchSubscriber, subscriber.gatheringDone, !session.closed else {
            handleSearchProgress()
            return
        }
        guard !searchIsDead(subscriber.ticket, epoch: subscriber.epoch) else {
            retireSearch()
            return
        }
        let count = MDQueryGetResultCount(session.query)
        let due = Date().timeIntervalSince(session.lastEmit) >= Self.progressInterval
        let grew = abs(count - session.lastCount) >= Self.progressBatch
        guard due || grew else {
            session.scheduleThrottle { [weak self] in
                self?.handleSearchUpdate()
            }
            return
        }
        session.cancelThrottle()
        emitSearch(session, subscriber: subscriber, isFinal: true, count: count)
    }

    private func beginFilter(_ job: FilterJob) {
        job.delivery.spec = job.spec
        job.delivery.limit = job.limit
        if job.delivery.blocking {
            blockedFilters.append(job)
            pumpFilters()
            return
        }
        guard !filterIsDead(job.delivery.ticket, epoch: job.delivery.epoch, blocking: false) else {
            job.delivery.finishSuperseded([])
            return
        }
        retireFilter(superseded: true)
        guard !filterIsDead(job.delivery.ticket, epoch: job.delivery.epoch, blocking: false) else {
            job.delivery.finishSuperseded([])
            return
        }
        filterSubscriber = job.delivery
        let delay = max(0, job.debounceMs)
        guard delay > 0 else {
            openFilter(job)
            return
        }
        filterDebounce = ScheduledTimer(after: Double(delay) / 1000) { [weak self] in
            guard let self else { return }
            self.filterDebounce = nil
            guard self.filterSubscriber === job.delivery else { return }
            guard !self.filterIsDead(job.delivery.ticket, epoch: job.delivery.epoch, blocking: false) else {
                self.retireFilter(superseded: true)
                self.pumpFilters()
                return
            }
            self.openFilter(job)
        }
    }

    private func pumpFilters() {
        guard filterSession == nil, filterSubscriber == nil, filterDebounce == nil else { return }
        while !blockedFilters.isEmpty {
            let job = blockedFilters.removeFirst()
            if filterIsDead(job.delivery.ticket, epoch: job.delivery.epoch, blocking: true) {
                job.delivery.finishSuperseded([])
                continue
            }
            filterSubscriber = job.delivery
            openFilter(job)
            return
        }
    }

    private func retireFilter(superseded: Bool) {
        filterDebounce?.invalidate()
        filterDebounce = nil
        let subscriber = filterSubscriber
        let partial = filterSession.map { filterSnapshot($0.query, spec: subscriber?.spec ?? FileFilterSpec(), limit: subscriber?.limit ?? 0) } ?? []
        filterSubscriber = nil
        filterSession?.shutdown()
        filterSession = nil
        if superseded, let subscriber {
            subscriber.finishSuperseded(partial)
        }
    }

    private func openFilter(_ job: FilterJob) {
        guard filterSubscriber === job.delivery else { return }
        job.delivery.spec = job.spec
        job.delivery.limit = job.limit
        let predicate = Self.fileFilterPredicate(job.spec)
        let roots = Self.fileFilterScopes(job.spec)
        guard !roots.isEmpty else {
            finishFilter([], subscriber: job.delivery)
            return
        }
        guard let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil) else {
            finishFilter([], subscriber: job.delivery)
            return
        }
        MDQuerySetSearchScope(query, roots as CFArray, 0)
        MDQuerySetMaxCount(query, job.limit)
        var batch = MDQueryGetBatchingParameters(query)
        batch.first_max_ms = 20
        batch.progress_max_ms = 40
        batch.first_max_num = 8
        batch.progress_max_num = 16
        MDQuerySetBatchingParameters(query, batch)
        let session = SpotlightSession(query: query, liveUpdates: job.liveUpdates, owner: self, channel: .filter)
        filterSession = session
        session.installObservers()
        let timeout = job.timeout > 0 ? job.timeout : Self.safetyTimeout
        session.armSafetyTimeout(job.liveUpdates ? max(timeout, Self.safetyTimeout) : timeout)
        let flags: CFOptionFlags = job.liveUpdates ? CFOptionFlags(kMDQueryWantsUpdates.rawValue) : 0
        guard MDQueryExecute(query, flags) else {
            finishFilter([], subscriber: job.delivery)
            return
        }
    }

    fileprivate func handleFilterProgress() {
        guard let session = filterSession, !session.closed, let subscriber = filterSubscriber, !subscriber.gatheringDone else { return }
        let count = MDQueryGetResultCount(session.query)
        let due = Date().timeIntervalSince(session.lastEmit) >= Self.progressInterval
        let grew = count >= session.lastCount + Self.progressBatch
        guard due || grew || (session.lastCount == 0 && count > 0) else {
            session.scheduleThrottle { [weak self] in
                self?.handleFilterProgress()
            }
            return
        }
        session.cancelThrottle()
        let urls = filterSnapshot(session.query, spec: subscriber.spec, limit: subscriber.limit)
        session.lastEmit = Date()
        session.lastCount = count
        subscriber.onUpdate(urls, false)
    }

    fileprivate func handleFilterFinished() {
        guard let session = filterSession, let subscriber = filterSubscriber, !subscriber.gatheringDone, !session.closed else { return }
        session.cancelThrottle()
        if !session.liveUpdates { session.cancelSafety() }
        let urls = filterSnapshot(session.query, spec: subscriber.spec, limit: subscriber.limit)
        finishFilter(urls, subscriber: subscriber)
    }

    fileprivate func handleFilterSafety() {
        guard let subscriber = filterSubscriber else { return }
        if subscriber.gatheringDone {
            filterSubscriber = nil
            filterSession?.shutdown()
            filterSession = nil
            pumpFilters()
            return
        }
        handleFilterFinished()
    }

    fileprivate func handleFilterUpdate() {
        guard let subscriber = filterSubscriber, subscriber.gatheringDone else {
            handleFilterProgress()
            return
        }
        guard let session = filterSession, !session.closed else { return }
        let count = MDQueryGetResultCount(session.query)
        guard Date().timeIntervalSince(session.lastEmit) >= Self.progressInterval || abs(count - session.lastCount) >= Self.progressBatch else {
            session.scheduleThrottle { [weak self] in
                self?.handleFilterUpdate()
            }
            return
        }
        session.cancelThrottle()
        let urls = filterSnapshot(session.query, spec: subscriber.spec, limit: subscriber.limit)
        session.lastEmit = Date()
        session.lastCount = count
        subscriber.onUpdate(urls, true)
    }

    private func finishFilter(_ urls: [URL], subscriber: FilterSubscriber) {
        guard filterSubscriber === subscriber, !subscriber.gatheringDone else { return }
        subscriber.gatheringDone = true
        let live = filterSession?.liveUpdates ?? false
        subscriber.onUpdate(urls, true)
        guard filterSubscriber === subscriber else { return }
        if !live {
            filterSubscriber = nil
            filterSession?.shutdown()
            filterSession = nil
            pumpFilters()
        }
    }

    /// Used only when a workflow lookup is already on the spotlight thread.
    private func inlineFileFilter(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) -> [URL] {
        let predicate = Self.fileFilterPredicate(spec)
        let roots = Self.fileFilterScopes(spec)
        guard !roots.isEmpty, let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, roots as CFArray, 0)
        MDQuerySetMaxCount(query, limit)
        let stop = QueryStop(query)
        let timer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { _ in
            stop.perform()
        }
        _ = MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue))
        timer.invalidate()
        defer { MDQueryStop(query) }
        return filterSnapshot(query, spec: spec, limit: limit)
    }

    private func collectHits(_ query: MDQuery, request: FileQuery, preferences: Preferences) -> [FileHit] {
        MDQueryDisableUpdates(query)
        defer { MDQueryEnableUpdates(query) }
        let count = MDQueryGetResultCount(query)
        guard count > 0 else { return [] }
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
        let roots = scopeRoots(preferences)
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
        return hits
    }

    private func filterSnapshot(_ query: MDQuery, spec: FileFilterSpec, limit: Int) -> [URL] {
        guard limit > 0 else { return [] }
        MDQueryDisableUpdates(query)
        defer { MDQueryEnableUpdates(query) }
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

private final class QueryStop: @unchecked Sendable {
    let query: MDQuery
    init(_ query: MDQuery) { self.query = query }
    func perform() { MDQueryStop(query) }
}

private enum SpotlightChannel {
    case search
    case filter
}

/// One asynchronous `MDQuery`. Touched only on the spotlight run-loop thread.
private final class SpotlightSession: @unchecked Sendable {
    let query: MDQuery
    let liveUpdates: Bool
    let channel: SpotlightChannel
    weak var owner: SpotlightSearch?
    var closed = false
    var observersInstalled = false
    var lastEmit = Date.distantPast
    var lastCount = 0
    private var throttle: ScheduledTimer?
    private var safety: ScheduledTimer?

    init(query: MDQuery, liveUpdates: Bool, owner: SpotlightSearch, channel: SpotlightChannel) {
        self.query = query
        self.liveUpdates = liveUpdates
        self.owner = owner
        self.channel = channel
    }

    func installObservers() {
        let center = CFNotificationCenterGetLocalCenter()
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let object = Unmanaged.passUnretained(query).toOpaque()
        let callback: CFNotificationCallback = { _, observer, name, _, _ in
            guard let observer else { return }
            Unmanaged<SpotlightSession>.fromOpaque(observer).takeUnretainedValue().handle(name)
        }
        for name in [kMDQueryProgressNotification!, kMDQueryDidUpdateNotification!, kMDQueryDidFinishNotification!] {
            CFNotificationCenterAddObserver(center, observer, callback, name, object, .deliverImmediately)
        }
        observersInstalled = true
    }

    func handle(_ name: CFNotificationName?) {
        guard !closed, let name, let owner else { return }
        let raw = name.rawValue
        if CFStringCompare(raw, kMDQueryDidFinishNotification, []) == .compareEqualTo {
            if channel == .search { owner.handleSearchFinished() } else { owner.handleFilterFinished() }
        } else if CFStringCompare(raw, kMDQueryDidUpdateNotification, []) == .compareEqualTo {
            if channel == .search { owner.handleSearchUpdate() } else { owner.handleFilterUpdate() }
        } else if CFStringCompare(raw, kMDQueryProgressNotification, []) == .compareEqualTo {
            if channel == .search { owner.handleSearchProgress() } else { owner.handleFilterProgress() }
        }
    }

    func scheduleThrottle(_ body: @escaping @Sendable () -> Void) {
        guard throttle == nil, !closed else { return }
        throttle = ScheduledTimer(after: SpotlightSearch.progressInterval) { [weak self] in
            self?.throttle = nil
            body()
        }
    }

    func cancelThrottle() {
        throttle?.invalidate()
        throttle = nil
    }

    func armSafetyTimeout(_ seconds: TimeInterval) {
        guard seconds > 0 else { return }
        safety = ScheduledTimer(after: seconds) { [weak self] in
            guard let self, !self.closed else { return }
            self.safety = nil
            if self.channel == .search {
                self.owner?.handleSearchSafety()
            } else {
                self.owner?.handleFilterSafety()
            }
        }
    }

    func cancelSafety() {
        safety?.invalidate()
        safety = nil
    }

    func shutdown() {
        guard !closed else { return }
        closed = true
        cancelThrottle()
        cancelSafety()
        if observersInstalled {
            observersInstalled = false
            CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetLocalCenter(), Unmanaged.passUnretained(self).toOpaque())
        }
        MDQueryDisableUpdates(query)
        MDQueryStop(query)
        MDQueryEnableUpdates(query)
    }
}

private final class SearchSubscriber: @unchecked Sendable {
    let ticket: Int
    let epoch: Int
    let query: FileQuery
    let preferences: Preferences
    let liveUpdates: Bool
    var gatheringDone = false
    let onUpdate: @Sendable ([FileHit], Bool) -> Void
    let onSuperseded: @Sendable () -> Void

    init(
        ticket: Int,
        epoch: Int,
        query: FileQuery,
        preferences: Preferences,
        liveUpdates: Bool,
        onUpdate: @escaping @Sendable ([FileHit], Bool) -> Void,
        onSuperseded: @escaping @Sendable () -> Void
    ) {
        self.ticket = ticket
        self.epoch = epoch
        self.query = query
        self.preferences = preferences
        self.liveUpdates = liveUpdates
        self.onUpdate = onUpdate
        self.onSuperseded = onSuperseded
    }
}

private final class FilterSubscriber: @unchecked Sendable {
    let ticket: Int
    let epoch: Int
    let blocking: Bool
    var spec = FileFilterSpec()
    var limit = 0
    var gatheringDone = false
    let onUpdate: @Sendable ([URL], Bool) -> Void
    let onSuperseded: @Sendable ([URL]) -> Void

    init(
        ticket: Int,
        epoch: Int,
        blocking: Bool,
        onUpdate: @escaping @Sendable ([URL], Bool) -> Void,
        onSuperseded: @escaping @Sendable ([URL]) -> Void
    ) {
        self.ticket = ticket
        self.epoch = epoch
        self.blocking = blocking
        self.onUpdate = onUpdate
        self.onSuperseded = onSuperseded
    }

    func finishSuperseded(_ urls: [URL]) {
        guard !gatheringDone else { return }
        gatheringDone = true
        onSuperseded(urls)
    }
}

private struct FilterJob {
    var delivery: FilterSubscriber
    var spec: FileFilterSpec
    var limit: Int
    var timeout: TimeInterval
    var debounceMs: Int
    var liveUpdates: Bool
}

private final class OnceResume<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }
}

private final class WaitGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var value: T?
    private var fired = false

    func finish(_ value: T) {
        lock.lock()
        if fired {
            lock.unlock()
            return
        }
        fired = true
        self.value = value
        lock.unlock()
        semaphore.signal()
    }

    func wait(seconds: TimeInterval) -> T? {
        guard semaphore.wait(timeout: .now() + seconds) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private final class ScheduledTimer {
    private var timer: CFRunLoopTimer?
    private var box: TimerBox?

    init(after seconds: TimeInterval, _ body: @escaping @Sendable () -> Void) {
        let box = TimerBox(body)
        var context = CFRunLoopTimerContext()
        context.info = Unmanaged.passUnretained(box).toOpaque()
        let fire = CFAbsoluteTimeGetCurrent() + seconds
        guard let timer = CFRunLoopTimerCreate(kCFAllocatorDefault, fire, 0, 0, 0, { _, info in
            guard let info else { return }
            Unmanaged<TimerBox>.fromOpaque(info).takeUnretainedValue().fire()
        }, &context) else { return }
        self.box = box
        self.timer = timer
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
    }

    func invalidate() {
        if let timer {
            CFRunLoopTimerInvalidate(timer)
        }
        timer = nil
        box = nil
    }
}

private final class TimerBox: @unchecked Sendable {
    let fire: @Sendable () -> Void
    init(_ fire: @escaping @Sendable () -> Void) { self.fire = fire }
}

/// Background thread that runs `CFRunLoop` so asynchronous metadata queries can deliver.
private final class SpotlightLoop: @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [@Sendable () -> Void] = []
    private var source: CFRunLoopSource?
    private var runLoop: CFRunLoop?
    private var thread: Thread?
    private let ready = DispatchSemaphore(value: 0)
    private var started = false

    var isCurrentThread: Bool {
        lock.lock()
        let thread = self.thread
        lock.unlock()
        return thread != nil && Thread.current == thread
    }

    func async(_ job: @escaping @Sendable () -> Void) {
        startIfNeeded()
        lock.lock()
        jobs.append(job)
        let source = self.source
        let runLoop = self.runLoop
        lock.unlock()
        if let source { CFRunLoopSourceSignal(source) }
        if let runLoop { CFRunLoopWakeUp(runLoop) }
    }

    private func startIfNeeded() {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        lock.unlock()
        let thread = Thread { [self] in
            self.run()
        }
        thread.name = "Jfred spotlight"
        thread.qualityOfService = .userInitiated
        lock.lock()
        self.thread = thread
        lock.unlock()
        thread.start()
        ready.wait()
    }

    private func run() {
        let loop = CFRunLoopGetCurrent()
        var context = CFRunLoopSourceContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        context.perform = { info in
            guard let info else { return }
            Unmanaged<SpotlightLoop>.fromOpaque(info).takeUnretainedValue().drain()
        }
        let source = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
        if let source {
            CFRunLoopAddSource(loop, source, .commonModes)
        }
        lock.lock()
        self.source = source
        self.runLoop = loop
        lock.unlock()
        ready.signal()
        CFRunLoopRun()
    }

    private func drain() {
        while true {
            lock.lock()
            let job = jobs.isEmpty ? nil : jobs.removeFirst()
            lock.unlock()
            guard let job else { return }
            job()
        }
    }
}
