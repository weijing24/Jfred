import Foundation
import Testing
@testable import JfredCore

private struct SilentRunner: WorkflowScriptRunning {
    func run(_ request: WorkflowScriptRequest) async -> WorkflowScriptOutput {
        WorkflowScriptOutput(stdout: "", status: 0)
    }
}

private func makeWorkflow(
    _ objects: [WorkflowObject],
    root: String,
    variables: [String: String] = [:],
    userConfiguration: [WorkflowValue] = []
) -> Workflow {
    var chain: [WorkflowObject] = []
    var links: [WorkflowConnection] = []
    let input = WorkflowObject(kind: .keyword, config: ["keyword": .string("go"), "withspace": .boolean(true)])
    chain.append(input)
    var previous = input.id
    for object in objects {
        chain.append(object)
        links.append(WorkflowConnection(source: previous, destination: object.id))
        previous = object.id
    }
    return Workflow(
        name: "P2",
        author: "Tester",
        symbol: "bolt.fill",
        tint: "561D7E",
        enabled: true,
        builtin: "com.example.p2",
        objects: chain,
        connections: links,
        bundleID: "com.example.p2",
        variables: variables,
        userConfiguration: userConfiguration,
        rootPath: root
    )
}

private func run(
    _ objects: [WorkflowObject],
    argument: String,
    root: String = "/tmp/jfred-p2",
    variables: [String: String] = [:]
) async -> WorkflowRunState {
    let workflow = makeWorkflow(objects, root: root, variables: variables)
    let input = workflow.objects[0]
    let invocation = WorkflowInvocation(
        workflowID: workflow.id,
        inputID: input.id,
        keyword: "go",
        argument: argument,
        variables: variables
    )
    return await WorkflowEngine(workflow: workflow, runner: SilentRunner()).run(invocation: invocation)
}

private func presented(_ state: WorkflowRunState) -> WorkflowViewPresentation? {
    for effect in state.effects {
        if case .presentView(let view) = effect { return view }
    }
    return nil
}

struct WorkflowP2KindTests {
    @Test func rawTypesRoundTrip() {
        let kinds: [WorkflowObjectKind] = [
            .textView, .gridView, .imageView, .pdfView, .replace, .transform, .split, .dispatchKeyCombo,
        ]
        for kind in kinds {
            #expect(WorkflowObjectKind(rawType: kind.rawType) == kind)
            #expect(!kind.title.isEmpty)
            #expect(!kind.symbol.isEmpty)
        }
        #expect(WorkflowObjectKind(rawType: "alfred.workflow.userinterface.image") == .imageView)
        #expect(WorkflowObjectKind(rawType: "alfred.workflow.userinterface.grid") == .gridView)
        #expect(WorkflowObjectKind(rawType: "alfred.workflow.userinterface.pdf") == .pdfView)
        #expect(WorkflowObjectKind(rawType: "nope") == .unknown)
    }
}

struct WorkflowViewExecutionTests {
    @Test func textViewReadsStaticTextJSONAndInputFile() async throws {
        let staticObject = WorkflowObject(kind: .textView, config: [
            "text": .string("Hello {query}"),
            "footer": .string("end"),
            "behaviour": .integer(3),
        ])
        let staticState = await run([staticObject], argument: "Sam")
        guard case .text(let text) = presented(staticState) else {
            Issue.record("Expected a text view")
            return
        }
        #expect(text.text == "Hello Sam")
        #expect(text.footer == "end")
        #expect(text.behaviour == 3)
        #expect(text.isMarkdown)
        #expect(text.query == "Sam")
        #expect(!staticState.effects.contains { if case .largeType = $0 { return true }; return false })

        let json = """
        {"response":"# Hi","footer":"foot","rerun":1.5,"behaviour":2,"markdown":false,"variables":{"fruit":"pear"}}
        """
        let jsonState = await run([WorkflowObject(kind: .textView, config: ["text": .string("ignored")])], argument: json)
        guard case .text(let parsed) = presented(jsonState) else {
            Issue.record("Expected JSON text view")
            return
        }
        #expect(parsed.text == "# Hi")
        #expect(parsed.footer == "foot")
        #expect(parsed.rerun == 1.5)
        #expect(parsed.behaviour == 2)
        #expect(!parsed.isMarkdown)
        #expect(parsed.variables["fruit"] == "pear")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jfred-text-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("from file".utf8).write(to: root.appendingPathComponent("note.txt"))
        let fileState = await run(
            [WorkflowObject(kind: .textView, config: ["inputfile": .string("note.txt"), "text": .string("static")])],
            argument: "unused",
            root: root.path
        )
        guard case .text(let file) = presented(fileState) else {
            Issue.record("Expected file text view")
            return
        }
        #expect(file.text == "from file")
        #expect(file.inputFile == root.appendingPathComponent("note.txt").path)

        let encoded = try JSONEncoder().encode(parsed)
        let decoded = try JSONDecoder().decode(WorkflowTextViewState.self, from: encoded)
        #expect(decoded == parsed)
    }

