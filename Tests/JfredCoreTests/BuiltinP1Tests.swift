import CoreFoundation
import Foundation
import SQLite3
import Testing
@testable import JfredCore

struct BuiltinP1Tests {
    @Test func exportsWorkflowArchiveThatImportsBack() throws {
        let root = try scratch("workflow")
        let directory = root.appendingPathComponent("bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("docs"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data("echo hi\n".utf8).write(to: directory.appendingPathComponent("scripts/run.sh"))
        try Data("png-bytes".utf8).write(to: directory.appendingPathComponent("icon.png"))
        try Data("docs-plist".utf8).write(to: directory.appendingPathComponent("docs/info.plist"))
        try Data("store".utf8).write(to: directory.appendingPathComponent(".DS_Store"))
        try Data("nested-store".utf8).write(to: directory.appendingPathComponent("assets/.DS_Store"))
        let stale = try PropertyListSerialization.data(fromPropertyList: ["name": "Stale", "bundleid": "stale.example"], format: .xml, options: 0)
        try stale.write(to: directory.appendingPathComponent("info.plist"))

        let keyword = WorkflowObject(
            alfredUID: "KW1",
            type: WorkflowObjectKind.keyword.rawType,
            config: [
                "keyword": .string("p1"),
                "title": .string("P1"),
                "withspace": .boolean(true),
                "argumenttype": .integer(1),
            ],
            position: WorkflowPoint(x: 30.5, y: 40),
            note: "start",
            colorIndex: 2,
            version: 3
        )
        let script = WorkflowObject(
            alfredUID: "SC1",
            type: WorkflowObjectKind.runScript.rawType,
            config: [
                "script": .string("echo kept"),
                "scriptfile": .string("scripts/run.sh"),
                "type": .integer(0),
                "escaping": .integer(102),
            ],
            position: WorkflowPoint(x: 200, y: 48.5),
            note: "run",
            colorIndex: 4,
            version: 1
        )
        let open = WorkflowObject(
            alfredUID: "URL1",
            type: WorkflowObjectKind.openURL.rawType,
            config: ["url": .string("https://example.com/{query}")],
            position: WorkflowPoint(x: 420, y: 48.5),
            note: "",
            colorIndex: 0,
            version: 1
        )
        let hotkey = WorkflowObject(
            alfredUID: "HK1",
            type: WorkflowObjectKind.hotkey.rawType,
            config: ["hotkey": .integer(49), "hotmod": .integer(256)],
            position: WorkflowPoint(x: 12, y: 18),
            note: "keys",
            colorIndex: 1,
            version: 1
        )
        let configuration = WorkflowValue.object([
            "variable": .string("token"),
            "type": .string("textfield"),
            "config": .object([
                "default": .string("abc"),
                "required": .boolean(true),
                "pairs": .array([.string("a"), .integer(2), .number(1.5)]),
            ]),
        ])
        let workflow = Workflow(
            name: "P1 Workflow",
            author: "Ada",
            symbol: "bolt.fill",
            tint: "561D7E",
            enabled: false,
            builtin: nil,
            objects: [keyword, script, open, hotkey],
            connections: [
                WorkflowConnection(source: keyword.id, destination: script.id, modifiers: 0, subtext: "", sourceOutputUID: nil, closeVitor: false),
                WorkflowConnection(source: keyword.id, destination: open.id, modifiers: 131072, subtext: "cmd", sourceOutputUID: "branch-1", closeVitor: true),
            ],
            bundleID: "com.example.p1",
            details: "A & B <C>",
            readme: "Line 1\nLine 2",
            website: "https://example.com",
            category: "Tools",
            version: "2.0",
            variables: ["city": "Paris"],
            userConfiguration: [configuration],
            definitionVersion: 2
        )

        let archive = root.appendingPathComponent("P1.alfredworkflow")
        try Data("replace-me".utf8).write(to: archive)
        try WorkflowPackage.export(workflow: workflow, directory: directory, to: archive)
        let members = try zipNames(archive)
        #expect(members.contains("info.plist"))
        #expect(members.contains("scripts/run.sh"))
        #expect(members.contains("icon.png"))
        #expect(members.contains("docs/info.plist"))
        #expect(members.allSatisfy { !$0.contains(".DS_Store") })

        let extracted = root.appendingPathComponent("out", isDirectory: true)
        let importedPackage = try WorkflowPackage.extract(from: archive, to: extracted).get()
        #expect(importedPackage.bundleID == "com.example.p1")
        #expect(importedPackage.name == "P1 Workflow")
        let info = try plist(at: extracted.appendingPathComponent("info.plist"))
        #expect(info["description"] as? String == "A & B <C>")
        #expect(info["createdby"] as? String == "Ada")
        #expect(info["webaddress"] as? String == "https://example.com")
        #expect(info["readme"] as? String == "Line 1\nLine 2")
        #expect(info["version"] as? String == "2.0")
        #expect(info["category"] as? String == "Tools")
        #expect(info["variablesdontexport"] is [Any])
        #expect((info["disabled"] as? Bool) == true || (info["disabled"] as? NSNumber)?.boolValue == true)
        #expect(info["stale"] == nil)

        let loaded = try #require(WorkflowImporter.workflow(from: info, rootPath: extracted.path))
        #expect(loaded.name == "P1 Workflow")
        #expect(loaded.author == "Ada")
        #expect(loaded.bundleID == "com.example.p1")
        #expect(loaded.details == "A & B <C>")
        #expect(loaded.readme == "Line 1\nLine 2")
        #expect(loaded.website == "https://example.com")
        #expect(loaded.category == "Tools")
        #expect(loaded.version == "2.0")
        #expect(loaded.enabled == false)
        #expect(loaded.variables == ["city": "Paris"])
        #expect(loaded.userConfiguration == [configuration])
        #expect(loaded.hotkey == Hotkey(keyCode: 49, modifiers: 256))
        #expect(loaded.objects.map(\.alfredUID).sorted() == ["HK1", "KW1", "SC1", "URL1"])

        let byUID = Dictionary(uniqueKeysWithValues: loaded.objects.map { ($0.alfredUID, $0) })
        let loadedKeyword = try #require(byUID["KW1"])
        let loadedScript = try #require(byUID["SC1"])
        let loadedOpen = try #require(byUID["URL1"])
        #expect(loadedKeyword.config[string: "keyword"] == "p1")
        #expect(loadedKeyword.config[string: "title"] == "P1")
        #expect(loadedKeyword.withSpace == true)
        #expect(loadedKeyword.config[integer: "argumenttype"] == 1)
        #expect(loadedKeyword.position == WorkflowPoint(x: 30.5, y: 40))
        #expect(loadedKeyword.note == "start")
        #expect(loadedKeyword.colorIndex == 2)
        #expect(loadedKeyword.version == 3)
        #expect(loadedScript.script == "echo kept")
        #expect(loadedScript.scriptFile == "scripts/run.sh")
        #expect(loadedScript.config[integer: "type"] == 0)
        #expect(loadedScript.config[integer: "escaping"] == 102)
        #expect(loadedScript.position == WorkflowPoint(x: 200, y: 48.5))
        #expect(loadedOpen.config[string: "url"] == "https://example.com/{query}")
        let rawObjects = try #require(info["objects"] as? [[String: Any]])
        let rawKeyword = try #require(rawObjects.first { $0["uid"] as? String == "KW1" })
        let rawConfig = try #require(rawKeyword["config"] as? [String: Any])
        let argumentType = try #require(rawConfig["argumenttype"] as? NSNumber)
        #expect(argumentType.intValue == 1)
        #expect(CFGetTypeID(argumentType) != CFBooleanGetTypeID())

        let links = loaded.connections.map { connection in
            (
                loaded.object(id: connection.source)?.alfredUID,
                loaded.object(id: connection.destination)?.alfredUID,
                connection.modifiers,
                connection.subtext,
                connection.sourceOutputUID,
                connection.closeVitor
            )
        }
        #expect(links.contains { $0 == ("KW1", "SC1", 0, "", nil, false) })
        #expect(links.contains { $0 == ("KW1", "URL1", 131072, "cmd", "branch-1", true) })
        #expect(try String(contentsOf: extracted.appendingPathComponent("scripts/run.sh"), encoding: .utf8) == "echo hi\n")
        #expect(try Data(contentsOf: extracted.appendingPathComponent("icon.png")) == Data("png-bytes".utf8))
        #expect(try String(contentsOf: extracted.appendingPathComponent("docs/info.plist"), encoding: .utf8) == "docs-plist")
        #expect(!FileManager.default.fileExists(atPath: extracted.appendingPathComponent(".DS_Store").path))
        #expect(!FileManager.default.fileExists(atPath: extracted.appendingPathComponent("assets/.DS_Store").path))
    }

    @Test func exportsAndImportsSnippetArchive() throws {
        let root = try scratch("snippets")
        let hidden = Snippet(id: UUID(), name: "Sig / one", keyword: "sig", text: "Hello {clipboard:1}", autoExpand: false, collection: "old")
        let address = Snippet(id: UUID(), name: "Addr", keyword: "addr", text: "a@b.c", autoExpand: true, collection: "old")
        let archive = root.appendingPathComponent("Work.alfredsnippets")
        try Data("replace-me".utf8).write(to: archive)
        try SnippetPackage.exportArchive(snippets: [hidden, address], collectionName: "Work", prefix: ";", suffix: "x", to: archive)

        let imported = try SnippetPackage.importArchive(at: archive)
        #expect(imported.map(\.name) == ["Addr", "Sig / one"])
        let byName = Dictionary(uniqueKeysWithValues: imported.map { ($0.name, $0) })
        let loadedHidden = try #require(byName["Sig / one"])
        let loadedAddress = try #require(byName["Addr"])
        #expect(loadedHidden.id == hidden.id)
        #expect(loadedHidden.keyword == ";sigx")
        #expect(loadedHidden.text == "Hello {clipboard:1}")
        #expect(loadedHidden.autoExpand == false)
        #expect(loadedHidden.collection == "Work")
        #expect(loadedAddress.id == address.id)
        #expect(loadedAddress.keyword == ";addrx")
        #expect(loadedAddress.autoExpand == true)
        #expect(loadedAddress.collection == "Work")

        let renamed = try SnippetPackage.importArchive(at: archive, collectionName: "Desk")
        #expect(renamed.allSatisfy { $0.collection == "Desk" })

        let plain = root.appendingPathComponent("Plain.alfredsnippets")
        let only = Snippet(id: UUID(), name: "Plain", keyword: "hi", text: "there", autoExpand: true)
        try SnippetPackage.exportArchive(snippets: [only], collectionName: "", prefix: "", suffix: "", to: plain)
        let plainNames = try zipNames(plain)
        #expect(!plainNames.contains("info.plist"))
        let plainImported = try SnippetPackage.importArchive(at: plain)
        #expect(plainImported.count == 1)
        #expect(plainImported[0].keyword == "hi")
        #expect(plainImported[0].collection == "Plain")
        #expect(plainImported[0].autoExpand == true)
    }

    @Test func snippetArchiveRoundTripsRTF() throws {
        let root = try scratch("snippet-rtf")
        defer { try? FileManager.default.removeItem(at: root) }
        let rtf = Data("{\\rtf1\\ansi hello}".utf8)
        let rich = Snippet(id: UUID(), name: "Rich", keyword: "rich", text: "hello", rtf: rtf)
        let plain = Snippet(id: UUID(), name: "Plain", keyword: "plain", text: "plain")
        let archive = root.appendingPathComponent("Rich.alfredsnippets")
        try SnippetPackage.exportArchive(snippets: [rich, plain], collectionName: "Notes", to: archive)

        let extracted = root.appendingPathComponent("out", isDirectory: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", archive.path, extracted.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        let jsonURL = try #require(FileManager.default.enumerator(at: extracted, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.first { $0.lastPathComponent.contains(rich.id.uuidString) })
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: jsonURL)) as? [String: Any])
        let body = try #require(object["alfredsnippet"] as? [String: Any])
        #expect(body["snippet"] as? String == "hello")
        #expect(body["uid"] as? String == rich.id.uuidString)
        #expect(body["name"] as? String == "Rich")
        #expect(body["keyword"] as? String == "rich")
        #expect((body["dontautoexpand"] as? Bool) == false || (body["dontautoexpand"] as? NSNumber)?.boolValue == false)
        #expect(body["rtf"] as? String == rtf.base64EncodedString())

