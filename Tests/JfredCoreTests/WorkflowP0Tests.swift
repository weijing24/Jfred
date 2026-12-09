import Foundation
import Testing
@testable import JfredCore

private struct P0Runner: WorkflowScriptRunning {
    func run(_ request: WorkflowScriptRequest) async -> WorkflowScriptOutput {
        WorkflowScriptOutput(stdout: "")
    }
}

struct WorkflowP0Tests {
    @Test func userInterfaceRawTypeRoundTrips() throws {
        let types = [
            "alfred.workflow.userinterface.grid",
            "alfred.workflow.userinterface.image",
            "alfred.workflow.userinterface.pdf",
        ]
        for type in types {
            let object = WorkflowObject(alfredUID: "ui", type: type, config: ["title": .string("View")])
            #expect(object.kind.rawType == type)
            let data = try JSONEncoder().encode(object)
            let decoded = try JSONDecoder().decode(WorkflowObject.self, from: data)
            #expect(decoded.type == type)
            #expect(decoded.kind.rawType == type)
            let plist = try PropertyListSerialization.data(fromPropertyList: ["type": decoded.kind.rawType], format: .xml, options: 0)
            let info = try PropertyListSerialization.propertyList(from: plist, options: [], format: nil) as? [String: Any]
            #expect(info?["type"] as? String == type)
        }
        #expect(WorkflowObjectKind(rawType: "alfred.workflow.userinterface.grid") == .userInterfaceGrid)
        #expect(WorkflowObjectKind(rawType: "alfred.workflow.userinterface.pdf") == .userInterfacePDF)
    }

    @Test func fileFilterParsesAndRunsProvider() {
        let filter = WorkflowObject(kind: .fileFilter, config: [
            "keyword": .string("docs"),
            "withspace": .boolean(true),
            "title": .string("Documents"),
            "subtext": .string("Search files"),
            "types": .array([.string("public.plain-text"), .string("com.adobe.pdf")]),
            "scopes": .array([.string("~/Documents")]),
            "fields": .object(["kMDItemAuthors": .string("Ada")]),
            "anchorfields": .boolean(true),
            "includesystem": .boolean(false),
        ])
        let spec = FileFilterSpec(object: filter, query: "report")
        #expect(spec.keyword == "docs")
        #expect(spec.types == ["public.plain-text", "com.adobe.pdf"])
        #expect(spec.scopes == ["~/Documents"])
        #expect(spec.fields["kMDItemAuthors"] == "Ada")
        #expect(spec.anchorFields)
        #expect(!spec.includeSystem)

        let workflow = Workflow(
            name: "Files", author: "Tester", symbol: "doc", tint: "561D7E",
            enabled: true, builtin: nil,
            objects: [filter], connections: []
        )
        let match = WorkflowEngine.match(in: [workflow], query: "docs report")
        #expect(match?.invocation.argument == "report")
        #expect(match?.input.kind == .fileFilter)

        let url = URL(fileURLWithPath: "/tmp/report.txt")
        var engine = WorkflowEngine(workflow: workflow, runner: P0Runner())
        engine.fileFilterProvider = { spec in
            #expect(spec.types == ["public.plain-text", "com.adobe.pdf"])
            #expect(spec.query == "report")
            return FileFilterQuery.items(spec: spec, urls: [url])
        }
        let invocation = match!.invocation
        let result = engine.fileFilterResult(filter, query: invocation.argument)
        #expect(result.items.count == 1)
        #expect(result.items[0].argument == "/tmp/report.txt")
        let alfredArrayFilter = WorkflowObject(kind: .fileFilter, config: [
            "keyword": .string("notes"),
            "fields": .array([
                .object(["field": .string("kMDItemTextContent"), "value": .string("{query}"), "not": .boolean(false)]),
                .object(["field": .string("kMDItemFinderComment"), "value": .string("ignored"), "not": .boolean(true)]),
            ]),
        ])
        let alfredSpec = FileFilterSpec(object: alfredArrayFilter, query: "budget")
        #expect(alfredSpec.fields["kMDItemTextContent"] == "{query}")
        #expect(alfredSpec.fields["kMDItemFinderComment"] == nil)
    }