    @Test func gridViewParsesJSONStaticItemsAndDirectories() async throws {
        let json = """
        {"columns":4,"aspect":"16:9","footer":"grid","items":[
          {"uid":"one","title":"One","subtitle":"Sub","arg":"a","icon":{"path":"icon.png"},"variables":{"k":"v"}},
          {"title":"Two","arg":["x","y"]}
        ]}
        """
        let jsonState = await run(
            [WorkflowObject(kind: .gridView, config: ["columns": .integer(6), "aspectratio": .string("1:1")])],
            argument: json,
            root: "/tmp/grid-root"
        )
        guard case .grid(let grid) = presented(jsonState) else {
            Issue.record("Expected a grid")
            return
        }
        #expect(grid.columns == 4)
        #expect(abs(grid.aspectRatio - (16.0 / 9.0)) < 0.001)
        #expect(grid.footer == "grid")
        #expect(grid.items.count == 2)
        #expect(grid.items[0].id == "one")
        #expect(grid.items[0].title == "One")
        #expect(grid.items[0].arg == "a")
        #expect(grid.items[0].iconPath == "/tmp/grid-root/icon.png")
        #expect(grid.items[0].variables["k"] == "v")
        #expect(grid.items[1].id == "1")
        #expect(grid.items[1].arg == "x\ny")

        let staticItems = #"[{"title":"Red","subtitle":"Colour","arg":"red"}]"#
        let staticState = await run(
            [WorkflowObject(kind: .gridView, config: ["items": .string(staticItems), "columns": .integer(3)])],
            argument: ""
        )
        guard case .grid(let configured) = presented(staticState) else {
            Issue.record("Expected static grid")
            return
        }
        #expect(configured.items.map(\.title) == ["Red"])
        #expect(configured.items[0].arg == "red")
        #expect(configured.columns == 3)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jfred-grid-\(UUID().uuidString)", isDirectory: true)
        let folder = root.appendingPathComponent("pics", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: folder.appendingPathComponent("b.txt"))
        try Data("a".utf8).write(to: folder.appendingPathComponent("a.txt"))
        try Data("a".utf8).write(to: folder.appendingPathComponent(".hidden"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("nested", isDirectory: true), withIntermediateDirectories: true)
        let single = root.appendingPathComponent("alone.txt")
        try Data("a".utf8).write(to: single)
        let directoryState = await run(
            [WorkflowObject(kind: .gridView)],
            argument: "pics\n\(single.path)",
            root: root.path
        )
        guard case .grid(let files) = presented(directoryState) else {
            Issue.record("Expected directory grid")
            return
        }
        #expect(files.items.map(\.title) == ["a.txt", "b.txt", "alone.txt"])
        #expect(files.items[0].arg.hasSuffix("/pics/a.txt"))
    }

    @Test func imageAndPDFResolvePaths() async throws {
        let image = await run(
            [WorkflowObject(kind: .imageView, config: [
                "image": .string("shots/pic.png"),
                "title": .string("Shot {query}"),
                "subtitle": .string("sub"),
            ])],
            argument: "noon",
            root: "/tmp/wf"
        )
        guard case .image(let shot) = presented(image) else {
            Issue.record("Expected an image")
            return
        }
        #expect(shot.path == "/tmp/wf/shots/pic.png")
        #expect(shot.title == "Shot noon")
        #expect(shot.subtitle == "sub")

        let imageJSON = #"{"path":"cover.jpg","title":"Cover","subtitle":"Art","footer":"end"}"#
        let fromJSON = await run([WorkflowObject(kind: .imageView, config: ["title": .string("no")])], argument: imageJSON, root: "/tmp/wf")
        guard case .image(let cover) = presented(fromJSON) else {
            Issue.record("Expected JSON image")
            return
        }
        #expect(cover.path == "/tmp/wf/cover.jpg")
        #expect(cover.title == "Cover")
        #expect(cover.footer == "end")

        let pdf = await run(
            [WorkflowObject(kind: .pdfView, config: ["path": .string("doc.pdf"), "page": .integer(4), "title": .string("Manual")])],
            argument: "",
            root: "/tmp/wf"
        )
        guard case .pdf(let document) = presented(pdf) else {
            Issue.record("Expected a PDF")
            return
        }
        #expect(document.path == "/tmp/wf/doc.pdf")
        #expect(document.initialPage == 4)
        #expect(document.title == "Manual")

        let pdfJSON = #"{"file":"/tmp/other.pdf","initialpage":2,"footer":"p"}"#
        let pdfFromJSON = await run([WorkflowObject(kind: .pdfView)], argument: pdfJSON, root: "/tmp/wf")
        guard case .pdf(let other) = presented(pdfFromJSON) else {
            Issue.record("Expected JSON PDF")
            return
        }
        #expect(other.path == "/tmp/other.pdf")
        #expect(other.initialPage == 2)
        #expect(other.footer == "p")
    }

    @Test func interactiveViewsPauseDownstreamAndReadConfigRerunAndScript() async throws {
        let grid = WorkflowObject(kind: .gridView, config: [
            "items": .string(#"[{"title":"One","arg":"1"}]"#),
        ])
        let downstream = WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])
        let state = await run([grid, downstream], argument: "")
        #expect(state.effects.count == 1)
        if case .presentView(.grid(let presentedGrid)) = state.effects.first {
            #expect(presentedGrid.items.count == 1)
        } else {
            Issue.record("Expected only grid presentation before user selection")
        }

        let text = WorkflowObject(kind: .textView, config: [
            "text": .string("Plain body"),
            "format": .string("plain"),
            "rerun": .number(2.5),
        ])
        let textState = await run([text, downstream], argument: "")
        #expect(textState.effects.count == 1)
        if case .presentView(.text(let presentedText)) = textState.effects.first {
            #expect(presentedText.rerun == 2.5)
            #expect(!presentedText.isMarkdown)
        } else {
            Issue.record("Expected text view with config rerun and plain format")
        }

        struct ScriptEchoRunner: WorkflowScriptRunning {
            let payload: String
            func run(_ request: WorkflowScriptRequest) async -> WorkflowScriptOutput {
                WorkflowScriptOutput(stdout: payload, status: 0)
            }
        }
        let scriptedText = WorkflowObject(kind: .textView, config: [
            "script": .string("echo ok"),
            "type": .integer(0),
        ])
        let workflow = makeWorkflow([scriptedText], root: "/tmp/jfred-p2")
        let invocation = WorkflowInvocation(
            workflowID: workflow.id,
            inputID: workflow.objects[0].id,
            keyword: "go",
            argument: "ignored"
        )
        let scripted = await WorkflowEngine(
            workflow: workflow,
            runner: ScriptEchoRunner(payload: #"{"response":"From script","footer":"live","rerun":1}"#)
        ).run(invocation: invocation)
        guard case .text(let live) = presented(scripted) else {
            Issue.record("Expected scripted text view")
            return
        }
        #expect(live.text == "From script")
        #expect(live.footer == "live")
        #expect(live.rerun == 1)
    }
}

struct WorkflowUtilityExecutionTests {
    @Test func replacePlainAndRegex() async throws {
        let plain = WorkflowObject(kind: .replace, config: [
            "replacewhat": .string("b"),
            "replacewith": .string(""),
            "replacemode": .integer(0),
            "casesensitive": .boolean(false),
        ])
        let plainState = await run([plain, WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])], argument: "AbC")
        #expect(plainState.effects == [.copy("AC")])

