import Foundation

public enum Search {
    /// Matches kept for the launcher. The window shows a shorter viewport and scrolls.
    public static let resultLimit = 40

    public static func results(for raw: String, context: SearchContext) -> [SearchResult] {
        if context.clipboardViewerMode {
            return clipboardViewerRows(clipQuery: raw.trimmingCharacters(in: .whitespacesAndNewlines), context: context)
        }
        if raw.hasPrefix(" "), context.preferences.quickSearchEnabled {
            return cap(fileResults(query: raw.trimmingCharacters(in: .whitespacesAndNewlines), context: context), context: context)
        }
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return defaultEmptyResults(context: context)
        }
        if let forced = context.forcedResults {
            return Array(forced.prefix(12))
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !context.preferences.terminalPrefix.isEmpty, trimmed.hasPrefix(context.preferences.terminalPrefix) {
            let command = String(trimmed.dropFirst(context.preferences.terminalPrefix.count)).trimmingCharacters(in: .whitespaces)
            return [make(
                id: "term:\(command)",
                title: command.isEmpty ? "Run in Terminal" : command,
                subtitle: "Run in \(context.preferences.terminalApp)",
                icon: "symbol:terminal",
                kind: "terminal",
                payload: command,
                category: "action",
                score: 2
            )]
        }
        let prefs = context.preferences
        func keywordQuery(_ keyword: String, enabled: Bool) -> String? {
            guard enabled else { return nil }
            return fileKeywordArgument(keyword, in: raw)
        }
        if let openQuery = keywordQuery(prefs.fileOpenKeyword, enabled: prefs.fileOpenEnabled)
            ?? keywordQuery(prefs.fileFindKeyword, enabled: prefs.fileFindEnabled) {
            let rows = fileResults(query: openQuery, context: context)
            return Array(rows.prefix(max(1, prefs.fileSearchMax)))
        }
        if let inside = keywordQuery(prefs.fileInsideKeyword, enabled: prefs.fileInsideEnabled) {
            return spotlightFileResults(FileQuery(kind: .content, text: inside), context: context, limit: prefs.fileSearchMax)
        }
        if let tags = keywordQuery(prefs.fileTagsKeyword, enabled: prefs.fileTagsEnabled) {
            return spotlightFileResults(FileQuery(kind: .tags, text: tags), context: context, limit: prefs.fileSearchMax)
        }
        if let volume = volumeValue(trimmed) {
            return [make(
                id: "sys:volume:\(volume)",
                title: "Set Volume to \(volume)",
                subtitle: "Output volume",
                icon: "symbol:speaker.wave.2",
                kind: "system",
                payload: "volume:\(volume)",
                category: "action",
                score: 2
            )]
        }

        if let viewer = clipboardViewerResults(for: trimmed, context: context) {
            return viewer
        }

        var found: [SearchResult] = []
        // Web keywords rank with everything else. Exact keyword hits use a high
        // score and band so they stay near the top without hiding apps or workflows.
        found.append(contentsOf: mergedWebKeywords(for: trimmed, context: context))
        if context.preferences.calculatorEnabled, Calculator.allows(trimmed, advanced: context.preferences.calculatorAdvanced), let value = Calculator.evaluate(trimmed) {
            let text = Calculator.format(value, useGroupingSeparator: context.preferences.calculatorUseGroupingSeparator)
            found.append(make(
                id: "calc:\(text)",
                title: text,
                subtitle: "Calculator  ·  \(trimmed)",
                icon: "symbol:plus.forwardslash.minus",
                kind: "calculation",
                payload: text,
                category: "general",
                score: 1.8
            ))
        }
        if let conversion = Units.convert(trimmed) {
            found.append(make(
                id: "unit:\(conversion.text)",
                title: conversion.text,
                subtitle: "Unit Converter  ·  \(trimmed)",
                icon: "symbol:ruler",
                kind: "calculation",
                payload: conversion.text,
                category: "general",
                score: 1.75
            ))
        }
        if context.preferences.dictionaryEnabled, context.preferences.dictionaryDefineEnabled, let word = argument(of: context.preferences.dictionaryDefineKeyword, in: trimmed) {
            let subtitle = context.definition?.replacingOccurrences(of: "\n", with: " ") ?? "Open Dictionary"
            found.append(make(
                id: "dict:\(word)",
                title: word.isEmpty ? "Dictionary" : word,
                subtitle: String(subtitle.prefix(180)),
                icon: "symbol:character.book.closed",
                kind: "dictionary",
                payload: word,
                category: "general",
                score: 1.7
            ))
        }
        if context.preferences.dictionaryEnabled, context.preferences.dictionarySpellEnabled, let word = argument(of: context.preferences.dictionarySpellKeyword, in: trimmed), !word.isEmpty {
            for (index, suggestion) in context.spellSuggestions.enumerated() {
                let title = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { continue }
                found.append(make(
                    id: "spell:\(index):\(title)",
                    title: title,
                    subtitle: "Spelling  ·  \(word)",
                    icon: "symbol:textformat.abc",
                    kind: "spelling",
                    payload: title,
                    category: "general",
                    score: 1.66 - Double(index) * 0.01
                ))
            }
        }

        let needle = trimmed
        // Match against prepared keys first and build a row only for a hit.
        var index = context.index ?? SearchIndex()
        index.refresh(for: context)
        let query = MatchQuery(needle)

        for (app, entry) in zip(index.apps.records, index.apps.entries) where entry.included {
            guard let match = keptMatch(query, entry.keys) else { continue }
            found.append(make(
                id: "app:\(app.path)",
                title: app.name,
                subtitle: app.path,
                icon: "file:\(app.path)",
                kind: "app",
                payload: app.path,
                category: "general",
                score: match.score,
                tier: match.tier
            ))
        }
        for (place, key) in zip(index.places.records, index.places.entries) {
            guard let match = keptMatch(query, [key]) else { continue }
            found.append(make(
                id: "place:\(place.id)",
                title: place.name,
                subtitle: place.id == "computer" ? "Open Computer in Finder" : place.path,
                icon: place.path.isEmpty ? "symbol:desktopcomputer" : "file:\(place.path)",
                kind: "place",
                payload: place.id,
                category: "navigation",
                score: match.score,
                tier: match.tier
            ))
        }
        if context.preferences.systemSettingsEnabled, !query.folded.isEmpty {
            for (setting, key) in zip(index.settings.records, index.settings.entries) where key.folded.contains(query.folded) {
                guard let match = keptMatch(query, [key]) else { continue }
                found.append(make(
                    id: "set:\(setting.id)",
                    title: setting.name,
                    subtitle: "System Settings",
                    icon: "symbol:gearshape",
                    kind: "settings",
                    payload: setting.url,
                    category: "general",
                    score: match.score,
                    tier: match.tier
                ))
            }
        }
        if context.preferences.snippetsEnabled {
            for (snippet, entry) in zip(index.snippets.records, index.snippets.entries) {
                let snippetKeys: [MatchKey]
                switch context.preferences.snippetMatching {
                case "name": snippetKeys = [entry.name]
                case "keyword": snippetKeys = [entry.keyword]
                default: snippetKeys = [entry.name, entry.keyword]
                }
                let floor: Double? = query.folded == entry.keyword.folded ? 1.55 : nil
                guard let match = keptMatch(query, snippetKeys, floor: floor) else { continue }
                let snippetSubtitle = context.preferences.snippetShowKeywordInResult
                    ? snippet.keyword + "  ·  " + snippet.text.replacingOccurrences(of: "\n", with: " ")
                    : snippet.text.replacingOccurrences(of: "\n", with: " ")
                found.append(make(
                    id: "snip:\(snippet.id.uuidString)",
                    title: snippet.name,
                    subtitle: snippetSubtitle,
                    icon: "symbol:text.quote",
                    kind: "snippet",
                    payload: snippet.id.uuidString,
                    category: "expansion",
                    score: match.score,
                    tier: match.tier
                ))
            }
        }
        for (command, entry) in zip(SystemCommand.all, SearchIndex.commands) {
            if context.preferences.systemDisabled.contains(command.id) { continue }
            if command.id == "ejectall", !context.preferences.ejectAllEnabled { continue }
            let commandKeys: [MatchKey]
            if let custom = context.preferences.systemKeywords[command.id] {
                commandKeys = [index.systemKeywords[command.id] ?? MatchKey(custom), entry.title]
            } else {
                commandKeys = entry.titleAndKeywords
            }
            guard let match = keptMatch(query, commandKeys) else { continue }
            found.append(make(
                id: "sys:\(command.id)",
                title: command.title,
                subtitle: command.subtitle,
                icon: "symbol:\(command.symbol)",
                kind: "system",
                payload: command.id,
                category: command.category,
                score: match.score,
                tier: match.tier
            ))
        }
        let workflowHits = WorkflowEngine.matches(query: needle, workflows: context.workflows)
        let workflowHitIDs = Set(workflowHits.map { $0.workflow.id })
        for hit in workflowHits {
            let completed = matchKeyword(hit.invocation.keyword, in: needle, attached: !hit.input.withSpace) != nil
            let keys = [MatchKey(hit.workflow.name), MatchKey(hit.invocation.keyword)]
            let field = keptMatch(query, keys)
            // A finished keyword stays beside web and app hits. A keyword the
            // query only prefixes keeps the ordinary name/keyword score.
            let score = completed ? 1.72 : (field?.score ?? 0.9)
            let tier = completed ? 0 : (field?.tier ?? 1)
            found.append(make(
                id: "complete:\(hit.workflow.id.uuidString):\(hit.input.id.uuidString)",
                title: hit.workflow.name,
                subtitle: hit.invocation.keyword,
                icon: hit.workflow.resolvedIcon().resource,
                kind: "complete",
                payload: hit.invocation.keyword + " ",
                category: "action",
                score: score,
                tier: tier
            ))
        }
        for (workflow, entry) in zip(index.workflows.records, index.workflows.entries) where workflow.enabled && !workflowHitIDs.contains(workflow.id) {
            guard let match = keptMatch(query, entry.keys) else { continue }
            // Icon lookup checks the disk; do it only for rows that match.
            found.append(make(
                id: "complete:\(workflow.id.uuidString)",
                title: workflow.name,
                subtitle: entry.keyword,
                icon: workflow.resolvedIcon().resource,
                kind: "complete",
                payload: entry.keyword + " ",
                category: "action",
                score: match.score,
                tier: match.tier
            ))
        }
        let bookmarkMode = context.preferences.bookmarkResultMode
        var bookmarkNeedle = needle
        var showBookmarks = bookmarkMode == "default"
        if bookmarkMode == "keyword" {
            let keyword = context.preferences.bookmarkKeyword.lowercased()
            if !keyword.isEmpty, needle.lowercased().hasPrefix(keyword + " ") {
                showBookmarks = true
                bookmarkNeedle = String(needle.dropFirst(keyword.count + 1)).trimmingCharacters(in: .whitespaces)
            }
        }
        if showBookmarks, bookmarkNeedle.count >= 2 {
            let bookmarkQuery = bookmarkNeedle == needle ? query : MatchQuery(bookmarkNeedle)
            for (link, keys) in zip(index.links.records, index.links.entries) {
                guard let match = keptMatch(bookmarkQuery, keys, dampen: 0.88) else { continue }
                found.append(make(
                    id: "link:\(link.id)",
                    title: link.title.isEmpty ? link.url : link.title,
                    subtitle: link.source + "  ·  " + link.url,
                    icon: "symbol:bookmark",
                    kind: "url",
                    payload: link.url,
                    category: "navigation",
                    score: match.score,
                    tier: match.tier
                ))
            }
        }
        if context.preferences.clipboardEnabled, context.preferences.clipboardClearKeywordEnabled,
           let cleared = clearKeywordQuery(trimmed, keyword: context.preferences.clipboardClearKeyword) {
            let title = cleared == nil ? "Clear All Clipboard History" : "Clear Clipboard History (last \(cleared!) minutes)"
            found.append(make(
                id: "clipclear:\(cleared.map(String.init) ?? "all")",
                title: title,
                subtitle: "Clear Jfred's clipboard history",
                icon: "symbol:trash",
                kind: "clipclear",
                payload: cleared.map(String.init) ?? "all",
                category: "clipboard",
                score: 2
            ))
        }
        if context.preferences.onePasswordEnabled {
            for (item, key) in zip(index.opItems.records, index.opItems.entries) {
                guard let match = keptMatch(query, [key]) else { continue }
                found.append(make(
                    id: "op:\(item.id)",
                    title: item.name,
                    subtitle: "1Password",
                    icon: "symbol:key",
                    kind: "copy",
                    payload: item.path,
                    category: "action",
                    score: match.score,
                    tier: match.tier
                ))
            }
        }
        let direct = directURL(for: trimmed)
        if let direct {
            found.append(make(
                id: "directurl:\(direct.url)",
                title: "Open URL ‘\(direct.url)’",
                subtitle: direct.url,
                icon: directURLSymbol(forScheme: direct.scheme),
                kind: "url",
                payload: direct.url,
                category: "navigation",
                score: 2.3
            ))
        }
        if query.folded.count >= 2 {
            appendURLHistory(&found, directURL: direct?.url, query: query, index: index)
        }
        appendBrowserHistory(&found, trimmed: trimmed, query: query, context: context, index: index)

        let primaryCount = found.filter { $0.tier <= 2 }.count
        if primaryCount < 6, query.folded.count >= 2 {
            let loose = fuzzyRecall(
                query: query,
                context: context,
                index: index,
                excluding: Set(found.map(\.id)),
                bookmarks: showBookmarks,
                bookmarkQuery: bookmarkNeedle == needle ? query : MatchQuery(bookmarkNeedle)
            )
            found.append(contentsOf: loose)
        }

        let ranked = sortRows(rankRows(found, query: needle, context: context))
        if context.preferences.fallbackMode == "always" {
            let head = ranked.prefix(resultLimit).map(\.row)
            return Array((head + fallbacks(for: trimmed, context: context, score: 0.2)).prefix(resultLimit + 3))
        }
        if ranked.isEmpty && context.preferences.fallbackMode != "never" {
            return cap(fallbacks(for: trimmed, context: context, score: 1), query: needle, context: context)
        }
        return cap(ranked: ranked)
    }