    @Test func externalTriggerDispatchesAcrossWorkflows() async {
        let sourceTrigger = WorkflowObject(kind: .keyword, config: ["keyword": .string("go"), "withspace": .boolean(true)])
        let call = WorkflowObject(kind: .externalTrigger, config: [
            "workflowid": .string("com.example.target"),
            "triggerid": .string("run-it"),
            "passthroughvars": .boolean(true),
        ])
        let source = Workflow(
            name: "Source", author: "Tester", symbol: "bolt", tint: "561D7E",
            enabled: true, builtin: nil, objects: [sourceTrigger, call],
            connections: [WorkflowConnection(source: sourceTrigger.id, destination: call.id)],
            bundleID: "com.example.source", variables: ["from": "source"]
        )
        let input = WorkflowObject(kind: .externalTriggerInput, config: ["triggerid": .string("run-it")])
        let copy = WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query} {var:from}")])
        let target = Workflow(
            name: "Target", author: "Tester", symbol: "bolt", tint: "561D7E",
            enabled: true, builtin: nil, objects: [input, copy],
            connections: [WorkflowConnection(source: input.id, destination: copy.id)],
            bundleID: "com.example.target"
        )
        let engine = WorkflowEngine(workflow: source, runner: P0Runner())
        let invocation = WorkflowInvocation(workflowID: source.id, inputID: sourceTrigger.id, keyword: "go", argument: "hello", variables: ["from": "source"])
        let state = await engine.run(invocation: invocation, allWorkflows: [source, target])
        #expect(state.effects == [.copy("hello source")])

        let dropped = WorkflowObject(kind: .externalTrigger, config: [
            "workflowid": .string("com.example.target"),
            "triggerid": .string("run-it"),
            "passinputasargument": .boolean(false),
        ])
        let dropping = Workflow(
            name: "Source", author: "Tester", symbol: "bolt", tint: "561D7E",
            enabled: true, builtin: nil, objects: [sourceTrigger, dropped],
            connections: [WorkflowConnection(source: sourceTrigger.id, destination: dropped.id)],
            bundleID: "com.example.source", variables: ["from": "source"]
        )
        let droppingEngine = WorkflowEngine(workflow: dropping, runner: P0Runner())
        let droppedInvocation = WorkflowInvocation(workflowID: dropping.id, inputID: sourceTrigger.id, keyword: "go", argument: "hello", variables: ["from": "source"])
        let droppedState = await droppingEngine.run(invocation: droppedInvocation, allWorkflows: [dropping, target])
        #expect(droppedState.effects == [.copy(" source")])