        let regex = WorkflowObject(kind: .replace, config: [
            "matchmode": .integer(1),
            "matchstring": .string(#"^(\d+(\.\d+)?).*"#),
            "replacestring": .string("$1"),
            "regexcaseinsensitive": .boolean(false),
            "regexmultiline": .boolean(false),
        ])
        let regexState = await run([regex, WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])], argument: "12.5 kg")
        #expect(regexState.effects == [.copy("12.5")])

        let sensitive = WorkflowObject(kind: .replace, config: [
            "replacewhat": .string("a"),
            "replacewith": .string("z"),
            "replacemode": .integer(0),
            "casesensitive": .boolean(true),
        ])
        let sensitiveState = await run([sensitive, WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])], argument: "aA")
        #expect(sensitiveState.effects == [.copy("zA")])
    }

    @Test func transformModes() async throws {
        let cases: [(Int, String, String)] = [
            (0, "  hi \n", "hi"),
            (1, "Ab", "AB"),
            (2, "Ab", "ab"),
            (3, "red blue", "Red Blue"),
            (5, "a-b c!", "abc"),
            (6, "abc", "cba"),
            (7, "a b", "a%20b"),
            (8, "a%20b", "a b"),
            (9, #"a<b>&"c'"#, "a&lt;b&gt;&amp;&quot;c&apos;"),
        ]
        for (mode, input, expected) in cases {
            let state = await run(
                [
                    WorkflowObject(kind: .transform, config: ["type": .integer(mode)]),
                    WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")]),
                ],
                argument: input
            )
            #expect(state.effects == [.copy(expected)], "mode \(mode)")
        }
        let named = await run(
            [
                WorkflowObject(kind: .transform, config: ["transform": .string("lowercase")]),
                WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")]),
            ],
            argument: "AbC"
        )
        #expect(named.effects == [.copy("abc")])
        let stripped = await run(
            [WorkflowObject(kind: .transform, config: ["type": .integer(4)]), WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])],
            argument: "café"
        )
        #expect(stripped.effects == [.copy("cafe")])
    }

    @Test func splitWritesArgumentsOrVariables() async throws {
        let arguments = WorkflowObject(kind: .split, config: [
            "delimiter": .string(","),
            "trim": .boolean(true),
            "discardempty": .boolean(true),
            "output": .integer(0),
        ])
        let argumentState = await run(
            [arguments, WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}|{var:split1}")])],
            argument: " a, ,b ,c"
        )
        #expect(argumentState.effects == [.copy("a b c|{var:split1}")])

        let variables = WorkflowObject(kind: .split, config: [
            "splitter": .string("\\n"),
            "output": .string("variables"),
        ])
        let variableState = await run(
            [variables, WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{var:split1}/{var:split2}")])],
            argument: "one\ntwo"
        )
        #expect(variableState.effects == [.copy("one/two")])
    }

    @Test func dispatchKeyComboReadsConfig() async throws {
        let object = WorkflowObject(kind: .dispatchKeyCombo, config: [
            "keycode": .integer(36),
            "keymod": .integer(Int(Hotkey.command)),
            "keychar": .string("{query}"),
            "count": .integer(2),
        ])
        let state = await run([object], argument: "k")
        #expect(state.effects == [.dispatchKeyCombo(keyCode: 36, modifiers: Hotkey.command, keyChar: "k", count: 2)])
    }

    @Test func externalTriggerEmitsEffect() async throws {
        let object = WorkflowObject(kind: .externalTrigger, config: [
            "externaltriggerid": .string("go-action"),
            "workflowbundleid": .string("self"),
            "passinputasargument": .boolean(true),
        ])
        let state = await run([object], argument: "payload")
        #expect(state.effects == [.runExternalTrigger(workflowID: "com.example.p2", triggerID: "go-action", argument: "payload")])

        let other = WorkflowObject(kind: .externalTrigger, config: [
            "triggerid": .string("legacy"),
            "workflowbundleid": .string("com.other.app"),
            "passinputasargument": .boolean(false),
        ])
        let legacy = await run([other], argument: "ignored")
        #expect(legacy.effects == [.runExternalTrigger(workflowID: "com.other.app", triggerID: "legacy", argument: "")])
    }

    @Test func debugLogUsesUsefulOrAllVariables() async throws {
        let variables = ["alfred_workflow_keyword": "go", "city": "Paris"]
        let useful = await run(
            [WorkflowObject(kind: .debug, config: ["text": .string("hello {query}")])],
            argument: "there",
            variables: variables
        )
        guard case .debugLog(let entry) = useful.effects.first else {
            Issue.record("Expected a debug log")
            return
        }
        #expect(useful.effects.count == 1)
        #expect(entry.message == "hello there")
        #expect(entry.query == "there")
        #expect(entry.variables == ["city": "Paris"])
        #expect(entry.objectTitle == "Debug")
        #expect(useful.logs.contains { $0.detail == entry.formatted })
        #expect(entry.formatted.contains("city: Paris"))
        #expect(!entry.formatted.contains("alfred_workflow_keyword"))

        let all = await run(
            [WorkflowObject(kind: .debug, config: ["text": .string("hello"), "allvariables": .boolean(true)])],
            argument: "there",
            variables: variables
        )
        guard case .debugLog(let full) = all.effects.first else {
            Issue.record("Expected a full debug log")
            return
        }
        #expect(full.variables["city"] == "Paris")
        #expect(full.variables["alfred_workflow_keyword"] == "go")
        #expect(all.logs.contains { $0.detail == full.formatted })

        let quiet = await run(
            [WorkflowObject(kind: .debug, config: ["text": .string("quiet"), "variables": .string("none")])],
            argument: "x",
            variables: variables
        )
        guard case .debugLog(let empty) = quiet.effects.first else {
            Issue.record("Expected an empty debug log")
            return
        }
        #expect(empty.variables.isEmpty)
        #expect(!empty.formatted.contains("Variables:"))
    }
}

