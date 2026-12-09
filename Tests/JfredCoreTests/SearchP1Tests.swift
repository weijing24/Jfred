import Foundation
import Testing
@testable import JfredCore

struct SearchP1Tests {
    @Test func webKeywordRanksWithWorkflowsAndApps() {
        var context = SearchContext()
        context.apps = [
            AppRecord(id: "gmail", name: "Gmail", path: "/Applications/Gmail.app"),
        ]
        context.workflows = [
            Workflow(name: "Gmail Jump", keyword: "g"),
            Workflow(name: "Maps Jump", keyword: "gm"),
        ]
        let rows = Search.results(for: "g cats", context: context)
        let web = rows.firstIndex { $0.id.hasPrefix("webkw:google:") }
        let jump = rows.firstIndex { $0.title == "Gmail Jump" }
        #expect(web != nil)
        #expect(jump != nil)
        #expect(rows[web!].payload.contains("google.com"))
        #expect(rows[web!].payload.contains("cats"))
        #expect(!rows.contains { $0.title == "Maps Jump" })
        #expect(web! < jump!)

        let typed = Search.results(for: "g", context: context)
        #expect(typed.contains { $0.id.hasPrefix("webkw:google:") })
        #expect(typed.contains { $0.title == "Gmail" })
        #expect(typed.contains { $0.title == "Gmail Jump" })
        #expect(typed.contains { $0.title == "Maps Jump" })
    }