        let loopCall = WorkflowObject(kind: .externalTrigger, config: [
            "workflowid": .string("com.example.loop"),
            "triggerid": .string("again"),
        ])
        let loopInput = WorkflowObject(kind: .externalTriggerInput, config: ["triggerid": .string("again")])
        let loop = Workflow(
            name: "Loop", author: "Tester", symbol: "bolt", tint: "561D7E",
            enabled: true, builtin: nil, objects: [loopInput, loopCall],
            connections: [WorkflowConnection(source: loopInput.id, destination: loopCall.id)],
            bundleID: "com.example.loop"
        )
        let loopEngine = WorkflowEngine(workflow: loop, runner: P0Runner())
        let loopInvocation = WorkflowInvocation(workflowID: loop.id, inputID: loopInput.id, keyword: "", argument: "x")
        let guarded = await loopEngine.run(invocation: loopInvocation, allWorkflows: [loop])
        #expect(guarded.logs.contains { $0.isError && $0.detail.contains("16") })
        #expect(guarded.processed < 80)
    }

    @Test func scriptFilterProtocolFields() {
        let json = """
        {"rerun":1.5,"skipknowledge":true,"vitoclose":true,
         "cache":{"seconds":30,"loosereload":true},
         "items":[{
           "title":"Row","arg":"plain",
           "text":{"copy":"copied","largetype":"LARGE"},
           "mods":{"cmd+alt":{"arg":"both","subtitle":"combo","text":{"copy":"mod-copy","largetype":"MOD"}}}
         }]}
        """
        let result = WorkflowScriptFilterParser.parse(json)
        #expect(result.rerun == 1.5)
        #expect(result.skipKnowledge)
        #expect(result.keepLauncherOpen)
        #expect(result.cache?.seconds == 30)
        #expect(result.cache?.looseReload == true)
        let item = result.items[0]
        #expect(item.copyText == "copied")
        #expect(item.largeTypeText == "LARGE")
        let applied = item.applying(modifiers: [.command, .option])
        #expect(applied.argument == "both")
        #expect(applied.subtitle == "combo")
        #expect(applied.copyText == "mod-copy")
        #expect(applied.largeTypeText == "MOD")
        #expect(item.applying(modifier: .command).argument == "plain")

        let stored = Date(timeIntervalSince1970: 1_000)
        var store = ScriptFilterCacheStore()
        store.store(key: "sf", result: result, at: stored)
        #expect(store.lookup(key: "sf", now: stored.addingTimeInterval(10)) == .fresh(result))
        #expect(store.lookup(key: "sf", now: stored.addingTimeInterval(30)) == .stale(result))
        var strict = result
        strict.cache = WorkflowScriptFilterCache(seconds: 30, looseReload: false)
        store.store(key: "sf", result: strict, at: stored)
        #expect(store.lookup(key: "sf", now: stored.addingTimeInterval(31)) == .miss)
    }

    @Test func modifierConnectionMatchesCombination() async {
        let keyword = WorkflowObject(kind: .keyword, config: ["keyword": .string("mod")])
        let plain = WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("plain")])
        let combo = WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("combo")])
        let command = WorkflowModifier.command.rawValue
        let option = WorkflowModifier.option.rawValue
        let workflow = Workflow(
            name: "Mods", author: "Tester", symbol: "bolt", tint: "561D7E",
            enabled: true, builtin: nil,
            objects: [keyword, plain, combo],
            connections: [
                WorkflowConnection(source: keyword.id, destination: plain.id),
                WorkflowConnection(source: keyword.id, destination: combo.id, modifiers: command | option, closeVitor: true),
            ]
        )
        let engine = WorkflowEngine(workflow: workflow, runner: P0Runner())
        let invocation = WorkflowInvocation(workflowID: workflow.id, inputID: keyword.id, keyword: "mod", argument: "")
        let state = await engine.run(invocation: invocation, modifier: [.command, .option])
        #expect(state.effects == [.copy("combo")])
        #expect(state.keepLauncherOpen)

        let item = WorkflowItem(title: "Item", arguments: ["item"], closeVitor: true, skipKnowledge: true)
        let fromItem = engine.initialState(invocation: invocation, item: item, modifier: .none)
        #expect(fromItem.keepLauncherOpen)
        #expect(fromItem.skipKnowledge)
    }

    @Test func hotkeyObjectsAndRelatedApps() {
        let first = WorkflowObject(kind: .hotkey, config: [
            "hotkey": .integer(49),
            "hotmod": .integer(256 | 2048),
            "action": .integer(1),
            "argument": .integer(4),
            "argumenttext": .string("fixed"),
            "relatedApps": .array([.string("com.apple.Safari"), .string("/Applications/Mail.app")]),
            "relatedAppsMode": .integer(0),
        ])
        let second = WorkflowObject(kind: .hotkey, config: [
            "hotkey": .integer(36),
            "hotmod": .integer(Int(Hotkey.command)),
            "action": .integer(0),
            "argument": .integer(2),
            "relatedAppsMode": .integer(1),
            "relatedApps": .array([.string("com.apple.finder")]),
        ])
        let workflow = Workflow(
            name: "Keys", author: "Tester", symbol: "command", tint: "561D7E",
            enabled: true, builtin: nil,
            objects: [first, second], connections: [],
            hotkey: Hotkey(keyCode: 11, modifiers: Hotkey.command)
        )
        let hotkeys = workflow.enabledHotkeyObjects()
        #expect(hotkeys.count == 2)
        let config = hotkeys[0].hotkeyConfig
        #expect(config?.keyCode == 49)
        #expect(config?.carbonModifiers == 256 | 2048)
        #expect(config?.cocoaModifiers == UInt(1 << 20) | UInt(1 << 19))
        #expect(config?.action == .showInLauncher)
        #expect(config?.argument == .fixedText)
        #expect(config?.fixedText == "fixed")
        #expect(config?.relatedApps == ["com.apple.Safari", "/Applications/Mail.app"])
        #expect(config?.relatedAppsMode == 0)
        #expect(hotkeys[1].hotkeyConfig?.cocoaModifiers == Hotkey.command)
        #expect(hotkeys[1].hotkeyConfig?.argument == .clipboard)
        #expect(WorkflowEngine.matches(frontmostBundleID: "com.apple.Safari", relatedApps: config?.relatedApps ?? [], mode: 0))
        #expect(!WorkflowEngine.matches(frontmostBundleID: "com.apple.TextEdit", relatedApps: config?.relatedApps ?? [], mode: 0))
        #expect(WorkflowEngine.matches(frontmostBundleID: "com.apple.TextEdit", relatedApps: ["com.apple.finder"], mode: 1))
        #expect(!WorkflowEngine.matches(frontmostBundleID: "com.apple.finder", relatedApps: ["com.apple.finder"], mode: 1))
        #expect(WorkflowEngine.matches(frontmostBundleID: "anything", relatedApps: [], mode: 0))

        let legacy = Workflow(
            name: "Legacy Hotkey", author: "Tester", symbol: "command", tint: "561D7E",
            enabled: true, builtin: nil, objects: [], connections: [],
            hotkey: Hotkey(keyCode: 40, modifiers: Hotkey.shift)
        )
        let fallback = legacy.enabledHotkeyObjects()
        #expect(fallback.count == 1)
        #expect(fallback[0].hotkeyConfig?.keyCode == 40)
        #expect(fallback[0].hotkeyConfig?.cocoaModifiers == Hotkey.shift)
    }

    @Test func relatedAppPathMatchesTheBundlesIdentifier() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jfred-related-app-\(UUID().uuidString)", isDirectory: true)
        let app = root.appendingPathComponent("Sample.app")
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>CFBundleIdentifier</key><string>com.example.sample</string>
        <key>CFBundleName</key><string>Sample</string>
        </dict></plist>
        """
        try Data(plist.utf8).write(to: contents.appendingPathComponent("Info.plist"))
        let hotkey = WorkflowHotkeyConfig(config: [
            "relatedApps": .array([.string(app.path)]),
            "relatedAppsMode": .integer(0),
        ])
        #expect(hotkey.relatedApps == [app.path])
        #expect(WorkflowEngine.matches(frontmostBundleID: "com.example.sample", relatedApps: hotkey.relatedApps, mode: 0))
        #expect(WorkflowEngine.matches(frontmostBundleID: "COM.EXAMPLE.SAMPLE", relatedApps: hotkey.relatedApps, mode: 0))
        #expect(!WorkflowEngine.matches(frontmostBundleID: "com.example.other", relatedApps: hotkey.relatedApps, mode: 0))
        #expect(WorkflowEngine.matches(frontmostBundleID: "Sample", relatedApps: hotkey.relatedApps, mode: 0))
        #expect(WorkflowEngine.matches(frontmostBundleID: "com.apple.Safari", relatedApps: ["com.apple.Safari"], mode: 0))
    }

    @Test func universalActionFiltering() {
        func action(_ name: String, text: Bool, url: Bool, file: Bool, multi: Int, shown: Bool = true) -> WorkflowObject {
            WorkflowObject(kind: .universalAction, config: [
                "name": .string(name),
                "acceptstext": .boolean(text),
                "acceptsurls": .boolean(url),
                "acceptsfiles": .boolean(file),
                "acceptsmulti": .integer(multi),
                "showinuniversalactions": .boolean(shown),
            ])
        }
        let text = action("Text", text: true, url: false, file: false, multi: 0)
        let files = action("Files", text: false, url: false, file: true, multi: 2)
        let both = action("Both", text: false, url: true, file: false, multi: 1)
        let hidden = action("Hidden", text: true, url: true, file: true, multi: 1, shown: false)
        let workflow = Workflow(
            name: "UA", author: "Tester", symbol: "cursor", tint: "561D7E",
            enabled: true, builtin: nil,
            objects: [text, files, both, hidden], connections: []
        )
        #expect(text.universalActionConfig?.acceptsText == true)
        #expect(text.universalActionConfig?.acceptsMulti == .single)
        #expect(files.universalActionConfig?.acceptsMulti == .multi)
        #expect(both.universalActionConfig?.acceptsMulti == .both)
        let singleText = WorkflowEngine.matchingUniversalActions(workflows: [workflow], inputKind: .text, itemCount: 1)
        #expect(singleText.map { $0.object.universalActionConfig?.name } == ["Text"])
        let manyText = WorkflowEngine.matchingUniversalActions(workflows: [workflow], inputKind: .text, itemCount: 3)
        #expect(manyText.isEmpty)
        let manyFiles = WorkflowEngine.matchingUniversalActions(workflows: [workflow], inputKind: .file, itemCount: 2)
        #expect(manyFiles.map { $0.object.universalActionConfig?.name } == ["Files"])
        let oneURL = WorkflowEngine.matchingUniversalActions(workflows: [workflow], inputKind: .url, itemCount: 1)
        #expect(oneURL.map { $0.object.universalActionConfig?.name } == ["Both"])
        let manyURL = WorkflowEngine.matchingUniversalActions(workflows: [workflow], inputKind: .url, itemCount: 4)
        #expect(manyURL.map { $0.object.universalActionConfig?.name } == ["Both"])
    }
}