struct WorkflowUserConfigurationTests {
    private func sample() -> [WorkflowValue] {
        [
            .object([
                "label": .string("Token"),
                "description": .string("API token"),
                "variable": .string("token"),
                "type": .string("textfield"),
                "config": .object([
                    "default": .string("abc"),
                    "placeholder": .string("token"),
                    "required": .boolean(true),
                    "trim": .boolean(true),
                ]),
            ]),
            .object([
                "label": .string("Notes"),
                "variable": .string("notes"),
                "type": .string("textarea"),
                "config": .object([
                    "default": .string("hi"),
                    "verticalsize": .integer(4),
                    "trim": .boolean(false),
                ]),
            ]),
            .object([
                "label": .string("Enabled"),
                "variable": .string("enabled"),
                "type": .string("checkbox"),
                "config": .object([
                    "default": .boolean(true),
                    "text": .string("Turn on"),
                ]),
            ]),
            .object([
                "label": .string("Mode"),
                "variable": .string("mode"),
                "type": .string("popupbutton"),
                "config": .object([
                    "default": .string("b"),
                    "pairs": .array([
                        .array([.string("Alpha"), .string("a")]),
                        .object(["label": .string("Beta"), "value": .string("b")]),
                    ]),
                ]),
            ]),
            .object([
                "label": .string("Folder"),
                "variable": .string("folder"),
                "type": .string("filepicker"),
                "config": .object([
                    "default": .string("~/Docs"),
                    "filtermode": .integer(1),
                    "placeholder": .string("Choose"),
                ]),
            ]),
            .object([
                "label": .string("Places"),
                "description": .string("Digits"),
                "variable": .string("places"),
                "type": .string("slider"),
                "config": .object([
                    "defaultvalue": .integer(3),
                    "minvalue": .integer(0),
                    "maxvalue": .integer(9),
                    "markercount": .integer(10),
                    "onlystoponmarkers": .boolean(true),
                ]),
            ]),
        ]
    }