        let imported = try SnippetPackage.importArchive(at: archive)
        let loadedRich = try #require(imported.first { $0.name == "Rich" })
        let loadedPlain = try #require(imported.first { $0.name == "Plain" })
        #expect(loadedRich.rtf == rtf)
        #expect(loadedRich.text == "hello")
        #expect(loadedRich.keyword == "rich")
        #expect(loadedPlain.rtf == nil)
    }

    @Test func snippetImportRejectsMissingUnsafeAndSymlinkArchives() throws {
        let root = try scratch("snippet-reject")
        let missing = root.appendingPathComponent("missing.alfredsnippets")
        #expect(throws: SnippetPackageError.missingFile) {
            try SnippetPackage.importArchive(at: missing)
        }

        let unsafe = root.appendingPathComponent("unsafe.alfredsnippets")
        try writeStoredZip(entries: [("info.plist", Data()), ("../evil.json", Data("{}".utf8))], to: unsafe)
        #expect(throws: SnippetPackageError.unsafePath) {
            try SnippetPackage.importArchive(at: unsafe)
        }

        let linked = root.appendingPathComponent("linked", isDirectory: true)
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try Data(#"{"alfredsnippet":{"snippet":"x","uid":"00000000-0000-0000-0000-000000000001","name":"N","keyword":"k","dontautoexpand":false}}"#.utf8)
            .write(to: linked.appendingPathComponent("N [00000000-0000-0000-0000-000000000001].json"))
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("escape"), withDestinationURL: root)
        let symlinkArchive = root.appendingPathComponent("linked.alfredsnippets")
        try zipDirectory(linked, to: symlinkArchive)
        #expect(throws: SnippetPackageError.symlink) {
            try SnippetPackage.importArchive(at: symlinkArchive)
        }
    }

    @Test func workflowPackageRejectsSymlinkArchive() throws {
        let root = try scratch("workflow-symlink")
        let source = root.appendingPathComponent("pkg", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["name": "Linked", "bundleid": "dev.jim.linked", "objects": [] as [Any], "connections": [:] as [String: Any]],
            format: .xml,
            options: 0
        )
        try plistData.write(to: source.appendingPathComponent("info.plist"))
        try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("escape.sh"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let archive = root.appendingPathComponent("linked.alfredworkflow")
        try zipDirectory(source, to: archive)
        let destination = root.appendingPathComponent("out", isDirectory: true)
        let result = WorkflowPackage.extract(from: archive, to: destination)
        #expect(result == .failure(.unsafePath))
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func wantsDefinitionHonorsCustomKeywordAndDisabledToggle() {
        var preferences = Preferences()
        preferences.dictionaryEnabled = true
        preferences.dictionaryDefineEnabled = true
        preferences.dictionaryDefineKeyword = "d"
        #expect(Search.wantsDefinition(raw: "d swift", preferences: preferences) == "swift")
        #expect(Search.wantsDefinition(raw: "define swift", preferences: preferences) == nil)

        preferences.dictionaryDefineEnabled = false
        #expect(Search.wantsDefinition(raw: "d swift", preferences: preferences) == nil)
    }

    @Test func cancelledScriptFilterReturnsNil() async {
        struct CancelledRunner: WorkflowScriptRunning {
            func run(_ request: WorkflowScriptRequest) async -> WorkflowScriptOutput {
                WorkflowScriptOutput(status: -1, error: WorkflowScriptOutput.cancelledError)
            }
        }
        let input = WorkflowObject(kind: .scriptFilter, config: ["keyword": .string("sf"), "script": .string("echo hi")])
        let workflow = Workflow(name: "CancelTest", author: "", symbol: "bolt.fill", tint: "561D7E", enabled: true, builtin: nil, objects: [input], connections: [])
        let engine = WorkflowEngine(workflow: workflow, runner: CancelledRunner())
        let invocation = WorkflowInvocation(workflowID: workflow.id, inputID: input.id, keyword: "sf", argument: "q")
        let result = await engine.scriptFilterResult(input, invocation: invocation)
        #expect(result == nil)
    }

    @Test func snippetTypingBufferHandlesBackspaceAndNavigationKeys() {
        var buffer = ""
        for ch in ";datf" {
            #expect(SnippetTypingBuffer.consume(buffer: &buffer, keyCode: 0, text: String(ch), hasCommandOrCtrlOrAlt: false))
        }
        #expect(!SnippetTypingBuffer.consume(buffer: &buffer, keyCode: 51, text: "\u{08}", hasCommandOrCtrlOrAlt: false))
        #expect(buffer == ";dat")
        #expect(SnippetTypingBuffer.consume(buffer: &buffer, keyCode: 14, text: "e", hasCommandOrCtrlOrAlt: false))
        #expect(SnippetTypingBuffer.consume(buffer: &buffer, keyCode: 49, text: " ", hasCommandOrCtrlOrAlt: false))
        #expect(buffer == ";date ")
        let match = SnippetMatching.expansion(buffer: buffer, table: [";date": "{date}"], wordBased: true, expandImmediately: false)
        #expect(match?.keyword == ";date")
        #expect(match?.deletes == 6)

        #expect(!SnippetTypingBuffer.consume(buffer: &buffer, keyCode: 123, text: "\u{F702}", hasCommandOrCtrlOrAlt: false))
        #expect(buffer.isEmpty)
    }

    @Test func loadsSafariAndChromiumBookmarks() throws {
        let root = try scratch("bookmarks")
        let safari = root.appendingPathComponent("Bookmarks.plist")
        let safariPlist: [String: Any] = [
            "Children": [
                [
                    "Title": "Bar",
                    "Children": [
                        [
                            "URLString": "https://safari.example",
                            "URIDictionary": ["title": "Safari One"],
                            "WebBookmarkType": "WebBookmarkTypeLeaf",
                        ],
                        [
                            "Title": "Folder",
                            "Children": [
                                ["URLString": "https://safari.example/two", "Title": "Two"],
                            ],
                        ],
                    ],
                ],
                ["URLString": "https://safari.example", "Title": "Duplicate"],
            ],
        ]
        try PropertyListSerialization.data(fromPropertyList: safariPlist, format: .xml, options: 0).write(to: safari)
        let safariRows = try BrowserData.loadSafariBookmarks(at: safari)
        #expect(safariRows.map(\.url) == ["https://safari.example", "https://safari.example/two"])
        #expect(safariRows.map(\.title) == ["Safari One", "Two"])
        #expect(safariRows.allSatisfy { $0.source == "Safari" })

        let chrome = root.appendingPathComponent("Bookmarks")
        let json: [String: Any] = [
            "roots": [
                "bookmark_bar": [
                    "children": [
                        ["type": "url", "name": "Example", "url": "https://example.com"],
                        [
                            "type": "folder",
                            "name": "Folder",
                            "children": [
                                ["type": "url", "name": "Nested", "url": "https://nested.example"],
                            ],
                        ],
                    ],
                ],
                "other": [
                    "children": [
                        ["type": "url", "name": "Other", "url": "https://other.example"],
                        ["type": "url", "name": "Dup", "url": "https://example.com"],
                    ],
                ],
                "synced": [
                    "children": [
                        ["type": "url", "name": " ", "url": "https://synced.example"],
                    ],
                ],
                "trash": [
                    "children": [
                        ["type": "url", "name": "Hidden", "url": "https://hidden.example"],
                    ],
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: chrome)
        for source in ["Chrome", "Arc", "Brave", "Edge"] {
            let rows = try BrowserData.loadChromiumBookmarks(at: chrome, source: source)
            #expect(rows.map(\.url) == ["https://example.com", "https://nested.example", "https://other.example", "https://synced.example"])
            #expect(rows.map(\.title) == ["Example", "Nested", "Other", "https://synced.example"])
            #expect(rows.allSatisfy { $0.source == source })
        }
    }

    @Test func readsFirefoxBookmarksFromUncheckpointedWAL() throws {
        let root = try scratch("firefox-bookmarks-wal")
        let db = root.appendingPathComponent("places.sqlite")
        let live = LiveSQLite()
        defer { live.close() }
        try live.open(at: db, sql: """
        PRAGMA journal_mode=WAL;
        PRAGMA wal_autocheckpoint=0;
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_date INTEGER);
        CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, title TEXT);
        INSERT INTO moz_places (id, url, title, visit_count, last_visit_date) VALUES (1, 'https://wal.example/a', 'Alpha', 2, 50);
        INSERT INTO moz_places (id, url, title, visit_count, last_visit_date) VALUES (2, 'https://wal.example/zero', 'Skip', 0, 80);
        INSERT INTO moz_bookmarks (id, type, fk, title) VALUES (1, 2, NULL, 'Folder');
        INSERT INTO moz_bookmarks (id, type, fk, title) VALUES (2, 1, 1, 'Saved');
        """)
        #expect(try fileSize(db.path + "-wal") > 0)
        let lone = root.appendingPathComponent("places-main.sqlite")
        try FileManager.default.copyItem(at: db, to: lone)
        #expect(mainDatabaseHasRow(lone, sql: "SELECT url FROM moz_places") == false)

        let bookmarks = try BrowserData.loadFirefoxBookmarks(at: db)
        #expect(bookmarks == [BookmarkRecord(id: "Firefox:https://wal.example/a", title: "Saved", url: "https://wal.example/a", source: "Firefox")])
        let history = try BrowserData.loadFirefoxHistory(at: db, limit: 10)
        #expect(history.map(\.url) == ["https://wal.example/a"])
        #expect(history.map(\.title) == ["Alpha"])
    }

    @Test func loadsHistoryInRecencyOrder() throws {
        let root = try scratch("history")
        let safari = root.appendingPathComponent("History.db")
        try sqliteCLI(safari, """
        CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT);
        CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT);
        INSERT INTO history_items VALUES (1, 'https://safari.example/old');
        INSERT INTO history_items VALUES (2, 'https://safari.example/new');
        INSERT INTO history_visits VALUES (1, 1, 10, 'Old title');
        INSERT INTO history_visits VALUES (2, 1, 20, 'Old latest');
        INSERT INTO history_visits VALUES (3, 2, 30, 'New title');
        """)
        let safariRows = try BrowserData.loadSafariHistory(at: safari, limit: 10)
        #expect(safariRows.map(\.url) == ["https://safari.example/new", "https://safari.example/old"])
        #expect(safariRows.map(\.title) == ["New title", "Old latest"])
        #expect(try BrowserData.loadSafariHistory(at: safari, limit: 1).map(\.url) == ["https://safari.example/new"])

        let chrome = root.appendingPathComponent("History")
        try sqliteCLI(chrome, """
        CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER);
        INSERT INTO urls VALUES (1, 'https://old.example', 'Old', 9, 100);
        INSERT INTO urls VALUES (2, 'https://new.example', 'New', 1, 300);
        INSERT INTO urls VALUES (3, 'https://mid.example', 'Mid', 4, 200);
        INSERT INTO urls VALUES (4, 'https://new.example', 'Newer', 1, 400);
        """)
        let chromeRows = try BrowserData.loadChromiumHistory(at: chrome, source: "Chrome", limit: 10)
        #expect(chromeRows.map(\.title) == ["Newer", "Mid", "Old"])
        #expect(chromeRows.map(\.url) == ["https://new.example", "https://mid.example", "https://old.example"])
        let arcRows = try BrowserData.loadChromiumHistory(at: chrome, source: "Arc", limit: 2)
        #expect(arcRows.map(\.source) == ["Arc", "Arc"])
        #expect(arcRows.map(\.url) == ["https://new.example", "https://mid.example"])

        let places = root.appendingPathComponent("places.sqlite")
        try sqliteCLI(places, """
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_date INTEGER);
        INSERT INTO moz_places VALUES (1, 'https://ff.example/old', 'Old', 9, 10);
        INSERT INTO moz_places VALUES (2, 'https://ff.example/new', 'New', 1, 30);
        INSERT INTO moz_places VALUES (3, 'https://ff.example/skip', 'Skip', 0, 90);
        """)
        let firefoxRows = try BrowserData.loadFirefoxHistory(at: places, limit: 10)
        #expect(firefoxRows.map(\.url) == ["https://ff.example/new", "https://ff.example/old"])
    }

    @Test func readsUncheckpointedSafariAndChromiumHistoryFromWAL() throws {
        let root = try scratch("history-wal")
        let safari = root.appendingPathComponent("History.db")
        let safariLive = LiveSQLite()
        defer { safariLive.close() }
        try safariLive.open(at: safari, sql: """
        PRAGMA journal_mode=WAL;
        PRAGMA wal_autocheckpoint=0;
        CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT);
        CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT);
        INSERT INTO history_items VALUES (1, 'https://safari.wal/item');
        INSERT INTO history_visits VALUES (1, 1, 5, 'From WAL');
        """)
        #expect(try fileSize(safari.path + "-wal") > 0)
        let safariLone = root.appendingPathComponent("History-main.db")
        try FileManager.default.copyItem(at: safari, to: safariLone)
        #expect(mainDatabaseHasRow(safariLone, sql: "SELECT url FROM history_items") == false)
        let safariRows = try BrowserData.loadSafariHistory(at: safari, limit: 5)
        #expect(safariRows.map(\.title) == ["From WAL"])

        let chrome = root.appendingPathComponent("History")
        let chromeLive = LiveSQLite()
        defer { chromeLive.close() }
        try chromeLive.open(at: chrome, sql: """
        PRAGMA journal_mode=WAL;
        PRAGMA wal_autocheckpoint=0;
        CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER);
        INSERT INTO urls VALUES (1, 'https://chrome.wal/item', 'Chrome WAL', 4, 9);
        """)
        #expect(try fileSize(chrome.path + "-wal") > 0)
        let chromeLone = root.appendingPathComponent("History-main")
        try FileManager.default.copyItem(at: chrome, to: chromeLone)
        #expect(mainDatabaseHasRow(chromeLone, sql: "SELECT url FROM urls") == false)
        let chromeRows = try BrowserData.loadChromiumHistory(at: chrome, source: "Brave", limit: 5)
        #expect(chromeRows == [BookmarkRecord(id: "Brave:https://chrome.wal/item", title: "Chrome WAL", url: "https://chrome.wal/item", source: "Brave")])
    }

    @Test func discoversExistingDefaultBrowserFiles() throws {
        let home = try scratch("home")
        func touch(_ relative: String) throws {
            let url = home.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        try touch("Library/Safari/Bookmarks.plist")
        try touch("Library/Safari/History.db")
        try touch("Library/Application Support/Google/Chrome/Default/Bookmarks")
        try touch("Library/Application Support/Google/Chrome/Default/History")
        try touch("Library/Application Support/Arc/User Data/Default/Bookmarks")
        try touch("Library/Application Support/Arc/User Data/Default/History")
        try touch("Library/Application Support/BraveSoftware/Brave-Browser/Default/History")
        try touch("Library/Application Support/Microsoft Edge/Default/Bookmarks")
        try touch("Library/Application Support/Firefox/Profiles/main.default/places.sqlite")
        try touch("Library/Application Support/Firefox/Profiles/other.default/places.sqlite")
        let ini = """
        [InstallABC]
        Default=Profiles/main.default

        [Profile0]
        Name=main
        IsRelative=1
        Path=Profiles/main.default
        Default=1

        [Profile1]
        Name=other
        IsRelative=1
        Path=Profiles/other.default
        """
        try Data(ini.utf8).write(to: home.appendingPathComponent("Library/Application Support/Firefox/profiles.ini"))

        let bookmarks = BrowserData.defaultBookmarkFiles(home: home)
        #expect(bookmarks.map(\.browser) == ["Safari", "Chrome", "Arc", "Edge", "Firefox"])
        #expect(bookmarks.last?.url.path.hasSuffix("Profiles/main.default/places.sqlite") == true)
        let history = BrowserData.defaultHistoryFiles(home: home)
        #expect(history.map(\.browser) == ["Safari", "Chrome", "Arc", "Brave", "Firefox"])
        #expect(history.contains { $0.browser == "Edge" } == false)
        #expect(bookmarks.contains { $0.browser == "Brave" } == false)
    }

    private func scratch(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("jfred-p1-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func plist(at url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try #require(object as? [String: Any])
    }

    private func zipNames(_ url: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z1", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    private func zipDirectory(_ source: URL, to destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", source.path, destination.path]
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw FixtureError("ditto failed") }
    }

    private func sqliteCLI(_ db: URL, _ sql: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [db.path, sql]
        let err = Pipe()
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let data = err.fileHandleForReading.readDataToEndOfFile()
            throw FixtureError(String(decoding: data, as: UTF8.self))
        }
    }

    private func fileSize(_ path: String) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        return (attrs[.size] as? NSNumber)?.intValue ?? 0
    }

    private func mainDatabaseHasRow(_ url: URL, sql: String) -> Bool {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { _ = sqlite3_close(db) }
            return false
        }
        defer { _ = sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return false }
        defer { _ = sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW
    }

    private func writeStoredZip(entries: [(String, Data)], to url: URL) throws {
        var output = Data()
        var central = Data()
        for (name, payload) in entries {
            let nameData = Data(name.utf8)
            let crc = crc32(payload)
            let offset = UInt32(output.count)
            output.append(contentsOf: [0x50, 0x4b, 0x03, 0x04, 0x14, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
            appendUInt32(&output, crc)
            appendUInt32(&output, UInt32(payload.count))
            appendUInt32(&output, UInt32(payload.count))
            appendUInt16(&output, UInt16(nameData.count))
            appendUInt16(&output, 0)
            output.append(nameData)
            output.append(payload)

            central.append(contentsOf: [0x50, 0x4b, 0x01, 0x02, 0x14, 0x00, 0x14, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
            appendUInt32(&central, crc)
            appendUInt32(&central, UInt32(payload.count))
            appendUInt32(&central, UInt32(payload.count))
            appendUInt16(&central, UInt16(nameData.count))
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt16(&central, 0)
            appendUInt32(&central, 0)
            appendUInt32(&central, offset)
            central.append(nameData)
        }
        let centralOffset = UInt32(output.count)
        output.append(central)
        output.append(contentsOf: [0x50, 0x4b, 0x05, 0x06, 0x00, 0x00, 0x00, 0x00])
        appendUInt16(&output, UInt16(entries.count))
        appendUInt16(&output, UInt16(entries.count))
        appendUInt32(&output, UInt32(central.count))
        appendUInt32(&output, centralOffset)
        appendUInt16(&output, 0)
        try output.write(to: url)
    }

    private func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var little = value.littleEndian
        data.append(Data(bytes: &little, count: 2))
    }

    private func appendUInt32(_ data: inout Data, _ value: UInt32) {
        var little = value.littleEndian
        data.append(Data(bytes: &little, count: 4))
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private struct FixtureError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

private final class LiveSQLite {
    private var handle: OpaquePointer?

    func open(at url: URL, sql: String) throws {
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK, let db else {
            if let db { _ = sqlite3_close(db) }
            throw FixtureError("unable to open sqlite")
        }
        handle = db
        try execute(sql)
    }

    func execute(_ sql: String) throws {
        guard let handle else { throw FixtureError("sqlite is closed") }
        var message: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(handle, sql, nil, nil, &message)
        if code != SQLITE_OK {
            let text = message.map { String(cString: $0) } ?? "sqlite \(code)"
            sqlite3_free(message)
            throw FixtureError(text)
        }
    }

    func close() {
        if let handle { _ = sqlite3_close(handle) }
        handle = nil
    }

    deinit { close() }
}