    public static func wantsFiles(raw: String, preferences: Preferences) -> Bool {
        if raw.hasPrefix(" "), preferences.quickSearchEnabled { return true }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let keywords = [
            (preferences.fileOpenKeyword, preferences.fileOpenEnabled),
            (preferences.fileFindKeyword, preferences.fileFindEnabled),
        ]
        for (keyword, enabled) in keywords where enabled {
            if fileKeywordArgument(keyword, in: raw) != nil { return true }
        }
        if preferences.searchAllFileTypes && trimmed.count >= 3 { return true }
        let extras = preferences.extraFolders || preferences.extraDocuments || preferences.extraText || preferences.extraImages || preferences.extraArchives || preferences.extraScripts
        return extras && trimmed.count >= 3
    }

    /// File-name and Spotlight queries. Their rows replace the app ranking, so the
    /// launcher must not publish that ranking while the lookup is still running.
    public static func exclusiveSlowQuery(raw: String, preferences: Preferences) -> Bool {
        fileQuery(raw: raw, preferences: preferences) != nil
    }

    /// The Spotlight lookup a query needs: quick file search (a leading space),
    /// the `open` and `find` keywords (file names), `in` (file contents) or
    /// `tags`. The text is empty while only the prefix or keyword is typed. Nil
    /// for every other query. Checks the keywords in the order `results` does.
    public static func fileQuery(raw: String, preferences: Preferences) -> FileQuery? {
        if raw.hasPrefix(" "), preferences.quickSearchEnabled {
            return FileQuery(kind: .name, text: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let keywords: [(String, Bool, FileQuery.Kind)] = [
            (preferences.fileOpenKeyword, preferences.fileOpenEnabled, .name),
            (preferences.fileFindKeyword, preferences.fileFindEnabled, .name),
            (preferences.fileInsideKeyword, preferences.fileInsideEnabled, .content),
            (preferences.fileTagsKeyword, preferences.fileTagsEnabled, .tags),
        ]
        for (keyword, enabled, kind) in keywords where enabled {
            if let text = fileKeywordArgument(keyword, in: raw) {
                return FileQuery(kind: kind, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return nil
    }

    /// The text after a file keyword. Like Alfred, the keyword takes over the
    /// results only once a space follows it: a bare `find` still ranks apps
    /// such as Finder, while `find ` starts a file search.
    static func fileKeywordArgument(_ keyword: String, in raw: String) -> String? {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, let text = argument(of: key, in: raw) else { return nil }
        if text.isEmpty, raw.last?.isWhitespace != true { return nil }
        return text
    }

    public static func wantsDefinition(raw: String) -> String? {
        wantsDefinition(raw: raw, preferences: Preferences())
    }

    public static func wantsDefinition(raw: String, preferences: Preferences) -> String? {
        guard preferences.dictionaryEnabled, preferences.dictionaryDefineEnabled else { return nil }
        return argument(of: preferences.dictionaryDefineKeyword, in: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func fileResults(query: String, context: SearchContext) -> [SearchResult] {
        if query.isEmpty {
            return [make(id: "file:hint", title: "File search", subtitle: "Type a file name", icon: "symbol:doc", kind: "text", payload: "", category: "navigation", score: 1)]
        }
        let hidden = Set(context.preferences.hiddenFileTypes)
        let prepared = MatchQuery(query)
        var rows: [SearchResult] = []
        for file in context.files where !isHiddenFile(file.path, hiddenTypes: hidden) {
            let fileName = (file.path as NSString).lastPathComponent
            guard let match = fileMatch(prepared, name: file.name, fileName: fileName) else { continue }
            let score = match.score + FileRanking.recencyBoost(file.lastUsed, now: context.now)
            rows.append(fileRow(file, context: context, score: score, tier: match.tier))
        }
        return rows.sorted { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if abs(lhs.score - rhs.score) > 0.000_001 { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    /// The file name match the launcher keeps (tier 2 or better), against the
    /// display name and the file name.
    private static func fileMatch(_ query: MatchQuery, name: String, fileName: String) -> FieldMatch? {
        let keys = name == fileName || fileName.isEmpty ? [MatchKey(name)] : [MatchKey(name), MatchKey(fileName)]
        return keptMatch(query, keys)
    }

    /// Indices of the Spotlight candidates a name search keeps, best match
    /// first, leaving out hidden file types. The file search resolves paths in
    /// this order, so the rows `fileResults` ranks highest are the ones it
    /// resolves.
    public static func rankFileCandidates(query: String, candidates: [FileCandidate], preferences: Preferences, now: Date) -> [Int] {
        let prepared = MatchQuery(query)
        guard !prepared.folded.isEmpty else { return [] }
        let hidden = Set(preferences.hiddenFileTypes)
        var kept: [(index: Int, tier: Int, score: Double)] = []
        for (index, candidate) in candidates.enumerated() {
            if isHiddenFile(candidate.fileName, hiddenTypes: hidden) { continue }
            guard let match = fileMatch(prepared, name: candidate.name, fileName: candidate.fileName) else { continue }
            kept.append((index, match.tier, match.score + FileRanking.recencyBoost(candidate.lastUsed, now: now)))
        }
        kept.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.index < rhs.index
        }
        return kept.map(\.index)
    }

    /// True when "Don't Show" hides this file type from a file search. Contents
    /// searches follow it too; tag searches do not.
    public static func hidesFile(_ path: String, kind: FileQuery.Kind, preferences: Preferences) -> Bool {
        guard kind != .tags else { return false }
        return isHiddenFile(path, hiddenTypes: Set(preferences.hiddenFileTypes))
    }

    private static func fileRow(_ file: FileHit, context: SearchContext, score: Double, tier: Int = 0) -> SearchResult {
        make(
            id: "file:\(file.path)",
            title: file.name,
            subtitle: file.path,
            icon: context.preferences.fileUseTypeIconsForExternal && file.path.hasPrefix("/Volumes/") ? "symbol:doc" : "file:\(file.path)",
            kind: "file",
            payload: file.path,
            category: "navigation",
            score: score,
            tier: tier
        )
    }

    private static let hiddenExtensions: [String: Set<String>] = [
        "Emails": ["eml", "msg", "email"],
        "Contacts": ["vcf"],
        "Calendar": ["ics"],
        "Bookmarks": ["webloc", "url", "plist"],
        "Images": ["png", "jpg", "jpeg", "gif", "heic", "tiff", "bmp", "webp", "svg"],
        "Messages": ["ichat"],
        "Music": ["mp3", "m4a", "aac", "flac", "wav", "aiff", "ogg"],
        "Plist files": ["plist"],
        "Source files": ["swift", "c", "h", "m", "mm", "cpp", "hpp", "py", "js", "ts", "jsx", "tsx", "go", "rs", "java", "kt", "rb", "sh", "zsh", "fish", "lua", "php"],
    ]

    private static func isHiddenFile(_ path: String, hiddenTypes: Set<String>) -> Bool {
        guard !hiddenTypes.isEmpty else { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        for type in hiddenTypes where hiddenExtensions[type]?.contains(ext) == true { return true }
        return false
    }

    /// Contents and tag search rows: the files Spotlight found, most recently
    /// used first, then by name.
    private static func spotlightFileResults(_ query: FileQuery, context: SearchContext, limit: Int) -> [SearchResult] {
        if query.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let hint = query.kind == .tags
                ? (title: "File tags", subtitle: "Type the tags to look for")
                : (title: "Inside files", subtitle: "Type words to look for in file contents")
            return [make(id: "file:hint", title: hint.title, subtitle: hint.subtitle, icon: "symbol:doc.text.magnifyingglass", kind: "text", payload: "", category: "navigation", score: 1)]
        }
        let rows = context.files
            .filter { !hidesFile($0.path, kind: query.kind, preferences: context.preferences) }
            .map { fileRow($0, context: context, score: 2 + FileRanking.recencyBoost($0.lastUsed, now: context.now)) }
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.000_001 { return lhs.score > rhs.score }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        return Array(rows.prefix(max(1, limit)))
    }

    private static func fallbacks(for query: String, context: SearchContext, score: Double) -> [SearchResult] {
        context.preferences.webSearches.filter { $0.enabled && $0.fallback }.map { search in
            make(
                id: "web:\(search.id):\(query)",
                title: "Search \(search.title) for ‘\(query)’",
                subtitle: context.preferences.resolvedURL(for: search, query: query),
                icon: "symbol:\(search.symbol)",
                kind: "url",
                payload: context.preferences.resolvedURL(for: search, query: query),
                category: "navigation",
                score: score
            )
        }
    }

    /// Best match across the keys, kept only when the launcher shows it.
    private static func keptMatch(_ query: MatchQuery, _ keys: [MatchKey], dampen: Double = 1, floor: Double? = nil) -> FieldMatch? {
        // Rows keep tiers 0-2, so the matcher can skip the substring and fuzzy
        // steps. With a floor, any match (even tier 3 or 4) must still block the
        // floor, so match every tier.
        var match = bestFieldMatch(query: query, keys: keys, maxTier: floor == nil ? 2 : 4)
        if var found = match {
            found.score *= dampen
            match = found
        } else if let floor {
            match = FieldMatch(tier: 0, score: floor)
        }
        // Alfred keeps a query to a name or word prefix. A mid-word
        // substring ("Sharing" for "ha") or a fuzzy hit ("Hostpane") stays out.
        guard let match, match.tier <= 2 else { return nil }
        return match
    }

    private static func make(id: String, title: String, subtitle: String, icon: String, kind: String, payload: String, category: String, score: Double, tier: Int = 0, badge: String = "", badgeName: String = "") -> SearchResult {
        SearchResult(id: id, title: title, subtitle: subtitle, icon: icon, kind: kind, payload: payload, category: category, score: score, tier: tier, badge: badge, badgeName: badgeName)
    }

    /// Background helpers under CoreServices are not launcher apps.
    /// `/System/Library/CoreServices/Applications` and Finder stay.
    static func includeApp(path: String) -> Bool {
        let folded = fold(path)
        let marker = "/system/library/coreservices/"
        guard let range = folded.range(of: marker) else { return true }
        let rest = folded[range.upperBound...]
        if rest.hasPrefix("applications/") { return true }
        if rest == "finder.app" || rest.hasPrefix("finder.app/") { return true }
        return false
    }

    /// `/Applications` apps whose names contain the query, then other apps that contain it,
    /// then System Settings panes, then remaining matches. Exact web keywords and
    /// direct URL launches share the top band. Tier 3-4 recall stays strictly below every tier 0-2 hit.
    private static func rankBand(_ item: SearchResult, foldedQuery: String) -> Int {
        if item.id.hasPrefix("webkw:") || item.id.hasPrefix("directurl:") { return 0 }
        if item.tier >= 3 { return 9 }
        if item.kind == "complete", item.score >= 1.6 { return 1 }
        guard item.kind == "app" else { return item.kind == "settings" ? 2 : 5 }
        let nameHit = !foldedQuery.isEmpty && fold(item.title).contains(foldedQuery)
        let applications = item.payload.range(of: "/Applications/", options: [.anchored, .caseInsensitive]) != nil
        if applications && nameHit { return 0 }
        if nameHit { return 1 }
        if applications { return 3 }
        return 4
    }

    /// A row with its sort keys, computed once instead of in every comparison.
    private struct RankedRow {
        let row: SearchResult
        let band: Int
        let latched: Bool
        let frecency: Double
        let total: Double
    }

    private static func rankRows(_ items: [SearchResult], query: String, context: SearchContext?) -> [RankedRow] {
        let folded = fold(query)
        let latching = context?.preferences.topResultLatching == true
        let latched = latching ? context?.knowledge[folded] : nil
        let perQuery = context?.queryWeights[folded] ?? [:]
        let now = context?.now ?? Date()
        return items.map { item in
            if item.skipsKnowledge {
                return RankedRow(
                    row: item,
                    band: rankBand(item, foldedQuery: folded),
                    latched: false,
                    frecency: 0,
                    total: item.score
                )
            }
            let queryStat = perQuery[item.id]
            let globalStat = context?.selections[item.id]
            let queryFrecency = selectionFrecency(count: queryStat?.count ?? 0, lastSelected: queryStat?.lastSelected ?? .distantPast, now: now)
            let globalFrecency = selectionFrecency(count: globalStat?.count ?? 0, lastSelected: globalStat?.lastSelected ?? .distantPast, now: now)
            let frecency = queryFrecency + globalFrecency
            return RankedRow(
                row: item,
                band: rankBand(item, foldedQuery: folded),
                latched: item.id == latched,
                frecency: frecency,
                total: item.score + min(0.45, frecency * 0.08)
            )
        }
    }

    /// Ranked order of an explicit row list. Tests use this to check knowledge suppression.
    static func ordered(_ items: [SearchResult], query: String, context: SearchContext) -> [SearchResult] {
        sortRows(rankRows(items, query: query, context: context)).map(\.row)
    }

    /// Band, the latched top result, match tier, score plus frecency, frecency,
    /// then title. Drops repeated ids after sorting.
    private static func sortRows(_ rows: [RankedRow]) -> [RankedRow] {
        let sorted = rows.sorted { lhs, rhs in
            if lhs.band != rhs.band { return lhs.band < rhs.band }
            if lhs.latched != rhs.latched { return lhs.latched }
            if lhs.row.tier != rhs.row.tier { return lhs.row.tier < rhs.row.tier }
            if abs(lhs.total - rhs.total) > 0.0001 { return lhs.total > rhs.total }
            if lhs.frecency != rhs.frecency { return lhs.frecency > rhs.frecency }
            return lhs.row.title.localizedCaseInsensitiveCompare(rhs.row.title) == .orderedAscending
        }
        var seen = Set<String>()
        return sorted.filter { seen.insert($0.row.id).inserted }
    }

    /// Recent apps, clipboard clips and usage-backed rows shown for an empty query.
    private static func defaultEmptyResults(context: SearchContext) -> [SearchResult] {
        var rows: [SearchResult] = []
        let now = context.now
        let rankedApps = context.apps
            .filter { includeApp(path: $0.path) }
            .compactMap { app -> (AppRecord, Double)? in
                let id = "app:\(app.path)"
                guard let stat = context.selections[id], stat.count > 0 else { return nil }
                return (app, selectionFrecency(count: stat.count, lastSelected: stat.lastSelected, now: now))
            }
            .sorted { $0.1 > $1.1 }
            .prefix(8)
        for (app, freq) in rankedApps {
            rows.append(make(
                id: "app:\(app.path)",
                title: app.name,
                subtitle: app.path,
                icon: "file:\(app.path)",
                kind: "app",
                payload: app.path,
                category: "general",
                score: 1.2 + min(0.4, freq * 0.05)
            ))
        }
        if context.preferences.clipboardEnabled {
            for clip in context.clips.prefix(5) {
                let kind = clip.kind ?? "text"
                let row = ClipboardText.row(
                    text: clip.text,
                    fallback: kind == "image" ? "Clipboard image" : (kind == "file" ? "Clipboard files" : "Clipboard")
                )
                let icon: String
                if kind == "image", let file = clip.imageFile, !file.isEmpty {
                    icon = "clipimage:\(file)"
                } else if kind == "file" {
                    icon = "symbol:doc.on.doc"
                } else {
                    icon = "symbol:doc.on.clipboard"
                }
                rows.append(make(
                    id: "clip:\(clip.id.uuidString)",
                    title: row.title,
                    subtitle: "Clipboard History",
                    icon: icon,
                    kind: "clipboard",
                    payload: clip.id.uuidString,
                    category: "clipboard",
                    score: 1.05
                ))
            }
        }
        if context.preferences.browserHistoryEnabled, context.preferences.browserHistoryResultMode == "default" {
            for record in context.browserHistory.prefix(5) {
                rows.append(historyRow(record, score: 1.02, tier: 1))
            }
        }
        if rows.isEmpty {
            for app in context.apps.prefix(8) where includeApp(path: app.path) {
                rows.append(make(
                    id: "app:\(app.path)",
                    title: app.name,
                    subtitle: app.path,
                    icon: "file:\(app.path)",
                    kind: "app",
                    payload: app.path,
                    category: "general",
                    score: 1
                ))
            }
        }
        return Array(rows.prefix(resultLimit))
    }

    private static func cap(_ items: [SearchResult], query: String = "", context: SearchContext? = nil) -> [SearchResult] {
        cap(ranked: rankRows(items, query: query, context: context))
    }

    private static func cap(ranked rows: [RankedRow]) -> [SearchResult] {
        let ranked = sortRows(rows)
        let settings = ranked.filter { $0.row.kind == "settings" }
        guard ranked.count > resultLimit, !settings.isEmpty else {
            return ranked.prefix(resultLimit).map(\.row)
        }
        let others = ranked.filter { $0.row.kind != "settings" }
        let room = max(0, resultLimit - settings.count)
        let keptOthers = Array(others.prefix(room))
        let merged = sortRows(keptOthers + settings)
        return merged.prefix(resultLimit).map(\.row)
    }

    /// Keyword form (`clipboard …` / `clip …`). Dedicated viewer mode calls `clipboardViewerRows` directly.
    private static func clipboardViewerResults(for trimmed: String, context: SearchContext) -> [SearchResult]? {
        guard context.preferences.clipboardEnabled else { return nil }
        guard let clipQuery = argument(of: context.preferences.clipboardViewerKeyword, in: trimmed) ?? argument(of: "clip", in: trimmed) else { return nil }
        return clipboardViewerRows(clipQuery: clipQuery, context: context)
    }

    /// Clipboard viewer is its own result list. Newest clips stay first.
    private static func clipboardViewerRows(clipQuery: String, context: SearchContext) -> [SearchResult] {
        var rows: [SearchResult] = []
        if context.preferences.clipboardSnippetsAtTop, clipQuery.isEmpty {
            rows.append(make(
                id: "snippets:all",
                title: "All Snippets",
                subtitle: "Browse snippets in the launcher",
                icon: "symbol:text.quote",
                kind: "snippets",
                payload: "",
                category: "expansion",
                score: 2
            ))
        }
        var snippets: [SearchResult] = []
        if context.preferences.clipboardSnippetsWhenSearching, !clipQuery.isEmpty {
            for snippet in context.snippets {
                let hay = snippet.name + " " + snippet.keyword + " " + snippet.text
                guard clipQuery.isEmpty || fold(hay).contains(fold(clipQuery)) else { continue }
                snippets.append(make(
                    id: "snippet:\(snippet.id.uuidString):clip",
                    title: snippet.name,
                    subtitle: snippet.keyword + "  ·  " + snippet.text.replacingOccurrences(of: "\n", with: " "),
                    icon: "symbol:text.quote",
                    kind: "snippet",
                    payload: snippet.id.uuidString,
                    category: "expansion",
                    score: context.preferences.clipboardSnippetsAtTop ? 1.8 : 1.38
                ))
            }
        }
        let needle = clipQuery.isEmpty ? "" : fold(clipQuery)
        let filtered = context.clips.filter { clip in
            guard !needle.isEmpty else { return true }
            if fold(clip.text).contains(needle) || fold(clip.ocrText).contains(needle) { return true }
            guard clip.kind == "file" else { return false }
            let paths = clip.filePaths ?? []
            let names = paths.map { ($0 as NSString).lastPathComponent }
            return fold((paths + names).joined(separator: "\n")).contains(needle)
        }
        let clipCap = context.preferences.clipboardSnippetsAtTop
            ? max(0, resultLimit - snippets.count)
            : resultLimit
        var clips: [SearchResult] = []
        for clip in filtered.prefix(clipCap) {
            let kind = clip.kind ?? "text"
            let title: String
            let subtitle: String
            let icon: String
            switch kind {
            case "image":
                title = ClipboardPreview.imageListTitle(path: clip.imageFile)
                if !clip.ocrText.isEmpty {
                    subtitle = ClipboardText.row(text: clip.ocrText, fallback: "Clipboard image").title
                } else if !clip.text.isEmpty, clip.text != "Image" {
                    subtitle = ClipboardText.row(text: clip.text, fallback: "Clipboard image").title
                } else {
                    subtitle = "Clipboard image"
                }
                icon = clip.imageFile.map { "clipimage:\($0)" } ?? "symbol:photo"
            case "file":
                let paths = clip.filePaths ?? []
                title = ClipboardPreview.fileListTitle(paths: paths)
                subtitle = paths.map { ClipboardPreview.abbreviatedPath($0) }.joined(separator: "  ·  ")
                icon = paths.first.map { "file:\($0)" } ?? "symbol:doc"
            default:
                let row = ClipboardText.row(text: clip.text, fallback: "Clipboard")
                title = row.title
                subtitle = row.subtitle
                icon = "symbol:doc.on.clipboard"
            }
            let source = clip.sourcePath ?? ""
            clips.append(make(
                id: "clip:\(clip.id.uuidString)",
                title: title,
                subtitle: subtitle,
                icon: icon,
                kind: "clipboard",
                payload: clip.id.uuidString,
                category: "clipboard",
                score: 1.4,
                badge: source.isEmpty ? "" : "file:\(source)",
                badgeName: clip.sourceName ?? ""
            ))
        }
        if context.preferences.clipboardSnippetsAtTop {
            rows.append(contentsOf: snippets)
            rows.append(contentsOf: clips)
        } else {
            rows.append(contentsOf: clips)
            rows.append(contentsOf: snippets)
        }
        if rows.isEmpty {
            if clipQuery.isEmpty {
                rows.append(make(
                    id: "clipboard:empty",
                    title: "No clipboard history",
                    subtitle: "Copies show up here after you copy something",
                    icon: "symbol:doc.on.clipboard",
                    kind: "text",
                    payload: "",
                    category: "clipboard",
                    score: 1
                ))
            } else {
                rows.append(make(
                    id: "clipboard:empty",
                    title: "No matching clipboard history",
                    subtitle: "No clips match \"\(clipQuery)\"",
                    icon: "symbol:doc.on.clipboard",
                    kind: "text",
                    payload: "",
                    category: "clipboard",
                    score: 1
                ))
            }
        }
        return Array(rows.prefix(resultLimit))
    }

    private static func clearKeywordQuery(_ query: String, keyword: String) -> Int?? {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        let folded = fold(query.trimmingCharacters(in: .whitespaces))
        guard folded == fold(key) || folded.hasPrefix(fold(key) + " ") else { return nil }
        let rest = query.trimmingCharacters(in: .whitespaces).dropFirst(key.count).trimmingCharacters(in: .whitespaces)
        if rest.isEmpty { return .some(nil) }
        if let minutes = Int(rest), minutes == 5 || minutes == 15 { return .some(minutes) }
        return nil
    }

    private static let volumePattern = try? NSRegularExpression(pattern: #"^(?:vol|volume)\s+([0-9]{1,3})$"#, options: [.caseInsensitive])

    private static func volumeValue(_ query: String) -> Int? {
        guard let expression = volumePattern else { return nil }
        let range = NSRange(query.startIndex..., in: query)
        guard let match = expression.firstMatch(in: query, range: range),
              let valueRange = Range(match.range(at: 1), in: query),
              let value = Int(query[valueRange]), (0...100).contains(value)
        else { return nil }
        return value
    }

}

extension Search {
    public static func mergedWebKeywords(for raw: String, context: SearchContext) -> [SearchResult] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows: [SearchResult] = []
        for search in context.preferences.webSearches where search.enabled {
            guard let arg = argument(of: search.keyword, in: trimmed) else { continue }
            let query = arg.isEmpty ? "" : arg
            rows.append(make(
                id: "webkw:\(search.id):\(query)",
                title: query.isEmpty ? search.title : "Search \(search.title) for ‘\(query)’",
                subtitle: query.isEmpty ? search.keyword : context.preferences.resolvedURL(for: search, query: query),
                icon: "symbol:\(search.symbol)",
                kind: query.isEmpty ? "complete" : "url",
                payload: query.isEmpty ? search.keyword + " " : context.preferences.resolvedURL(for: search, query: query),
                category: "navigation",
                score: 2.2
            ))
        }
        return rows
    }

    /// Alfred-style open: a typed URL, `mailto:`, `www.` host, or `localhost:port`.
    /// Plain numbers, filenames, and a scheme with an empty host stay out.
    private static func directURL(for trimmed: String) -> (url: String, scheme: String)? {
        if trimmed.isEmpty || trimmed.contains(where: { $0.isWhitespace || $0.isNewline }) {
            return nil
        }
        if let separator = trimmed.range(of: "://") {
            let scheme = String(trimmed[..<separator.lowerBound])
            let rest = trimmed[separator.upperBound...]
            guard !rest.isEmpty, isRFC3986Scheme(scheme), URL(string: trimmed) != nil else { return nil }
            return (trimmed, scheme.lowercased())
        }
        if trimmed.lowercased().hasPrefix("mailto:") {
            let body = trimmed.dropFirst("mailto:".count)
            guard let at = body.firstIndex(of: "@") else { return nil }
            let user = body[..<at]
            let host = body[body.index(after: at)...]
            guard !user.isEmpty, !host.isEmpty, URL(string: trimmed) != nil else { return nil }
            return (trimmed, "mailto")
        }
        if trimmed.lowercased().hasPrefix("www.") {
            let hostEnd = trimmed.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" || $0 == ":" }) ?? trimmed.endIndex
            let host = trimmed[..<hostEnd]
            guard host.filter({ $0 == "." }).count >= 2, let dot = host.lastIndex(of: ".") else { return nil }
            let tld = host[host.index(after: dot)...]
            guard tld.count >= 2, tld.allSatisfy({ $0.isLetter }) else { return nil }
            let url = "https://" + trimmed
            guard URL(string: url) != nil else { return nil }
            return (url, "https")
        }
        if trimmed.lowercased().hasPrefix("localhost:") {
            let rest = trimmed.dropFirst("localhost:".count)
            var digits = ""
            var index = rest.startIndex
            while index < rest.endIndex, rest[index].isNumber {
                digits.append(rest[index])
                index = rest.index(after: index)
            }
            guard let port = Int(digits), (1...65535).contains(port) else { return nil }
            if index < rest.endIndex {
                let next = rest[index]
                guard next == "/" || next == "?" || next == "#" else { return nil }
            }
            let url = "http://" + trimmed
            guard URL(string: url) != nil else { return nil }
            return (url, "http")
        }
        return nil
    }

    /// RFC 3986 scheme: ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ).
    private static func isRFC3986Scheme(_ scheme: String) -> Bool {
        guard let first = scheme.unicodeScalars.first else { return false }
        let firstValue = first.value
        guard (65...90).contains(firstValue) || (97...122).contains(firstValue) else { return false }
        for scalar in scheme.unicodeScalars.dropFirst() {
            let value = scalar.value
            let allowed = (65...90).contains(value)
                || (97...122).contains(value)
                || (48...57).contains(value)
                || value == 43 || value == 45 || value == 46
            if !allowed { return false }
        }
        return true
    }

    private static func directURLSymbol(forScheme scheme: String) -> String {
        switch scheme.lowercased() {
        case "vnc", "rdp":
            return "symbol:display"
        case "ssh", "telnet":
            return "symbol:terminal"
        case "smb", "afp", "ftp", "sftp":
            return "symbol:externaldrive.connected.to.line.below"
        case "mailto":
            return "symbol:envelope"
        default:
            return "symbol:globe"
        }
    }

    private static func urlScheme(_ url: String) -> String {
        guard let colon = url.firstIndex(of: ":") else { return "" }
        return String(url[..<colon]).lowercased()
    }

    /// Prefix match on the full URL or the host and path after "://".
    private static func appendURLHistory(_ found: inout [SearchResult], directURL: String?, query: MatchQuery, index: SearchIndex) {
        for (url, keys) in zip(index.urlHistory.records, index.urlHistory.entries) {
            if directURL.map({ fold($0) == fold(url) }) == true { continue }
            guard keys.contains(where: { $0.folded.hasPrefix(query.folded) }) else { continue }
            let tier = fold(url) == query.folded ? 0 : 1
            let score = (tier == 0 ? 1.0 : 0.95) - Double(url.count) * 0.0005
            found.append(make(
                id: "urlhist:\(url)",
                title: url,
                subtitle: "URL History",
                icon: directURLSymbol(forScheme: urlScheme(url)),
                kind: "url",
                payload: url,
                category: "navigation",
                score: max(0.5, score),
                tier: tier
            ))
        }
    }

    private static func appendBrowserHistory(_ found: inout [SearchResult], trimmed: String, query: MatchQuery, context: SearchContext, index: SearchIndex) {
        let prefs = context.preferences
        guard prefs.browserHistoryEnabled, !context.browserHistory.isEmpty else { return }
        let mode = prefs.browserHistoryResultMode
        var needle = ""
        var show = false
        if mode == "keyword" {
            guard let argument = argument(of: prefs.browserHistoryKeyword, in: trimmed) else { return }
            needle = argument.trimmingCharacters(in: .whitespacesAndNewlines)
            show = true
        } else if mode == "default" {
            needle = trimmed
            show = needle.count >= 2
        }
        guard show else { return }
        if needle.isEmpty {
            let recent = context.browserHistory.sorted { lhs, rhs in
                (lhs.lastVisited ?? .distantPast) > (rhs.lastVisited ?? .distantPast)
            }
            for record in recent.prefix(12) {
                found.append(historyRow(record, score: 1.45, tier: 0))
            }
            return
        }
        let historyQuery = needle == trimmed ? query : MatchQuery(needle)
        guard historyQuery.folded.count >= (mode == "keyword" ? 1 : 2) else { return }
        for (record, keys) in zip(index.browserHistory.records, index.browserHistory.entries) {
            guard let match = keptMatch(historyQuery, keys, dampen: 0.9) else { continue }
            found.append(historyRow(record, score: match.score, tier: match.tier))
        }
    }

    private static func historyRow(_ record: BookmarkRecord, score: Double, tier: Int) -> SearchResult {
        make(
            id: "history:\(record.id)",
            title: record.title.isEmpty ? record.url : record.title,
            subtitle: record.source.isEmpty ? record.url : record.source + "  ·  " + record.url,
            icon: "symbol:clock",
            kind: "history",
            payload: record.url,
            category: "navigation",
            score: score,
            tier: tier
        )
    }

    /// Substring and fuzzy hits used only when tier 0-2 results are scarce.
    /// At most 12 rows, each with score >= 0.60 and tier 3 or 4.
    private static func fuzzyRecall(
        query: MatchQuery,
        context: SearchContext,
        index: SearchIndex,
        excluding: Set<String>,
        bookmarks: Bool,
        bookmarkQuery: MatchQuery
    ) -> [SearchResult] {
        var extra: [SearchResult] = []
        func keep(_ row: SearchResult) {
            guard row.tier >= 3, row.tier <= 4, row.score >= 0.60, !excluding.contains(row.id) else { return }
            guard !extra.contains(where: { $0.id == row.id }) else { return }
            extra.append(row)
        }
        for (app, entry) in zip(index.apps.records, index.apps.entries) where entry.included {
            guard let match = looseMatch(query, entry.keys) else { continue }
            keep(make(
                id: "app:\(app.path)",
                title: app.name,
                subtitle: app.path,
                icon: "file:\(app.path)",
                kind: "app",
                payload: app.path,
                category: "general",
                score: match.score,
                tier: match.tier
            ))
        }
        for (place, key) in zip(index.places.records, index.places.entries) {
            guard let match = looseMatch(query, [key]) else { continue }
            keep(make(
                id: "place:\(place.id)",
                title: place.name,
                subtitle: place.id == "computer" ? "Open Computer in Finder" : place.path,
                icon: place.path.isEmpty ? "symbol:desktopcomputer" : "file:\(place.path)",
                kind: "place",
                payload: place.id,
                category: "navigation",
                score: match.score,
                tier: match.tier
            ))
        }
        if context.preferences.systemSettingsEnabled {
            for (setting, key) in zip(index.settings.records, index.settings.entries) {
                guard let match = looseMatch(query, [key]) else { continue }
                keep(make(
                    id: "set:\(setting.id)",
                    title: setting.name,
                    subtitle: "System Settings",
                    icon: "symbol:gearshape",
                    kind: "settings",
                    payload: setting.url,
                    category: "general",
                    score: match.score,
                    tier: match.tier
                ))
            }
        }
        for (command, entry) in zip(SystemCommand.all, SearchIndex.commands) {
            if context.preferences.systemDisabled.contains(command.id) { continue }
            if command.id == "ejectall", !context.preferences.ejectAllEnabled { continue }
            let commandKeys: [MatchKey]
            if let custom = context.preferences.systemKeywords[command.id] {
                commandKeys = [index.systemKeywords[command.id] ?? MatchKey(custom), entry.title]
            } else {
                commandKeys = entry.titleAndKeywords
            }
            guard let match = looseMatch(query, commandKeys) else { continue }
            keep(make(
                id: "sys:\(command.id)",
                title: command.title,
                subtitle: command.subtitle,
                icon: "symbol:\(command.symbol)",
                kind: "system",
                payload: command.id,
                category: command.category,
                score: match.score,
                tier: match.tier
            ))
        }
        if bookmarks, bookmarkQuery.folded.count >= 2 {
            for (link, keys) in zip(index.links.records, index.links.entries) {
                guard let match = looseMatch(bookmarkQuery, keys, dampen: 0.88) else { continue }
                keep(make(
                    id: "link:\(link.id)",
                    title: link.title.isEmpty ? link.url : link.title,
                    subtitle: link.source + "  ·  " + link.url,
                    icon: "symbol:bookmark",
                    kind: "url",
                    payload: link.url,
                    category: "navigation",
                    score: match.score,
                    tier: match.tier
                ))
            }
        }
        for (workflow, entry) in zip(index.workflows.records, index.workflows.entries) where workflow.enabled {
            guard let match = looseMatch(query, entry.keys) else { continue }
            keep(make(
                id: "complete:\(workflow.id.uuidString)",
                title: workflow.name,
                subtitle: entry.keyword,
                icon: workflow.resolvedIcon().resource,
                kind: "complete",
                payload: entry.keyword + " ",
                category: "action",
                score: match.score,
                tier: match.tier
            ))
        }
        extra.sort { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if abs(lhs.score - rhs.score) > 0.000_001 { return lhs.score > rhs.score }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        return Array(extra.prefix(12))
    }

    /// Tier 3 or 4 only, and only when the score stays at or above 0.60.
    private static func looseMatch(_ query: MatchQuery, _ keys: [MatchKey], dampen: Double = 1) -> FieldMatch? {
        guard var match = bestFieldMatch(query: query, keys: keys, maxTier: 4) else { return nil }
        match.score *= dampen
        guard match.tier >= 3, match.tier <= 4, match.score >= 0.60 else { return nil }
        return match
    }
}