    @Test func parsesEveryFieldAndKeepsOverridesClean() throws {
        var workflow = Workflow(
            name: "Config",
            author: "Tester",
            symbol: "bolt.fill",
            tint: "561D7E",
            enabled: true,
            builtin: nil,
            objects: [],
            connections: [],
            variables: ["token": "secret", "kept": "yes"],
            userConfiguration: sample()
        )
        let fields = workflow.userConfigurationFields
        #expect(fields.map(\.type) == [.textfield, .textarea, .checkbox, .popupbutton, .filepicker, .slider])
        #expect(fields[0].label == "Token")
        #expect(fields[0].description == "API token")
        #expect(fields[0].required)
        #expect(fields[0].placeholder == "token")
        #expect(fields[0].trim)
        #expect(fields[0].defaultValue == "abc")
        #expect(fields[1].verticalSize == 4)
        #expect(fields[1].defaultValue == "hi")
        #expect(fields[2].checkboxText == "Turn on")
        #expect(fields[2].environmentDefault == "1")
        #expect(fields[3].pairs.map(\.value) == ["a", "b"])
        #expect(fields[3].pairs.map(\.label) == ["Alpha", "Beta"])
        #expect(fields[4].filterMode == 1)
        #expect(fields[4].defaultValue == "~/Docs")
        #expect(fields[5].minValue == 0)
        #expect(fields[5].maxValue == 9)
        #expect(fields[5].markerCount == 10)
        #expect(fields[5].onlyStopOnMarkers)
        #expect(fields[5].environmentDefault == "3")
        #expect(workflow.effectiveConfigurationValue(for: "token") == "secret")
        #expect(workflow.effectiveConfigurationValue(for: "places") == "3")
        #expect(workflow.effectiveConfigurationValue(for: "enabled") == "1")
        #expect(workflow.configurationVariables["notes"] == "hi")

        workflow.settingConfigurationValue("abc", for: "token")
        #expect(workflow.variables["token"] == nil)
        #expect(workflow.effectiveConfigurationValue(for: "token") == "abc")
        workflow.settingConfigurationValue("zzz", for: "token")
        #expect(workflow.variables["token"] == "zzz")
        workflow.resettingConfigurationToDefaults()
        #expect(workflow.variables["token"] == nil)
        #expect(workflow.variables["kept"] == "yes")
        #expect(workflow.effectiveConfigurationValue(for: "places") == "3")
        #expect(workflow.resolvedVariables["kept"] == "yes")
        #expect(workflow.resolvedVariables["enabled"] == "1")
    }

    @Test func syncKeepsSavedVariableOverrides() {
        let current = Workflow(
            name: "Keep",
            author: "Tester",
            symbol: "bolt.fill",
            tint: "561D7E",
            enabled: true,
            builtin: "com.example.keep",
            objects: [WorkflowObject(kind: .keyword, config: ["keyword": .string("old")])],
            connections: [],
            bundleID: "com.example.keep",
            version: "1.0",
            variables: ["token": "secret", "region": "us"],
            rootPath: "/old",
            definitionVersion: 1
        )
        let imported = Workflow(
            name: "Keep",
            author: "Tester",
            symbol: "puzzlepiece.extension",
            tint: WorkflowImporter.tint(for: "com.example.keep"),
            enabled: true,
            builtin: "com.example.keep",
            objects: [WorkflowObject(kind: .keyword, config: ["keyword": .string("new")])],
            connections: [],
            bundleID: "com.example.keep",
            version: "2.0",
            variables: ["token": "default", "region": "eu", "fresh": "1"],
            rootPath: "/new",
            definitionVersion: 1
        )
        let merged = WorkflowSync.merge(existing: [current], imported: [imported])
        let kept = merged.first { $0.bundleID == "com.example.keep" }
        #expect(kept?.variables["token"] == "secret")
        #expect(kept?.variables["region"] == "us")
        #expect(kept?.variables["fresh"] == "1")
        #expect(kept?.version == "2.0")
        #expect(kept?.id == current.id)
    }
}