    @Test func severalWorkflowKeywordsMatchTogether() {
        let alpha = Workflow(name: "Alpha Shot", keyword: "shot")
        let zebra = Workflow(name: "Zebra Shot", keyword: "shot")
        let longer = Workflow(name: "Screenshot Helper", keyword: "screenshot")
        let hits = WorkflowEngine.matches(query: "shot report", workflows: [zebra, longer, alpha])
        #expect(hits.map(\.workflow.name) == ["Alpha Shot", "Zebra Shot"])
        #expect(hits.allSatisfy { $0.invocation.argument == "report" })
        #expect(WorkflowEngine.match(in: [zebra, longer, alpha], query: "shot report")?.workflow.name == "Alpha Shot")

        let prefixes = WorkflowEngine.matches(query: "goo", workflows: [
            Workflow(name: "Go", keyword: "go"),
            Workflow(name: "Google Flow", keyword: "google"),
        ])
        #expect(prefixes.map(\.invocation.keyword) == ["go", "google"])
        #expect(WorkflowEngine.match(in: [
            Workflow(name: "Go", keyword: "go"),
            Workflow(name: "Google Flow", keyword: "google"),
        ], query: "goo")?.invocation.keyword == "go")

        let rows = Search.results(for: "shot report", context: SearchContext(workflows: [alpha, zebra]))
        #expect(rows.contains { $0.title == "Alpha Shot" })
        #expect(rows.contains { $0.title == "Zebra Shot" })
    }

    @Test func queryWeightsBoostTheMatchingRow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var context = SearchContext(now: now)
        context.apps = [
            AppRecord(id: "note", name: "Note", path: "/Applications/Note.app"),
            AppRecord(id: "nova", name: "Nova", path: "/Applications/Nova.app"),
        ]
        let plain = Search.results(for: "no", context: context).map(\.title)
        #expect(plain.firstIndex(of: "Note")! < plain.firstIndex(of: "Nova")!)

        context.queryWeights = [
            fold("no"): [
                "app:/Applications/Nova.app": SelectionStat(count: 12, lastSelected: now),
            ],
        ]
        let boosted = Search.results(for: "no", context: context).map(\.title)
        #expect(boosted.firstIndex(of: "Nova")! < boosted.firstIndex(of: "Note")!)
    }

    @Test func skipsKnowledgeIgnoresLatchWeightsAndFrecency() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var context = SearchContext(now: now)
        let folded = fold("qq")
        let quiet = SearchResult(
            id: "quiet",
            title: "Quiet",
            subtitle: "",
            icon: "symbol:circle",
            kind: "text",
            payload: "",
            category: "general",
            score: 0.4,
            tier: 1,
            skipsKnowledge: true
        )
        let loud = SearchResult(
            id: "loud",
            title: "Loud",
            subtitle: "",
            icon: "symbol:circle",
            kind: "text",
            payload: "",
            category: "general",
            score: 0.9,
            tier: 1
        )
        context.knowledge = [folded: quiet.id]
        context.preferences.topResultLatching = true
        context.selections = [quiet.id: SelectionStat(count: 40, lastSelected: now)]
        context.queryWeights = [folded: [quiet.id: SelectionStat(count: 40, lastSelected: now)]]
        let rows = Search.ordered([quiet, loud], query: "qq", context: context)
        #expect(rows.map(\.id) == ["loud", "quiet"])

        context.knowledge = [folded: loud.id]
        context.selections = [loud.id: SelectionStat(count: 8, lastSelected: now)]
        context.queryWeights = [folded: [loud.id: SelectionStat(count: 8, lastSelected: now)]]
        let latched = Search.ordered([quiet, loud], query: "qq", context: context)
        #expect(latched.first?.id == "loud")
    }

    @Test func fuzzyRecallStaysBelowPrimaryHitsAndSkipsWhenAbundant() {
        var scarce = SearchContext()
        scarce.apps = [
            AppRecord(id: "cake", name: "Cake", path: "/Applications/Cake.app"),
            AppRecord(id: "scale", name: "Scale", path: "/Applications/Scale.app"),
        ]
        let scarceRows = Search.results(for: "ca", context: scarce)
        let cake = scarceRows.firstIndex { $0.title == "Cake" }
        let scale = scarceRows.firstIndex { $0.title == "Scale" }
        #expect(cake != nil)
        #expect(scale != nil)
        #expect(scarceRows[cake!].tier <= 2)
        #expect(scarceRows[scale!].tier >= 3)
        #expect(cake! < scale!)
        let lastPrimary = scarceRows.lastIndex { $0.tier <= 2 }
        #expect(lastPrimary != nil)
        #expect(scale! > lastPrimary!)

        var abundant = SearchContext()
        abundant.apps = [
            "Cake", "Calendar", "Camera", "Cards", "Cash", "Cast",
        ].map { name in
            AppRecord(id: name.lowercased(), name: name, path: "/Applications/\(name).app")
        }
        abundant.apps.append(AppRecord(id: "scale", name: "Scale", path: "/Applications/Scale.app"))
        let abundantRows = Search.results(for: "ca", context: abundant)
        #expect(abundantRows.contains { $0.title == "Cake" })
        #expect(!abundantRows.contains { $0.title == "Scale" })
    }

    @Test func calculatorGroupingSeparator() {
        #expect(Calculator.format(1001) == "1001")
        #expect(Calculator.format(1001, useGroupingSeparator: true) == "1,001")
        #expect(Calculator.format(1234567.5, useGroupingSeparator: true) == "1,234,567.5")
        var context = SearchContext()
        context.preferences.calculatorUseGroupingSeparator = true
        #expect(Search.results(for: "1000+2345", context: context).first?.title == "3,345")
        context.preferences.calculatorUseGroupingSeparator = false
        #expect(Search.results(for: "1000+2345", context: context).first?.title == "3345")
    }

    @Test func dictionarySpellRowsFollowTheKeyword() {
        var context = SearchContext()
        context.spellSuggestions = ["receive", "recite"]
        let rows = Search.results(for: "spell recieve", context: context)
        let spelling = rows.filter { $0.kind == "spelling" }
        #expect(spelling.map(\.title) == ["receive", "recite"])
        #expect(spelling.allSatisfy { $0.payload == $0.title })

        context.preferences.dictionarySpellEnabled = false
        #expect(!Search.results(for: "spell recieve", context: context).contains { $0.kind == "spelling" })
        context.preferences.dictionarySpellEnabled = true
        context.preferences.dictionaryEnabled = false
        #expect(!Search.results(for: "spell recieve", context: context).contains { $0.kind == "spelling" })
    }

    @Test func snippetRTFRoundTripsAndLegacyJSONOmitsIt() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
        let snippet = Snippet(id: id, name: "Rich", keyword: "rich", text: "Hello", rtf: Data([0x7B, 0x5C, 0x72, 0x74, 0x66]))
        let data = try JSONEncoder().encode(snippet)
        let decoded = try JSONDecoder().decode(Snippet.self, from: data)
        #expect(decoded.rtf == snippet.rtf)
        #expect(decoded.text == "Hello")

        let legacy = """
        {"id":"\(id.uuidString)","name":"Rich","keyword":"rich","text":"Hello"}
        """
        let old = try JSONDecoder().decode(Snippet.self, from: Data(legacy.utf8))
        #expect(old.rtf == nil)
        #expect(old.autoExpand == true)

        var prefs = Preferences()
        prefs.calculatorUseGroupingSeparator = true
        prefs.dictionarySpellKeyword = "typo"
        prefs.browserHistoryKeyword = "hist"
        prefs.clipboardFastAppendEnabled = true
        let encoded = try JSONEncoder().encode(prefs)
        let roundTrip = try JSONDecoder().decode(Preferences.self, from: encoded)
        #expect(roundTrip.calculatorUseGroupingSeparator == true)
        #expect(roundTrip.dictionarySpellKeyword == "typo")
        #expect(roundTrip.firefoxBookmarks == true)
        #expect(roundTrip.clipboardFastAppendSeparator == "newline")
        #expect(roundTrip.clipboardFastAppendPlaySound == true)

        let minimal = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(minimal.calculatorUseGroupingSeparator == false)
        #expect(minimal.dictionarySpellEnabled == true)
        #expect(minimal.dictionarySpellKeyword == "spell")
        #expect(minimal.browserHistoryEnabled == true)
        #expect(minimal.browserHistoryResultMode == "keyword")
        #expect(minimal.arcBookmarks == true)
        #expect(minimal.braveBookmarks == true)
        #expect(minimal.edgeBookmarks == true)
        #expect(minimal.clipboardFastAppendEnabled == false)
    }

    @Test func browserHistoryUsesKeywordOrDefaultResults() {
        let visited = Date(timeIntervalSince1970: 1_700_000_000)
        let record = BookmarkRecord(
            id: "swift-forums",
            title: "Swift Forums",
            url: "https://forums.swift.org",
            source: "Safari",
            lastVisited: visited
        )
        var context = SearchContext()
        context.browserHistory = [record]
        let keywordRows = Search.results(for: "history swift", context: context)
        #expect(keywordRows.contains { $0.kind == "history" && $0.payload == record.url })
        #expect(!Search.results(for: "swift", context: context).contains { $0.kind == "history" })

        context.preferences.browserHistoryEnabled = false
        #expect(!Search.results(for: "history swift", context: context).contains { $0.kind == "history" })

        context.preferences.browserHistoryEnabled = true
        context.preferences.browserHistoryResultMode = "default"
        #expect(Search.results(for: "swift", context: context).contains { $0.kind == "history" })
        let empty = Search.results(for: "", context: context)
        #expect(empty.contains { $0.kind == "history" && $0.title == "Swift Forums" })

        context.preferences.browserHistoryResultMode = "keyword"
        let recent = Search.results(for: "history", context: context)
        #expect(recent.contains { $0.kind == "history" && $0.title == "Swift Forums" })
    }
}