struct LauncherScreenPolicyTests {
    @Test func resolvesEachPolicy() {
        let mouse = CGRect(x: 0, y: 0, width: 800, height: 600)
        let active = CGRect(x: 1000, y: 0, width: 800, height: 600)
        let main = CGRect(x: 2000, y: 0, width: 800, height: 600)
        let remembered = LauncherPlacement(top: 500, centerX: 400)
        let mousePlacement = LauncherPlacement.resolved(
            policy: .mouseScreen,
            remembered: remembered,
            mouseVisible: mouse,
            activeWindowVisible: active,
            defaultVisible: main
        )
        #expect(mousePlacement == .initial(on: mouse))
        let activePlacement = LauncherPlacement.resolved(
            policy: .activeWindowScreen,
            remembered: nil,
            mouseVisible: mouse,
            activeWindowVisible: active,
            defaultVisible: main
        )
        #expect(activePlacement == .initial(on: active))
        let fallback = LauncherPlacement.resolved(
            policy: .activeWindowScreen,
            remembered: nil,
            mouseVisible: mouse,
            activeWindowVisible: nil,
            defaultVisible: main
        )
        #expect(fallback == .initial(on: mouse))
        let standard = LauncherPlacement.resolved(
            policy: .defaultScreen,
            remembered: remembered,
            mouseVisible: mouse,
            activeWindowVisible: active,
            defaultVisible: main
        )
        #expect(standard == .initial(on: main))
        let kept = LauncherPlacement.resolved(
            policy: .rememberPosition,
            remembered: remembered,
            mouseVisible: mouse,
            activeWindowVisible: active,
            defaultVisible: main
        )
        #expect(kept == remembered)
        let gone = LauncherPlacement(top: 100, centerX: -4000)
        let recovered = LauncherPlacement.resolved(
            policy: .rememberPosition,
            remembered: gone,
            mouseVisible: mouse,
            activeWindowVisible: active,
            defaultVisible: main,
            visibleFrames: [mouse, active, main]
        )
        #expect(recovered == .initial(on: mouse))
    }

    @Test func preferencesDecodeNewFieldsWithDefaults() throws {
        let preferences = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(preferences.launcherScreenPolicy == .mouseScreen)
        #expect(preferences.doubleTapModifier == .none)
        #expect(preferences.doubleTapAction == .launcher)
        #expect(preferences.doubleTapThreshold == 0.35)
        var edited = Preferences()
        edited.launcherScreenPolicy = .rememberPosition
        edited.doubleTapModifier = .option
        edited.doubleTapAction = .snippets
        edited.doubleTapThreshold = 0.2
        let data = try JSONEncoder().encode(edited)
        let decoded = try JSONDecoder().decode(Preferences.self, from: data)
        #expect(decoded.launcherScreenPolicy == .rememberPosition)
        #expect(decoded.doubleTapModifier == .option)
        #expect(decoded.doubleTapAction == .snippets)
        #expect(decoded.doubleTapThreshold == 0.2)
    }
}

struct ModifierDoubleTapTests {
    @Test func firesOnlyOnACleanSoloDoubleTap() {
        var detector = ModifierDoubleTapDetector(target: .command, threshold: 0.35, holdLimit: 0.3)
        var fired = detector.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.1)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0.2)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.25)
        #expect(fired)

        detector = ModifierDoubleTapDetector(target: .command, threshold: 0.35)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.1)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0.5)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.55)
        #expect(!fired)
        #expect(detector.phase == .firstUp(0.55))

        detector = ModifierDoubleTapDetector(target: .command, threshold: 0.35, holdLimit: 0.3)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.31)
        #expect(!fired)
        #expect(detector.phase == .idle)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0.4)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.5)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0.6)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.7)
        #expect(fired)

        detector = ModifierDoubleTapDetector(target: .command)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [.command, .option], timestamp: 0.05)
        #expect(!fired)
        #expect(detector.phase == .idle)

        detector = ModifierDoubleTapDetector(target: .command)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.05)
        #expect(!fired)
        fired = detector.keyDown(timestamp: 0.1)
        #expect(!fired)
        #expect(detector.phase == .idle)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0.12)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.15)
        #expect(!fired)

        detector = ModifierDoubleTapDetector(target: .option)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.05)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [.command], timestamp: 0.1)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 0.15)
        #expect(!fired)

        var disabled = ModifierDoubleTapDetector(target: .none)
        fired = disabled.flagsChanged(modifiers: [.command], timestamp: 0)
        #expect(!fired)
        fired = disabled.flagsChanged(modifiers: [], timestamp: 0.05)
        #expect(!fired)
        fired = disabled.flagsChanged(modifiers: [.command], timestamp: 0.1)
        #expect(!fired)
        fired = disabled.flagsChanged(modifiers: [], timestamp: 0.15)
        #expect(!fired)
    }

    @Test func holdAtTheLimitStillCounts() {
        var detector = ModifierDoubleTapDetector(target: .shift, threshold: 0.35, holdLimit: 0.3)
        var fired = detector.flagsChanged(modifiers: [.shift], timestamp: 1)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 1.3)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [.shift], timestamp: 1.4)
        #expect(!fired)
        fired = detector.flagsChanged(modifiers: [], timestamp: 1.7)
        #expect(fired)
    }
}

struct WorkflowCanvasLogicTests {
    @Test func viewportClampsAndZoomsAroundAPoint() {
        let view = CanvasViewport(scale: 10, offset: WorkflowPoint())
        #expect(view.scale == 2.5)
        #expect(CanvasViewport(scale: 0.1).scale == 0.35)
        let start = CanvasViewport(scale: 1, offset: WorkflowPoint(x: 10, y: 20))
        let anchor = WorkflowPoint(x: 110, y: 70)
        let canvas = start.viewToCanvas(anchor)
        #expect(canvas.x == 100)
        #expect(canvas.y == 50)
        let zoomed = start.zoomAround(anchor, to: 2)
        #expect(zoomed.scale == 2)
        let stayed = zoomed.viewToCanvas(anchor)
        #expect(stayed.x == canvas.x)
        #expect(stayed.y == canvas.y)
        #expect(zoomed.canvasToView(canvas) == anchor)
        #expect(start.zoomAround(anchor, to: 9).scale == 2.5)
    }

    @Test func marqueeTranslationAndConnections() {
        let first = UUID()
        let second = UUID()
        let third = UUID()
        let nodes = [
            CanvasNodeFrame(id: first, frame: CGRect(x: 0, y: 0, width: 100, height: 40)),
            CanvasNodeFrame(id: second, frame: CGRect(x: 200, y: 200, width: 10, height: 10)),
            CanvasNodeFrame(id: third, frame: CGRect(x: 90, y: 30, width: 20, height: 20)),
        ]
        #expect(WorkflowCanvasLogic.hitTest(marquee: CGRect(x: 90, y: 30, width: 20, height: 20), nodes: nodes) == [first, third])

        let objects = [
            WorkflowObject(id: first, kind: .keyword, position: WorkflowPoint(x: 0, y: 0)),
            WorkflowObject(id: second, kind: .clipboard, position: WorkflowPoint(x: 10, y: 10)),
        ]
        let moved = WorkflowCanvasLogic.translated(objects: objects, ids: [first], dx: 5, dy: -2)
        #expect(moved[0].position.x == 5)
        #expect(moved[0].position.y == -2)
        #expect(moved[1].position.x == 10)

        let existing = [WorkflowConnection(source: first, destination: second)]
        #expect(WorkflowCanvasLogic.connectionIssue(source: first, destination: first, existing: existing) == .selfLoop)
        #expect(WorkflowCanvasLogic.connectionIssue(source: first, destination: second, existing: existing) == .duplicate)
        #expect(WorkflowCanvasLogic.connectionIssue(source: first, destination: second, modifiers: Int(Hotkey.command), existing: existing) == nil)
        #expect(WorkflowCanvasLogic.connectionIssue(source: second, destination: first, existing: existing) == nil)
    }

    @Test func copyAndPasteRemapsTheSubgraph() {
        let first = WorkflowObject(id: UUID(), kind: .keyword, position: WorkflowPoint(x: 10, y: 20))
        let second = WorkflowObject(id: UUID(), kind: .clipboard, position: WorkflowPoint(x: 40, y: 20))
        let outside = WorkflowObject(id: UUID(), kind: .notification, position: WorkflowPoint(x: 80, y: 20))
        let links = [
            WorkflowConnection(source: first.id, destination: second.id),
            WorkflowConnection(source: second.id, destination: outside.id),
        ]
        let clipboard = WorkflowCanvasClipboard.copy(objects: [first, second], connections: links)
        #expect(clipboard.objects.count == 2)
        #expect(clipboard.connections.count == 1)
        #expect(clipboard.objects.map(\.id).contains(first.id) == false)
        #expect(clipboard.connections[0].source == clipboard.objects[0].id)
        #expect(clipboard.connections[0].destination == clipboard.objects[1].id)
        #expect(clipboard.objects[0].position.x == 10)

        let pasted = clipboard.pasted(dx: 32, dy: 16)
        #expect(pasted.objects[0].id != clipboard.objects[0].id)
        #expect(pasted.objects[0].position.x == 42)
        #expect(pasted.objects[0].position.y == 36)
        #expect(pasted.objects[1].position.x == 72)
        #expect(pasted.connections.count == 1)
        #expect(pasted.connections[0].source == pasted.objects[0].id)
        #expect(pasted.connections[0].destination == pasted.objects[1].id)
        let originals = Set(clipboard.objects.map(\.id))
        #expect(!originals.contains(pasted.connections[0].source))
    }
}

private extension WorkflowObject {
    init(id: UUID, kind: WorkflowObjectKind, position: WorkflowPoint) {
        self.init(id: id, alfredUID: id.uuidString, type: kind.rawType, config: [:], position: position)
    }
}

struct ScriptingDictionaryTests {
    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    @Test func scriptingDictionaryIsValidXML() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Jfred.sdef"))
        let document = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        #expect(document.rootElement()?.name == "dictionary")
        let suites = try document.nodes(forXPath: "//suite").compactMap { $0 as? XMLElement }
        let suiteNames = suites.compactMap { $0.attribute(forName: "name")?.stringValue }
        #expect(suiteNames.contains("Standard Suite"))
        #expect(suiteNames.contains("Jfred Suite"))
        let standard = try #require(suites.first { $0.attribute(forName: "name")?.stringValue == "Standard Suite" })
        #expect(standard.attribute(forName: "code")?.stringValue == "core")
        let codes = suites.compactMap { $0.attribute(forName: "code")?.stringValue }
        #expect(codes.allSatisfy { $0.count == 4 && !$0.contains("?") })
        let classNames = try document.nodes(forXPath: "//class").compactMap { ($0 as? XMLElement)?.attribute(forName: "name")?.stringValue }
        #expect(classNames.contains("application"))
        #expect(!classNames.contains("document"))
        let cocoaClasses = try document.nodes(forXPath: "//class/cocoa").compactMap { ($0 as? XMLElement)?.attribute(forName: "class")?.stringValue }
        #expect(cocoaClasses.contains("NSApplication"))
        #expect(!cocoaClasses.contains("NSDocument"))
        let commands = try document.nodes(forXPath: "//command").compactMap { $0 as? XMLElement }
        let search = try #require(commands.first { $0.attribute(forName: "name")?.stringValue == "search" })
        #expect(try search.nodes(forXPath: "cocoa/@class").first?.stringValue == "JfredSearchCommand")
        let searchDirect = try #require(search.nodes(forXPath: "direct-parameter").first as? XMLElement)
        #expect(searchDirect.attribute(forName: "type")?.stringValue == "text")
        #expect(searchDirect.attribute(forName: "optional")?.stringValue == "yes")
        let show = try #require(search.nodes(forXPath: "parameter[@name='show']").first as? XMLElement)
        #expect(show.attribute(forName: "type")?.stringValue == "boolean")
        #expect(show.attribute(forName: "optional")?.stringValue == "yes")
        let run = try #require(commands.first { $0.attribute(forName: "name")?.stringValue == "run trigger" })
        #expect(try run.nodes(forXPath: "cocoa/@class").first?.stringValue == "JfredRunTriggerCommand")
        let trigger = try #require(run.nodes(forXPath: "direct-parameter").first as? XMLElement)
        #expect(trigger.attribute(forName: "type")?.stringValue == "text")
        #expect(trigger.attribute(forName: "optional") == nil)
        let workflow = try #require(run.nodes(forXPath: "parameter[@name='in workflow']").first as? XMLElement)
        #expect(workflow.attribute(forName: "type")?.stringValue == "text")
        let argument = try #require(run.nodes(forXPath: "parameter[@name='with argument']").first as? XMLElement)
        #expect(argument.attribute(forName: "optional")?.stringValue == "yes")
        #expect(argument.attribute(forName: "type")?.stringValue == "text")
    }

    @Test func infoPlistEnablesAppleScript() throws {
        let plist = try String(contentsOf: root.appendingPathComponent("Info.plist"), encoding: .utf8)
        let enabled = try #require(plist.range(of: "<key>NSAppleScriptEnabled</key>"))
        let tail = plist[enabled.upperBound...].prefix(40)
        #expect(tail.contains("<true/>"))
        #expect(plist.contains("<key>OSAScriptingDefinition</key>"))
        #expect(plist.contains("<string>Jfred.sdef</string>"))
        let script = try String(contentsOf: root.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        #expect(script.contains("Resources/Jfred.sdef"))
        #expect(script.contains("$APP/Contents/Resources/Jfred.sdef"))
    }
}
