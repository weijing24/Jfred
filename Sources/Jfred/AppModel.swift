import AppKit
import JfredCore
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

enum AppRuntime {
    @MainActor static var model: AppModel?
    @MainActor static var openPreferences: (() -> Void)?
    /// Quit Jfred, the status menu, and killing this process. Dock Quit stays resident.
    @MainActor static var explicitQuit = false
    /// macOS is logging out, restarting or shutting down; let it quit Jfred.
    @MainActor static var systemPoweringOff = false
    /// True when macOS started Jfred as a login item; don't steal focus then.
    @MainActor static var launchedAsLoginItem = false
    /// Offscreen Preferences render used for visual checks. Never installs
    /// hotkeys or loads the user's saved state.
    @MainActor static var renderPreferencesOnly = false
}

enum Seed {
    static func workflows() -> [Workflow] {
        []
    }

    static func snippets() -> [Snippet] {
        [
            Snippet(name: "Date", keyword: ";date", text: "{date}"),
            Snippet(name: "Time", keyword: ";time", text: "{time}"),
            Snippet(name: "ISO timestamp", keyword: ";iso", text: "{iso}"),
        ]
    }
}

@MainActor
@Observable
final class AppModel {
    // Saved state. Each change marks the file it lives in, so a save writes
    // only the files that changed: state.json, clips.json or usage.json.
    var preferences = Preferences() { didSet { if !suppressMainDirty { unsavedSections.insert(.main) } } }
    var workflows: [Workflow] = [] { didSet { unsavedSections.insert(.main) } }
    var snippets: [Snippet] = [] { didSet { unsavedSections.insert(.main) } }
    var clips: [ClipItem] {
        get { clipboardCoordinator.clips }
        set { clipboardCoordinator.updateFromBinding(newValue) }
    }
    var usage: [UsageEvent] = [] { didSet { unsavedSections.insert(.usage) } }
    var knowledge: [String: String] = [:] { didSet { if !suppressLocalDirty { unsavedLocalKnowledge = true } } }
    var selections: [String: SelectionStat] = [:] { didSet { if !suppressLocalDirty { unsavedLocalSelections = true } } }
    /// Per-query selection counts, keyed by the folded query. Loaded from SQLite.
    var queryWeights: [String: [String: SelectionStat]] = [:]
    /// Browser history rows for the current search. Loaded off the main actor.
    var browserHistory: [BookmarkRecord] = []
    var apps: [AppRecord] = []
    var links: [LinkRecord] = []
    var actionsTab = "General"
    var showSnippetExpansionOptions = false
    var workflowSelection: Int? = nil
    var workflowDragIndex: Int? = nil
    private var transientItem: SearchResult?
    var debuggerVisible = false
    var debugLines: [String] = []
    var workflowDebugEntries: [WorkflowDebugEntry] {
        get { workflowCoordinator.workflowDebugEntries }
        set { workflowCoordinator.workflowDebugEntries = newValue }
    }
    var workflowDebugLogs: [String] {
        get { workflowCoordinator.workflowDebugLogs }
        set { workflowCoordinator.workflowDebugLogs = newValue }
    }
    var debugQuery = "test"
    var debugCursor = 0
    var debugWorkflowID: UUID?
    var debugBreakpoints: Set<Int> = []
    var debugPaused = false
    var showThemeEditor = false
    var helpQuery = ""
    var selectionHotkeyWarning: String {
        get { hotkeyCoordinator.selectionHotkeyWarning }
        set { hotkeyCoordinator.selectionHotkeyWarning = newValue }
    }
    var clipboardHotkeyWarning: String {
        get { hotkeyCoordinator.clipboardHotkeyWarning }
        set { hotkeyCoordinator.clipboardHotkeyWarning = newValue }
    }
    var actionPanelVisible: Bool {
        get { universalActionsCoordinator.actionPanelVisible }
        set { universalActionsCoordinator.actionPanelVisible = newValue }
    }
    var actionIndex: Int {
        get { universalActionsCoordinator.actionIndex }
        set { universalActionsCoordinator.actionIndex = newValue }
    }
    var launcherActions: [LauncherAction] {
        get { universalActionsCoordinator.launcherActions }
        set { universalActionsCoordinator.launcherActions = newValue }
    }
    var opItems: [AppRecord] = []
    /// Prepared match keys for apps, links, snippets and the other searchable
    /// records. Refreshed before each search; only changed sections rebuild.
    private(set) var updatePhase: UpdatePhase = .idle
    private(set) var pendingUpdate: UpdateRelease?
    private(set) var updateNotes = ""
    private var updateCatalog = UpdateCatalog(releases: [], publishedCount: 0)
    private var updateCatalogSource: UpdateFeedSource = .api
    private var updateCatalogReady = false
    private var updateGeneration = 0

    var updateReady: Bool {
        switch updatePhase {
        case .available, .downloading, .installing: return true
        case .failed: return pendingUpdate != nil
        default: return false
        }
    }

    var updateStatusLine: String {
        switch updatePhase {
        case .idle: "not checked"
        case .checking: "checking"
        case .current: "up to date"
        case .available: "available \(pendingUpdate?.version ?? "")"
        case .downloading: "downloading"
        case .installing: "installing"
        case .failed(let message): "failed: \(message)"
        }
    }

    var query = ""
    var results: [SearchResult] = []
    var selection = 0
    var launcherVisible = false
    var activeWorkflowView: WorkflowViewPresentation? {
        get { workflowCoordinator.activeWorkflowView }
        set { workflowCoordinator.activeWorkflowView = newValue }
    }
    var workflowGridFilter: String {
        get { workflowCoordinator.workflowGridFilter }
        set { workflowCoordinator.workflowGridFilter = newValue }
    }
    var workflowGridSelection: Int {
        get { workflowCoordinator.workflowGridSelection }
        set { workflowCoordinator.workflowGridSelection = newValue }
    }
    var workflowImageScale: Double {
        get { workflowCoordinator.workflowImageScale }
        set { workflowCoordinator.workflowImageScale = newValue }
    }
    var workflowImageOffsetWidth: Double {
        get { workflowCoordinator.workflowImageOffsetWidth }
        set { workflowCoordinator.workflowImageOffsetWidth = newValue }
    }
    var workflowImageOffsetHeight: Double {
        get { workflowCoordinator.workflowImageOffsetHeight }
        set { workflowCoordinator.workflowImageOffsetHeight = newValue }
    }
    var workflowImageFit: Bool {
        get { workflowCoordinator.workflowImageFit }
        set { workflowCoordinator.workflowImageFit = newValue }
    }
    var workflowPDFPage: Int {
        get { workflowCoordinator.workflowPDFPage }
        set { workflowCoordinator.workflowPDFPage = newValue }
    }
    var workflowPDFPageCount: Int {
        get { workflowCoordinator.workflowPDFPageCount }
        set { workflowCoordinator.workflowPDFPageCount = newValue }
    }
    var workflowPDFContinuous: Bool {
        get { workflowCoordinator.workflowPDFContinuous }
        set { workflowCoordinator.workflowPDFContinuous = newValue }
    }
    var workflowPDFZoom: Double {
        get { workflowCoordinator.workflowPDFZoom }
        set { workflowCoordinator.workflowPDFZoom = newValue }
    }
    var workflowViewRerunDeadline: Date? {
        get { workflowCoordinator.workflowViewRerunDeadline }
        set { workflowCoordinator.workflowViewRerunDeadline = newValue }
    }
    var workflowViewRefreshing: Bool {
        get { workflowCoordinator.workflowViewRefreshing }
        set { workflowCoordinator.workflowViewRefreshing = newValue }
    }
    var launcherDragActive: Bool {
        get { workflowCoordinator.launcherDragActive }
        set { workflowCoordinator.launcherDragActive = newValue }
    }
    var doubleTapWarning: String {
        get { hotkeyCoordinator.doubleTapWarning }
        set { hotkeyCoordinator.doubleTapWarning = newValue }
    }
    var fileBuffer: [SearchResult] {
        get { universalActionsCoordinator.fileBuffer }
        set { universalActionsCoordinator.fileBuffer = newValue }
    }
    var hotkeyWarning: String {
        get { hotkeyCoordinator.hotkeyWarning }
        set { hotkeyCoordinator.hotkeyWarning = newValue }
    }
    var snippetExpansionWarning = ""
    var hotkeyFieldFocused: Bool {
        get { hotkeyCoordinator.hotkeyFieldFocused }
        set { hotkeyCoordinator.hotkeyFieldFocused = newValue }
    }
    var debugLine = "Debugger Stopped"
    var prefsQuery = ""
    var fileSearchTab = "Search"
    var clipboardTab = "History"
    var snippetCollectionFilter = ""
    var snippetSearch = ""
    var selectedSnippetID: UUID?
    var webSearchTab = "Search"
    var webSearchFilter = ""
    var webSearchOnlyEnabled = false
    var selectedWebSearchID: String?
    var section: PrefSection = PrefSection(rawValue: PreferencesSidebar.defaultSelection) ?? .general
    var feature: FeatureID = .defaultResults
    var selectedWorkflow: UUID?
    var focusToken = 0
    /// Alfred-style Clipboard History Viewer. The query is a filter, not a launcher search.
    var clipboardViewerActive = false
    /// Select the whole query when the field becomes first responder. Clipboard
    /// viewer and prefilled keywords leave the caret at the end.
    var selectAllOnFocus = false
    var isClipboardViewerVisible: Bool {
        clipboardViewerActive || ClipboardPreview.isViewerQuery(query, keyword: preferences.clipboardViewerKeyword)
    }
    var featureSheet: FeatureSheet?
    var selectedScopePath: String?
    var workflowFilter = ""
    var editingWorkflowID: UUID?
    var workflowSnapshot: Workflow?
    var workflowIsNew = false
    var showTemplates = false
    var selectedWorkflowObject: UUID?
    var selectedWorkflowObjectIDs: Set<UUID> {
        get { workflowCoordinator.selectedWorkflowObjectIDs }
        set { workflowCoordinator.selectedWorkflowObjectIDs = newValue }
    }
    var workflowClipboard: WorkflowCanvasClipboard? {
        get { workflowCoordinator.workflowClipboard }
        set { workflowCoordinator.workflowClipboard = newValue }
    }
    var workflowUndoManager: UndoManager { workflowCoordinator.workflowUndoManager }
    var workflowUndoGeneration: Int {
        get { workflowCoordinator.workflowUndoGeneration }
        set { workflowCoordinator.workflowUndoGeneration = newValue }
    }
    var workflowDebugState: WorkflowRunState?
    var debugLoggedCount = 0
    var debugAppliedEffects = 0
    var workflowDragObjectID: UUID?
    var workflowDragStart: WorkflowPoint?
    var workflowPaletteVisible = true
    var workflowPaletteFilter = ""
    var workflowPaletteExpanded: Set<String> = ["Favourites"]
    var workflowConfigPresented = false
    var workflowConfigShowsWorkflow = false
    var workflowConfigEditsMetadata = false
    var workflowConfigSnapshot: Workflow?
    var importNote = ""
    var workflowImportStatus = ""
    var hideDisabledWorkflows = false
    var showStatusItem: Bool {
        get { knowledge["statusItem"] != "hidden" }
        set {
            knowledge["statusItem"] = newValue ? "shown" : "hidden"
            refreshStatusItem()
            scheduleSave()
        }
    }

    /// "Searching…" or "Running…" while a file search or Script Filter is
    /// pending; the launcher shows a spinner in the query field.
    private(set) var searchingSubtitle: String?
    private var historyCursor: Int?
    private var fromHistory = false
    /// Hotkeys that failed to register, shown in the Workflows pane.
    var workflowHotkeyWarnings: [String] {
        get { hotkeyCoordinator.workflowHotkeyWarnings }
        set { hotkeyCoordinator.workflowHotkeyWarnings = newValue }
    }
    @ObservationIgnored let hotkeyCoordinator = HotkeyCoordinator()
    @ObservationIgnored let universalActionsCoordinator = UniversalActionsCoordinator()
    @ObservationIgnored let clipboardCoordinator = ClipboardCoordinator()
    @ObservationIgnored let workflowCoordinator = WorkflowCoordinator()
    @ObservationIgnored let searchCoordinator = SearchCoordinator()
    /// The app that was frontmost before Jfred. Read by launcher placement when
    /// Jfred itself is frontmost, so the active-window screen stays the previous app.
    private(set) var previousApp: NSRunningApplication?
    /// Bumped whenever the launcher is shown, hidden or given a transient
    /// item, so work that finishes later can tell the user has moved on.
    @ObservationIgnored private var launcherEpoch = 0
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var clipboardTimer: Timer?
    /// Sections changed since the last save.
    @ObservationIgnored private var unsavedSections: StateSections = []
    @ObservationIgnored private var unsavedLocalKnowledge = false
    @ObservationIgnored private var unsavedLocalSelections = false
    @ObservationIgnored private var suppressLocalDirty = false
    @ObservationIgnored private var suppressMainDirty = false
    /// True when the next `state.json` write must also refresh local SQLite tables.
    @ObservationIgnored private var mainNeedsLocalSync = false
    @ObservationIgnored private var lastHistoryReload: Date?
    /// Tests turn this off so a preference edit does not write the user's state.
    @ObservationIgnored var persistsEdits = true
    /// Sync-folder migration. Tests replace this to observe the new folder.
    @ObservationIgnored var migrateImportedWorkflows: (String) -> Void = { folder in
        JfredStore.migrateImportedWorkflowsIfNeeded(syncFolder: folder)
    }
    /// Encodes and writes snapshots off the main thread.
    @ObservationIgnored private let stateWriter = StateWriter()
    /// Where the last save went; a new support folder gets every file.
    @ObservationIgnored private var lastSaveDirectory: URL?
    var launcher: LauncherController?
    private var didStart = false
    private var suppressPrompts: Bool {
        ProcessInfo.processInfo.environment["JLFRED_LOCAL_NO_PROMPTS"] == "1"
    }

    init() {
        wireCoordinators()
    }

    private func wireCoordinators() {
        hotkeyCoordinator.host = self
        universalActionsCoordinator.host = self
        if let live = universalActionsCoordinator.fileActions as? LiveFileActionPerformer {
            live.services = LiveFileActionPerformer.Services(
                escapePathForTerminal: { [weak self] in self?.preferences.fileEscapePathForTerminal ?? false },
                hideLauncher: { [weak self] reactivate in self?.hideLauncher(reactivate: reactivate) },
                resignDialog: { [weak self] in self?.resignLauncherForDialog() },
                writeClipboard: { [weak self] text in self?.writeClipboard(text) },
                browse: { [weak self] path in
                    guard let self else { return }
                    self.universalActionsCoordinator.closeActions()
                    self.fromHistory = true
                    self.query = path
                },
                runTerminal: { [weak self] command in self?.runInTerminal(command) }
            )
        }
        clipboardCoordinator.onClipsEdited = { [weak self] in
            self?.unsavedSections.insert(.clips)
            self?.scheduleSave()
        }
        workflowCoordinator.host = self
        workflowCoordinator.editor = self
        searchCoordinator.host = self
        workflowCoordinator.onChange = { [weak self] in
            self?.searchCoordinator.republish()
            self?.refreshSearching()
        }
        searchCoordinator.onRefreshSearching = { [weak self] in
            self?.refreshSearching()
        }
        searchCoordinator.syncWorkflows = { [weak self] matches, delay in
            self?.workflowCoordinator.sync(matches, automaticDelay: delay)
        }
        searchCoordinator.workflowRows = { [weak self] in
            self?.workflowCoordinator.displayRows ?? []
        }
        searchCoordinator.workflowScriptBusy = { [weak self] in
            self?.workflowCoordinator.scriptBusy ?? false
        }
        searchCoordinator.workflowFileBusy = { [weak self] in
            self?.workflowCoordinator.fileBusy ?? false
        }
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        searchCoordinator.searchDebounceMs = 35
        load()
        if selectedWorkflow == nil { selectedWorkflow = workflows.first?.id }
        launcher = LauncherController(model: self)
        launcher?.install()
        refreshStatusItem()
        applyHotkeys()
        if !suppressPrompts {
            applyLoginItem()
            applyExpander()
        }
        reindex()
        reloadLinks()
        if preferences.onePasswordEnabled { reloadOnePassword() }
        syncActivationPolicy()
        IndexWatch.shared.start(preferences: preferences) { [weak self] in
            self?.reindex()
        }
        clipboardCoordinator.clipChange = NSPasteboard.general.changeCount
        clipboardTimer?.invalidate()
        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.clipboardCoordinator.poll(preferences: self.preferences)
                self.pruneFileBuffer()
            }
        }
        if !suppressPrompts {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    func scheduleSearch() {
        searchCoordinator.schedule()
    }

    /// "Searching…" while a Spotlight query runs, "Running…" while a Script Filter runs.
    private func refreshSearching() {
        let subtitle: String?
        if workflowCoordinator.scriptBusy {
            subtitle = "Running…"
        } else if searchCoordinator.searching || searchCoordinator.fileBusy || workflowCoordinator.fileBusy {
            subtitle = "Searching…"
        } else {
            subtitle = nil
        }
        if searchingSubtitle != subtitle { searchingSubtitle = subtitle }
    }

    func setWorkflowModifiers(_ flags: NSEvent.ModifierFlags) {
        workflowCoordinator.setModifiers(flags)
    }

    func toggleLauncher() {
        if launcherVisible && clipboardViewerActive {
            clipboardViewerActive = false
            transientItem = nil
            query = ""
            selection = 0
            selectAllOnFocus = false
            focusToken += 1
            scheduleSearch()
            launcher?.layout(animated: false)
            return
        }
        if launcherVisible { hideLauncher(reactivate: true) } else { showLauncher() }
    }

    func showLauncher() {
        workflowCoordinator.cancelWorkflowViewWork()
        workflowCoordinator.activeWorkflowView = nil
        launcherEpoch += 1
        transientItem = nil
        searchCoordinator.beginSession()
        record(category: "hotkeys")
        previousApp = NSWorkspace.shared.frontmostApplication
        if previousApp?.bundleIdentifier == Bundle.main.bundleIdentifier { previousApp = nil }
        clipboardViewerActive = false
        var restoredLatest = false
        if preferences.showLatestQuery, let date = preferences.lastQueryDate, Date().timeIntervalSince(date) < 300, let latest = preferences.recentQueries.first {
            fromHistory = true
            query = latest
            restoredLatest = !latest.isEmpty
        } else if query.isEmpty {
            results = []
        }
        selectAllOnFocus = restoredLatest
        launcherVisible = true
        universalActionsCoordinator.resetActionPanel()
        focusToken += 1
        SnippetExpander.shared.setSuspended(true)
        if previousApp != nil { sinkPreferencesBehindOtherApps() }
        reloadBrowserHistoryIfNeeded()
        scheduleSearch()
        launcher?.show()
    }

    func hideLauncher(reactivate: Bool) {
        if launcherDragActive { return }
        let wasClipboardViewer = clipboardViewerActive
        clipboardViewerActive = false
        selectAllOnFocus = false
        workflowCoordinator.cancelWorkflowViewWork()
        workflowCoordinator.activeWorkflowView = nil
        launcherEpoch += 1
        searchCoordinator.cancel()
        workflowCoordinator.stop()
        transientItem = nil
        launcherVisible = false
        universalActionsCoordinator.resetActionPanel()
        if !preferences.showLatestQuery || wasClipboardViewer {
            query = ""
            results = []
            selection = 0
            searchCoordinator.renderedQuery = ""
        }
        SnippetExpander.shared.setSuspended(false)
        launcher?.hide()
        if reactivate, let previousApp {
            previousApp.activate()
            DispatchQueue.main.async { self.restorePreferencesLevel() }
        } else {
            restorePreferencesLevel()
        }
    }

    private var preferencesLevelBeforeLauncher: NSWindow.Level?

    /// Preferences is a normal window. Once this app activates, macOS raises it
    /// over Finder. Drop it below normal windows while the launcher is up.
    private func sinkPreferencesBehindOtherApps() {
        guard let window = preferencesWindow(), preferencesLevelBeforeLauncher == nil else { return }
        preferencesLevelBeforeLauncher = window.level
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow)) - 1)
    }

    private func restorePreferencesLevel() {
        guard let window = preferencesWindow(), let level = preferencesLevelBeforeLauncher else {
            preferencesLevelBeforeLauncher = nil
            return
        }
        preferencesLevelBeforeLauncher = nil
        window.level = level
    }

    func move(_ delta: Int) {
        if !clipboardViewerActive && query.isEmpty && (results.isEmpty || (delta < 0 && selection == 0)) {
            cycleHistory(delta)
            return
        }
        guard !results.isEmpty else { return }
        anchorHover()
        selection = min(max(0, selection + delta), results.count - 1)
    }

    func commit(flags: NSEvent.ModifierFlags) {
        guard results.indices.contains(selection) else { return }
        let action = modifierAction(flags)
        run(results[selection], forced: action)
    }

    func selectIndex(_ index: Int) {
        guard results.indices.contains(index) else { return }
        selection = index
    }

    /// Screen location of the pointer when the rows or the selection last
    /// changed without the mouse. A row that appears or scrolls under a still
    /// pointer gets `mouseEntered`; that must not steal the selection.
    private var hoverAnchor: NSPoint?
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }

    private func anchorHover() {
        hoverAnchor = pointerLocation()
    }

    /// Selects a row the pointer is over, but only after the pointer has moved
    /// since the last keyboard or result change.
    func hoverIndex(_ index: Int) {
        if let anchor = hoverAnchor, anchor == pointerLocation() { return }
        hoverAnchor = nil
        guard selection != index else { return }
        selectIndex(index)
    }

    func commitIndex(_ index: Int) {
        guard results.indices.contains(index) else { return }
        selection = index
        run(results[index], forced: "primary")
    }

    func handleResultClick(index: Int, clickCount: Int) {
        let viewer = isClipboardViewerVisible
        switch ClipboardPreview.resultClickIntent(clickCount: clickCount, clipboardViewer: viewer) {
        case .select:
            selectIndex(index)
        case .activate:
            commitIndex(index)
        }
    }

    func showActions() { universalActionsCoordinator.showActions() }

    /// Right-click commands for a result, the same list the action panel shows.
    func contextActions(for item: SearchResult) -> [LauncherAction] {
        universalActionsCoordinator.contextActions(for: item)
    }

    /// Runs one right-click command on the result at `index`.
    func performContext(_ action: LauncherAction, at index: Int) {
        universalActionsCoordinator.performContext(action, at: index)
    }

    func closeActions() { universalActionsCoordinator.closeActions() }

    func backActions() { universalActionsCoordinator.backActions() }

    func moveAction(_ delta: Int) { universalActionsCoordinator.moveAction(delta) }

    func commitAction(at index: Int? = nil) { universalActionsCoordinator.commitAction(at: index) }

    func perform(fileAction: FileActionID, on item: SearchResult) {
        universalActionsCoordinator.perform(fileAction: fileAction, on: item)
    }

    func openFile(_ path: String) {
        guard path.hasPrefix("/") else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
        hideLauncher(reactivate: false)
    }

    private func resignLauncherForDialog() {
        NSApp.activate(ignoringOtherApps: true)
        hideLauncher(reactivate: false)
    }

    func copySelected() {
        guard results.indices.contains(selection) else { return }
        let item = results[selection]
        if item.kind == "workflow", let text = workflowPresentation(item)?.copyText, !text.isEmpty {
            writeClipboard(text)
            return
        }
        if item.kind == "clipboard" {
            copyClipToPasteboard(item)
            return
        }
        if item.kind == "snippet" {
            writeClipboard(expandedSnippet(item).text)
            return
        }
        writeClipboard(item.kind == "url" ? item.payload : item.subtitle)
    }

    /// Copies the real clip (text, files, or image bytes) and dismisses the launcher.
    private func copyClipToPasteboard(_ item: SearchResult) {
        guard let clip = clips.first(where: { $0.id.uuidString == item.payload }) else { return }
        if clip.kind == "image" {
            guard let stored = clip.imageFile, !stored.isEmpty else { return }
            let path = SupportPaths.resolvedClipImagePath(stored, syncFolder: SupportPaths.configuredSyncFolder())
            let imageType = clip.imageType
            Task { @MainActor [weak self] in
                guard let data = await ClipboardImageStore.shared.read(at: path) else { return }
                ClipboardBoard.writeImage(data: data, type: imageType, to: NSPasteboard.general)
                self?.hideLauncher(reactivate: true)
            }
            return
        }
        ClipboardBoard.write(clip, to: NSPasteboard.general)
        hideLauncher(reactivate: true)
    }

    func largeTypeSelected() {
        guard results.indices.contains(selection) else { return }
        let item = results[selection]
        let clipboardText: String? = {
            guard item.kind == "clipboard", let clip = clips.first(where: { $0.id.uuidString == item.payload }) else { return nil }
            if clip.kind == "image" {
                return clip.ocrText.isEmpty ? clip.text : clip.ocrText
            }
            return clip.text
        }()
        if preferences.largeTypeAutoHide {
            hideLauncher(reactivate: false)
        }
        if let clipboardText {
            showLarge(clipboardText.isEmpty ? item.title : clipboardText)
            return
        }
        if item.kind == "workflow", let text = workflowPresentation(item)?.largeTypeText, !text.isEmpty {
            showLarge(text)
            return
        }
        showLarge(item.kind == "calculation" || item.kind == "copy" ? item.payload : item.title)
    }

    private func workflowPresentation(_ item: SearchResult) -> WorkflowItem? {
        guard let payload = WorkflowRunPayload.decode(item.payload), let stored = payload.item else { return nil }
        return stored.applying(modifiers: workflowCoordinator.modifiers)
    }

    func quickLookSelected() {
        guard preferences.quickLookEnabled, results.indices.contains(selection) else { return }
        let path = FileBufferRules.split(results[selection].payload).first ?? ""
        guard path.hasPrefix("/") else { return }
        if preferences.noPreviewPaths.contains(where: { !$0.isEmpty && path.hasPrefix($0) }) { return }
        let ext = (path as NSString).pathExtension.lowercased()
        if !ext.isEmpty, preferences.noPreviewTypes.contains(where: { $0.lowercased() == ext || $0.lowercased() == "public.\(ext)" }) { return }
        launcher?.showQuickLook(path: path)
    }

    func addBuffer() {
        guard results.indices.contains(selection) else { return }
        let before = fileBuffer.count
        universalActionsCoordinator.addBuffer(results[selection], enabled: preferences.fileBufferEnabled)
        if fileBuffer.count != before { launcher?.layout() }
    }

    func removeBufferedFile(id: String) {
        universalActionsCoordinator.removeBufferedFile(id: id)
        launcher?.layout()
    }

    func clearFileBuffer() {
        guard !fileBuffer.isEmpty else { return }
        universalActionsCoordinator.clearFileBuffer()
        launcher?.layout()
    }

    func pruneFileBuffer() {
        let before = fileBuffer.count
        universalActionsCoordinator.pruneFileBuffer(enabled: preferences.fileBufferEnabled, timeoutMinutes: preferences.fileBufferTimeoutMinutes)
        if before != fileBuffer.count { launcher?.layout() }
    }

    func completeSelected() {
        guard results.indices.contains(selection) else { return }
        let item = results[selection]
        if clipboardViewerActive && item.kind == "clipboard" { return }
        if item.kind == "complete" {
            fromHistory = true
            query = item.payload
        } else {
            fromHistory = true
            query = item.title
        }
    }

    func run(_ item: SearchResult, forced: String) {
        if item.kind != "complete", !item.skipsKnowledge,
           !(item.kind == "workflow" && WorkflowRunPayload.decode(item.payload)?.item?.skipsKnowledge == true) {
            remember(item)
        }
        if forced == "web" {
            openWeb(query.isEmpty ? item.title : query)
            hideLauncher(reactivate: false)
            return
        }
        if forced == "finder" {
            let text = query.isEmpty ? item.title : query
            hideLauncher(reactivate: false)
            searchFinder(text)
            return
        }
        if forced == "reveal" {
            reveal(item)
            hideLauncher(reactivate: false)
            return
        }
        if item.kind == "complete" {
            fromHistory = true
            query = item.payload
            return
        }
        record(category: item.category)
        switch item.kind {
        case "app":
            NSWorkspace.shared.open(URL(fileURLWithPath: item.payload))
            hideLauncher(reactivate: false)
        case "folder":
            query = item.payload.hasSuffix("/") ? item.payload : item.payload + "/"
            scheduleSearch()
        case "file":
            let paths = universalActionsCoordinator.bufferedFilePaths(fallback: item.payload)
            let policy = FileOpenPolicy(preferences: preferences)
            if policy.revealInsteadOfOpening {
                NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
            } else {
                for path in paths {
                    var isDirectory: ObjCBool = false
                    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                    let steps = policy.steps(
                        exists: exists,
                        isDirectory: isDirectory.boolValue,
                        isAppleScript: (path as NSString).pathExtension.lowercased() == "scpt",
                        resolvesElsewhere: resolved != path
                    )
                    for step in steps {
                        switch step {
                        case .reveal:
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                        case .runAppleScript:
                            UserScriptQueue.run { _ = Shell.run("/usr/bin/osascript", [path], timeout: 30) }
                        case .open:
                            NSWorkspace.shared.open(URL(fileURLWithPath: path))
                        case .touch:
                            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
                        case .touchResolvedTarget:
                            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: resolved)
                        }
                    }
                }
            }
            if preferences.fileClearBufferAfterAction {
                universalActionsCoordinator.clearFileBuffer()
            }
            hideLauncher(reactivate: false)
        case "url":
            if let url = URL(string: item.payload) {
                if preferences.bookmarkOpenMode == "source", item.id.hasPrefix("link:") {
                    openInSourceBrowser(url, linkID: item.id)
                } else {
                    NSWorkspace.shared.open(url)
                }
                noteURLHistory(item.payload)
            }
            hideLauncher(reactivate: false)
        case "settings":
            if let url = URL(string: item.payload) { NSWorkspace.shared.open(url) }
            hideLauncher(reactivate: false)
        case "place":
            hideLauncher(reactivate: false)
            openPlace(item.payload)
        case "snippets":
            clipboardViewerActive = false
            selectAllOnFocus = false
            query = preferences.snippetKeyword.trimmingCharacters(in: .whitespaces) + " "
            focusToken += 1
            scheduleSearch()
        case "clipclear":
            if let minutes = Int(item.payload) { clearClipboardHistory(lastMinutes: minutes) } else { clearClipboardHistory() }
            hideLauncher(reactivate: false)
        case "clipboard":
            if let clip = clips.first(where: { $0.id.uuidString == item.payload }) {
                pasteClipboardItem(clip)
            }
        case "calculation", "copy":
            pasteToPrevious(item.payload.isEmpty ? item.title : item.payload)
        case "snippet":
            pasteSnippetItem(item)
        case "spelling":
            let word = item.payload.isEmpty ? item.title : item.payload
            if preferences.dictionaryPasteOnAction {
                pasteToPrevious(word)
            } else {
                writeClipboard(word)
                hideLauncher(reactivate: false)
            }
        case "history":
            if let url = URL(string: item.payload) {
                NSWorkspace.shared.open(url)
                noteURLHistory(item.payload)
            }
            hideLauncher(reactivate: false)
        case "dictionary":
            let body = item.subtitle == "Open Dictionary" ? item.title : item.subtitle
            if let url = URL(string: "dict://\(item.payload.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.payload)") {
                NSWorkspace.shared.open(url)
            }
            hideLauncher(reactivate: false)
            if preferences.dictionaryPasteOnAction {
                pasteToPrevious(item.payload.isEmpty ? item.title : item.payload)
            } else {
                showLarge(body)
            }
        case "system":
            // Confirm while the launcher is still up, then hide it before the
            // command runs so it never sits frozen on screen.
            let effect = confirmedSystemEffect(item.payload)
            hideLauncher(reactivate: false)
            if let effect { performSystem(effect) }
        case "terminal":
            hideLauncher(reactivate: false)
            runInTerminal(item.payload)
        case "shell":
            let command = item.payload
            hideLauncher(reactivate: false)
            Task.detached {
                let output = Shell.run("/bin/zsh", ["-lc", command], timeout: 20)
                await MainActor.run {
                    self.debugLine = output.isEmpty ? "Shell finished" : String(output.prefix(500))
                    if !output.isEmpty { self.writeClipboard(output) }
                }
            }
        case "applescript":
            let source = item.payload
            hideLauncher(reactivate: false)
            Task.detached {
                let output = Shell.osascript(source, timeout: 20)
                await MainActor.run { self.debugLine = output.isEmpty ? "AppleScript finished" : String(output.prefix(500)) }
            }
        case "largetype":
            hideLauncher(reactivate: false)
            showLarge(item.payload)
        case "workflow":
            guard let payload = WorkflowRunPayload.decode(item.payload) else {
                debugLine = "The workflow result was malformed."
                return
            }
            runWorkflow(payload: payload, forced: forced)
        case "text":
            hideLauncher(reactivate: false)
            if !item.payload.isEmpty { showLarge(item.payload) }
        default:
            hideLauncher(reactivate: true)
        }
    }

    func record(category: String) {
        usage.append(UsageEvent(date: Date(), category: category))
        if usage.count > StateStore.usageLimit { usage.removeFirst(usage.count - StateStore.usageLimit) }
        scheduleSave()
    }

    func preferencesChanged(from old: Preferences) {
        scheduleSave()
        if old.hotkey != preferences.hotkey || old.clipboardEnabled != preferences.clipboardEnabled || old.clipboardHotkey != preferences.clipboardHotkey || old.selectionHotkey != preferences.selectionHotkey
            || old.doubleTapModifier != preferences.doubleTapModifier
            || old.doubleTapAction != preferences.doubleTapAction
            || old.doubleTapThreshold != preferences.doubleTapThreshold { applyHotkeys() }
        if old.launchAtLogin != preferences.launchAtLogin { applyLoginItem() }
        if old.snippetsEnabled != preferences.snippetsEnabled || old.snippetWordBased != preferences.snippetWordBased || old.snippetExpandPlaySound != preferences.snippetExpandPlaySound || old.snippetExpandRestoreClipboard != preferences.snippetExpandRestoreClipboard || old.snippetIgnoreApps != preferences.snippetIgnoreApps || old.snippetExpandImmediately != preferences.snippetExpandImmediately { applyExpander() }
        let appRootsChanged = old.scopePaths != preferences.scopePaths || old.includeSystemApps != preferences.includeSystemApps || old.includeUserApps != preferences.includeUserApps || old.includePreferencePanes != preferences.includePreferencePanes || old.scopeApplications != preferences.scopeApplications
        if appRootsChanged {
            reindex()
            IndexWatch.shared.restartApps(preferences)
        }
        if old.onePasswordEnabled != preferences.onePasswordEnabled && preferences.onePasswordEnabled { reloadOnePassword() }
        if !preferences.fileBufferEnabled { universalActionsCoordinator.clearFileBuffer() }
        if old.safariBookmarks != preferences.safariBookmarks
            || old.chromeBookmarks != preferences.chromeBookmarks
            || old.firefoxBookmarks != preferences.firefoxBookmarks
            || old.arcBookmarks != preferences.arcBookmarks
            || old.braveBookmarks != preferences.braveBookmarks
            || old.edgeBookmarks != preferences.edgeBookmarks
            || old.browserHistoryEnabled != preferences.browserHistoryEnabled {
            reloadLinks()
        }
        if old.autoUpdateCheck != preferences.autoUpdateCheck {
            retargetUpdateChannel()
        }
        if old.clipboardRetentionText != preferences.clipboardRetentionText {
            preferences.clipboardTextDays = Preferences.retentionDays(for: preferences.clipboardRetentionText)
        }
        if old.clipboardRetentionImages != preferences.clipboardRetentionImages {
            preferences.clipboardImageDays = Preferences.retentionDays(for: preferences.clipboardRetentionImages)
        }
        if old.clipboardRetentionFiles != preferences.clipboardRetentionFiles {
            preferences.clipboardFileDays = Preferences.retentionDays(for: preferences.clipboardRetentionFiles)
        }
        if old.syncFolder != preferences.syncFolder {
            SupportPaths.storeSyncFolder(preferences.syncFolder)
            migrateImportedWorkflows(preferences.syncFolder)
            unsavedSections = .all
        }
    }

    func workflowsChanged() {
        scheduleSave()
        applyHotkeys()
        if selectedWorkflow == nil { selectedWorkflow = workflows.first?.id }
    }

    func workflowEdited() {
        scheduleSave()
    }

    func openWorkflowConfig(showsWorkflow: Bool) {
        guard let id = editingWorkflowID ?? selectedWorkflow,
              let workflow = workflows.first(where: { $0.id == id }) else { return }
        workflowConfigSnapshot = workflow
        workflowConfigShowsWorkflow = showsWorkflow
        workflowConfigEditsMetadata = false
        workflowConfigPresented = true
    }

    func openWorkflowMetadata() {
        guard let id = editingWorkflowID ?? selectedWorkflow,
              let workflow = workflows.first(where: { $0.id == id }) else { return }
        workflowConfigSnapshot = workflow
        workflowConfigShowsWorkflow = true
        workflowConfigEditsMetadata = true
        workflowConfigPresented = true
    }

    func cancelWorkflowConfig() {
        if let snapshot = workflowConfigSnapshot,
           let index = workflows.firstIndex(where: { $0.id == snapshot.id }) {
            workflows[index] = snapshot
        }
        workflowConfigSnapshot = nil
        workflowConfigEditsMetadata = false
        workflowConfigPresented = false
        applyHotkeys()
    }

    func saveWorkflowConfig() {
        if let snapshot = workflowConfigSnapshot {
            workflowCoordinator.noteGraphUndo(previousObjects: snapshot.objects, previousConnections: snapshot.connections, actionName: "Edit Configuration")
        }
        workflowConfigSnapshot = nil
        workflowEdited()
        workflowConfigPresented = false
        applyHotkeys()
    }

    func dismissWorkflowConfig() {
        workflowConfigSnapshot = nil
        workflowConfigEditsMetadata = false
        workflowConfigPresented = false
    }

    func togglePaletteSection(_ title: String) {
        if workflowPaletteExpanded.contains(title) {
            workflowPaletteExpanded.remove(title)
        } else {
            workflowPaletteExpanded.insert(title)
        }
    }

    private func openInSourceBrowser(_ url: URL, linkID: String) {
        let bundle = linkID.lowercased().contains("chrome") ? "com.google.Chrome" : "com.apple.Safari"
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            NSWorkspace.shared.open(url)
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration)
    }

    private func noteURLHistory(_ url: String) {
        preferences.urlHistory.removeAll { $0 == url }
        preferences.urlHistory.insert(url, at: 0)
        if preferences.urlHistory.count > 100 { preferences.urlHistory.removeLast(preferences.urlHistory.count - 100) }
        scheduleSave()
    }

    func snippetsChanged() {
        scheduleSave()
        applyExpander()
    }

    private func publishResults(_ rows: [SearchResult]) {
        let queryChanged = searchCoordinator.renderedQuery != query
        searchCoordinator.renderedQuery = query
        anchorHover()
        results = rows
        if queryChanged || !rows.indices.contains(selection) {
            selection = 0
        }
        // Draw icons off the main thread: the visible rows first, then the
        // rest of the list so scrolling finds them ready.
        func icons(_ rows: ArraySlice<SearchResult>) -> [IconCache.Request] {
            rows.flatMap { [$0.icon, $0.badge] }.compactMap(IconCache.Request.init(icon:))
        }
        IconCache.shared.prefetchResults(
            visible: icons(rows.prefix(LauncherMetrics.visibleRows)),
            rest: icons(rows.dropFirst(LauncherMetrics.visibleRows))
        )
        launcher?.layout()
    }

    func reindex() {
        let prefs = preferences
        Task.detached {
            let apps = AppIndexer.applications(preferences: prefs)
            await MainActor.run {
                self.apps = apps
                IconCache.shared.prefetch(apps.map { IconCache.Request(path: $0.path, style: .file) }, priority: .low)
                self.warmSearchIndex()
            }
        }
    }

    func reloadLinks() {
        let prefs = preferences
        lastHistoryReload = Date()
        Task.detached {
            let links = BookmarkIndex.load(preferences: prefs)
            let history = BrowserDataIndex.history(preferences: prefs)
            await MainActor.run {
                self.links = links
                self.browserHistory = history
                self.warmSearchIndex()
            }
        }
    }

    private func reloadBrowserHistoryIfNeeded() {
        guard preferences.browserHistoryEnabled else { return }
        let now = Date()
        if let last = lastHistoryReload, now.timeIntervalSince(last) < 90 { return }
        lastHistoryReload = now
        let prefs = preferences
        Task.detached(priority: .utility) {
            let history = BrowserDataIndex.history(preferences: prefs)
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.browserHistory != history {
                    self.browserHistory = history
                    self.warmSearchIndex()
                }
            }
        }
    }

    func reloadOnePassword() {
        Task.detached {
            let items = OnePassword.items()
            await MainActor.run {
                self.opItems = items
                self.warmSearchIndex()
            }
        }
    }

    /// Builds match keys for changed records off the main thread, so the first
    /// keystroke after apps or bookmarks reload does not pay for them.
    private func warmSearchIndex() {
        let context = makeSearchContext(files: [], definition: nil, spellSuggestions: [])
        let evaluator = searchCoordinator.evaluator
        Task {
            _ = await evaluator.evaluate(query: "", context: context)
        }
    }

    func clearAppCache() {
        apps = []
        reindex()
        debugLine = "Application cache cleared"
    }

    func rebuildMetadata() {
        Task.detached {
            _ = Shell.run("/usr/bin/mdimport", ["/Applications"], timeout: 20)
            _ = Shell.run("/usr/bin/mdimport", [NSHomeDirectory()], timeout: 30)
        }
        debugLine = "Asked Spotlight to reindex Applications and Home"
    }

    func clearKnowledge() {
        knowledge = [:]
        selections = [:]
        queryWeights = [:]
        searchCoordinator.clearKnowledgeStore()
        scheduleSave()
    }

    func clearClipboard() {
        clips = []
        scheduleSave()
    }

    func requestPermissions() {
        _ = Accessibility.prompt()
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealSupportFolder() {
        let url = supportDirectory()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func chooseSupportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            applyChosenSupportFolder(url.path)
        }
    }

    /// Stores the support folder and passes the preferences from before the
    /// assignment, so a real `syncFolder` change runs migration immediately.
    func applyChosenSupportFolder(_ path: String) {
        let previous = preferences
        preferences.syncFolder = path
        preferencesChanged(from: previous)
    }

    func addScopeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Add"
        if panel.runModal() == .OK, let url = panel.url {
            preferences.scopePaths.append(url.path)
        }
    }

    func showPreferences() {
        if launcherVisible {
            hideLauncher(reactivate: false)
        }
        NSApp.setActivationPolicy(.regular)
        if let window = preferencesWindow() {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            // The policy change and activation can race when the app was idle;
            // re-assert once the window is on screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.preferencesWindow()?.makeKeyAndOrderFront(nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.preferencesWindow()?.makeKeyAndOrderFront(nil)
            }
            return
        }
        AppRuntime.openPreferences?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.preferencesWindow()?.makeKeyAndOrderFront(nil)
        }
    }

    func notePreferencesWindow(_ window: NSWindow) {
        window.identifier = NSUserInterfaceItemIdentifier("preferences")
        NSApp.setActivationPolicy(.regular)
        if !AppRuntime.launchedAsLoginItem {
            activatePreferencesWindow(window)
        }
        guard observedPreferencesWindow !== window else { return }
        if let preferencesCloseObserver {
            NotificationCenter.default.removeObserver(preferencesCloseObserver)
        }
        observedPreferencesWindow = window
        preferencesCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] note in
            let closing = note.object as? NSWindow
            MainActor.assumeIsolated {
                DispatchQueue.main.async { self?.syncActivationPolicy(ignoring: closing) }
            }
        }
    }

    private func activatePreferencesWindow(_ window: NSWindow) {
        for delay in [0.05, 0.3, 0.8, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak window] in
                guard let window, window.isVisible, !NSApp.isActive else { return }
                NSApp.setActivationPolicy(.regular)
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private weak var observedPreferencesWindow: NSWindow?
    private var preferencesCloseObserver: NSObjectProtocol?

    func preferencesWindow() -> NSWindow? {
        guard let app = NSApp else { return nil }
        return app.windows.first { window in
            guard window.isVisible, !window.isKind(of: NSPanel.self) else { return false }
            return window.identifier?.rawValue == "preferences" || window.title.contains("Preferences")
        }
    }

    private func syncActivationPolicy(ignoring closed: NSWindow? = nil) {
        let showDock = NSApp.windows.contains { window in
            guard window !== closed, window.isVisible, !window.isKind(of: NSPanel.self) else { return false }
            return window.identifier?.rawValue == "preferences" || window.title.contains("Preferences")
        }
        let policy: NSApplication.ActivationPolicy = showDock ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // Changing policy drops Carbon hot keys registered on the old target.
        applyHotkeys(force: true)
    }

    private var leavingDock = false

    /// Leave the Dock without exiting. The launcher hotkey keeps working.
    func leaveDock() {
        guard !leavingDock else { return }
        leavingDock = true
        for window in NSApp.windows where !(window is NSPanel) && (window.identifier?.rawValue == "preferences" || window.title.contains("Preferences")) {
            window.close()
        }
        NSApp.setActivationPolicy(.accessory)
        applyHotkeys(force: true)
        // Changing the activation policy can drop Carbon hot keys while the
        // policy transition is still in flight; register again once it settles.
        DispatchQueue.main.async { [weak self] in
            self?.applyHotkeys(force: true)
        }
        leavingDock = false
    }

    func quit() {
        prepareForTermination()
        AppRuntime.explicitQuit = true
        NSApp.terminate(nil)
    }

    /// Write what would otherwise be lost when the process exits: the
    /// debounced save and, when enabled, the cleared clipboard history. Runs
    /// for Quit Jfred and again from `applicationWillTerminate`, which also
    /// covers log out, restart and shut down.
    func prepareForTermination() {
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        if preferences.clipboardClearOnQuit, !clips.isEmpty {
            clips = []
        }
        saveWork?.cancel()
        saveWork = nil
        save()
        // Wait for the background write, including one already in progress.
        stateWriter.flush()
    }

    func checkForUpdates(userInitiated: Bool) {
        if updatePhase == .downloading || updatePhase == .installing { return }
        if !userInitiated, updatePhase != .idle { return }
        updateGeneration += 1
        let generation = updateGeneration
        setUpdatePhase(.checking)
        Task { @MainActor in
            await self.runUpdateCheck(generation: generation)
        }
    }

    func installAvailableUpdate() {
        guard let release = pendingUpdate else { return }
        switch updatePhase {
        case .available, .failed:
            break
        default:
            return
        }
        setUpdatePhase(.downloading)
        Task { @MainActor in
            await self.runInstall(release)
        }
    }

    private func runUpdateCheck(generation: Int) async {
        do {
            let fetched = try await AppUpdater.fetchReleaseFeed(
                version: AppRelease.version,
                channel: UpdateChannel(preference: preferences.autoUpdateCheck)
            )
            guard generation == updateGeneration else { return }
            updateCatalogSource = fetched.source
            let catalog = try AppUpdateFeed.parse(fetched.data, architecture: AppUpdateFeed.currentArchitecture)
            updateCatalog = catalog
            updateCatalogReady = true
            apply(AppUpdateFeed.offer(
                in: catalog,
                channel: UpdateChannel(preference: preferences.autoUpdateCheck),
                current: AppRelease.version
            ))
        } catch {
            guard generation == updateGeneration else { return }
            let detail = UpdateInstallError.checkText(error)
            UpdateLog.append("check failed: \(detail)")
            setUpdatePhase(.failed(detail))
        }
    }

    private func runInstall(_ release: UpdateRelease) async {
        UpdateLog.append("install \(release.version)")
        do {
            let dmg = try await AppUpdater.download(
                release.asset,
                version: release.version,
                architecture: AppUpdateFeed.currentArchitecture
            )
            do {
                guard updatePhase == .downloading else {
                    try? FileManager.default.removeItem(at: dmg.deletingLastPathComponent())
                    return
                }
                setUpdatePhase(.installing)
                let bundle = try UpdateInstaller.runningBundle()
                try await Task.detached {
                    try UpdateInstaller.apply(dmg: dmg, release: release, bundle: bundle)
                }.value
                quit()
            } catch {
                try? FileManager.default.removeItem(at: dmg.deletingLastPathComponent())
                throw error
            }
        } catch {
            UpdateLog.append("install failed")
            setUpdatePhase(.failed(UpdateInstallError.text(error)))
        }
    }

    private func retargetUpdateChannel() {
        guard updateCatalogReady else { return }
        switch updatePhase {
        case .downloading, .installing, .checking:
            return
        default:
            break
        }
        if UpdateChannel(preference: preferences.autoUpdateCheck) == .prereleases, updateCatalogSource == .manifest {
            checkForUpdates(userInitiated: true)
            return
        }
        apply(AppUpdateFeed.offer(
            in: updateCatalog,
            channel: UpdateChannel(preference: preferences.autoUpdateCheck),
            current: AppRelease.version
        ))
    }

    private func apply(_ offer: UpdateOffer) {
        switch offer {
        case .upToDate(_, let notes):
            pendingUpdate = nil
            updateNotes = notes
            setUpdatePhase(.current)
        case .available(let release):
            pendingUpdate = release
            updateNotes = release.notes
            setUpdatePhase(.available)
        case .unavailable(let message):
            pendingUpdate = nil
            updateNotes = message
            setUpdatePhase(.current)
        }
    }

    private func setUpdatePhase(_ phase: UpdatePhase) {
        updatePhase = phase
        rebuildStatusMenu()
    }

    private func modifierAction(_ flags: NSEvent.ModifierFlags) -> String {
        if flags.contains(.command) { return preferences.modifierCommand }
        if flags.contains(.option) { return preferences.modifierOption }
        if flags.contains(.control) { return preferences.modifierControl }
        if flags.contains(.shift) { return "shift" }
        return "primary"
    }

    private func remember(_ item: SearchResult) {
        if clipboardViewerActive || item.kind == "clipboard" { return }
        suppressLocalDirty = true
        let persisted = searchCoordinator.recordCommit(item, query: query, latch: preferences.topResultLatching)
        suppressLocalDirty = false
        if !persisted {
            unsavedLocalKnowledge = true
            unsavedLocalSelections = true
        }
        if preferences.storeTypedQuery && !query.trimmingCharacters(in: .whitespaces).isEmpty {
            suppressMainDirty = true
            preferences.recentQueries.removeAll { $0 == query }
            preferences.recentQueries.insert(query, at: 0)
            if preferences.recentQueries.count > 20 { preferences.recentQueries.removeLast(preferences.recentQueries.count - 20) }
            preferences.lastQueryDate = Date()
            suppressMainDirty = false
            let queriesPersisted = LocalStorePool.shared.store(at: localDirectory())?.saveRecentQueries(preferences.recentQueries, lastQueryDate: preferences.lastQueryDate) ?? false
            if !queriesPersisted {
                unsavedSections.insert(.main)
            }
        }
        if !persisted || !unsavedSections.isEmpty {
            scheduleSave()
        }
    }

    private func cycleHistory(_ delta: Int) {
        let items = preferences.recentQueries
        guard !items.isEmpty else { return }
        let next = (historyCursor ?? -1) + (delta < 0 ? 1 : -1)
        let index = min(max(0, next), items.count - 1)
        historyCursor = index
        fromHistory = true
        query = items[index]
    }

    func workflowDirectory(_ workflow: Workflow) -> URL? {
        if let rootPath = workflow.rootPath {
            let url = URL(fileURLWithPath: rootPath, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
                return url
            }
            if let relocated = JfredStore.relocatedRootPath(rootPath) {
                return URL(fileURLWithPath: relocated, isDirectory: true)
            }
            return nil
        }
        guard let bundle = workflow.builtin else { return nil }
        let entries = (try? FileManager.default.contentsOfDirectory(at: JfredStore.importedWorkflowsURL(), includingPropertiesForKeys: nil)) ?? []
        return entries.first { entry in
            guard let data = try? Data(contentsOf: entry.appendingPathComponent("info.plist")),
                  let propertyList = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let info = propertyList as? [String: Any] else { return false }
            return info["bundleid"] as? String == bundle
        }
    }

    func importWorkflow(at url: URL) {
        section = .workflows
        showPreferences()
        switch JfredStore.importWorkflow(at: url) {
        case .failure(let error):
            let message = "Could not import \(url.lastPathComponent). \(error.errorDescription)"
            workflowImportStatus = message
            importNote = message
            presentWorkflowImportAlert(title: "Workflow import failed", message: message)
        case .success(let imported):
            JfredStore.syncWorkflows(self, JfredStore.workflows(), force: true)
            if let match = workflows.first(where: { $0.builtin == imported.bundleID || $0.bundleID == imported.bundleID || $0.rootPath == imported.destination.path }) {
                selectedWorkflow = match.id
            }
            let message = "Imported \(imported.name) from \(url.lastPathComponent)."
            workflowImportStatus = message
            importNote = message
        }
    }

    func revealImportedWorkflowsFolder() {
        let url = JfredStore.importedWorkflowsURL()
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func presentWorkflowImportAlert(title: String, message: String) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        if let window = preferencesWindow() {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func reloadWorkflowsFromAlfred() {
        JfredStore.syncWorkflows(self, JfredStore.reloadWorkflows(), force: true)
        let message = "Reloaded \(workflows.filter { $0.builtin != nil }.count) workflows."
        importNote = message
        workflowImportStatus = message
    }

    func importAlfredLibrary() {
        let syncFolder = preferences.syncFolder
        section = .workflows
        showPreferences()
        Task.detached(priority: .userInitiated) {
            let count = JfredStore.copyEnabledWorkflowsFromAlfred(syncFolder: syncFolder)
            let loaded = JfredStore.workflows(syncFolder: syncFolder)
            await MainActor.run { [weak self] in
                guard let self else { return }
                JfredStore.syncWorkflows(self, loaded, force: true)
                self.importNote = "Imported \(count) workflows from Alfred."
                self.workflowImportStatus = self.importNote
            }
        }
    }

    func removeWorkflow(_ id: UUID) {
        guard let workflow = workflows.first(where: { $0.id == id }) else { return }
        JfredStore.deleteImportedCopy(workflow)
        workflows.removeAll { $0.id == id }
        if selectedWorkflow == id {
            selectedWorkflow = workflows.first?.id
            selectedWorkflowObject = nil
        }
        if editingWorkflowID == id {
            editingWorkflowID = nil
            workflowConfigPresented = false
            workflowConfigSnapshot = nil
        }
        workflowsChanged()
    }

    func duplicateWorkflow(_ id: UUID) {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        let copy = WorkflowCoordinator.duplicate(workflows[index])
        workflows.insert(copy, at: index + 1)
        selectedWorkflow = copy.id
        selectedWorkflowObject = nil
    }

    func addWorkflowObject(_ kind: WorkflowObjectKind) {
        workflowCoordinator.addWorkflowObject(kind)
    }

    func removeWorkflowObject(_ id: UUID) {
        workflowCoordinator.deleteWorkflowObjects([id])
    }

    func duplicateWorkflowObject(_ id: UUID) {
        workflowCoordinator.duplicateWorkflowObjects(selectedWorkflowObjectIDs.contains(id) ? selectedWorkflowObjectIDs : [id])
    }

    func moveWorkflowObject(_ id: UUID, to position: WorkflowPoint) {
        workflowCoordinator.moveWorkflowObject(id, to: position)
    }

    @discardableResult
    func connectWorkflowObject(_ source: UUID, to destination: UUID, modifiers: Int = 0, sourceOutputUID: String? = nil) -> Bool {
        workflowCoordinator.connectWorkflowObject(source, to: destination, modifiers: modifiers, sourceOutputUID: sourceOutputUID)
    }

    func disconnectWorkflowObject(_ source: UUID, destination: UUID) {
        workflowCoordinator.disconnectWorkflowObject(source, destination: destination)
    }

    func undoWorkflowGraph() { workflowCoordinator.undoWorkflowGraph() }
    func redoWorkflowGraph() { workflowCoordinator.redoWorkflowGraph() }
    func deleteWorkflowObjects(_ ids: Set<UUID>) { workflowCoordinator.deleteWorkflowObjects(ids) }
    func copySelectedWorkflowObjects() { workflowCoordinator.copySelectedWorkflowObjects() }
    func pasteWorkflowObjects() { workflowCoordinator.pasteWorkflowObjects() }
    func duplicateSelectedWorkflowObjects() { workflowCoordinator.duplicateSelectedWorkflowObjects() }
    func applyWorkflowGraph(objects: [WorkflowObject], connections: [WorkflowConnection]) {
        workflowCoordinator.applyWorkflowGraph(objects: objects, connections: connections)
    }
    func noteGraphUndo(previousObjects: [WorkflowObject], previousConnections: [WorkflowConnection], actionName: String) {
        workflowCoordinator.noteGraphUndo(previousObjects: previousObjects, previousConnections: previousConnections, actionName: actionName)
    }
    func updateWorkflowConnection(_ id: UUID, modifiers: Int, subtext: String) {
        workflowCoordinator.updateWorkflowConnection(id, modifiers: modifiers, subtext: subtext)
    }
    func deleteWorkflowConnection(_ id: UUID) { workflowCoordinator.deleteWorkflowConnection(id) }
    func setWorkflowUserConfigurationOverrides(_ workflowID: UUID, values: [String: String]) {
        workflowCoordinator.setWorkflowUserConfigurationOverrides(workflowID, values: values)
    }
    func resetWorkflowUserConfiguration(_ workflowID: UUID) {
        workflowCoordinator.resetWorkflowUserConfiguration(workflowID)
    }
    func clearWorkflowDebugger() { workflowCoordinator.clearWorkflowDebugger() }
    func presentWorkflowView(_ presentation: WorkflowViewPresentation) { workflowCoordinator.presentWorkflowView(presentation) }
    func dismissWorkflowView() { workflowCoordinator.dismissWorkflowView() }
    func triggerWorkflowViewRefresh() { workflowCoordinator.triggerWorkflowViewRefresh() }
    func commitActiveWorkflowView(modifier: WorkflowModifier = WorkflowModifier()) {
        workflowCoordinator.commitActiveWorkflowView(modifier: modifier)
    }
    func commitWorkflowViewSelection(arg: String, variables: [String: String], modifier: WorkflowModifier = WorkflowModifier()) {
        workflowCoordinator.commitWorkflowViewSelection(arg: arg, variables: variables, modifier: modifier)
    }
    func noteWorkflowGridWidth(_ width: CGFloat) {
        workflowCoordinator.workflowGridWidth = width
    }
    func filteredGridItems(_ state: WorkflowGridViewState) -> [WorkflowGridViewItem] {
        workflowCoordinator.filteredGridItems(state)
    }
    func nudgeWorkflowView(dx: Int, dy: Int) { workflowCoordinator.nudgeWorkflowView(dx: dx, dy: dy) }
    func stepWorkflowPDF(by delta: Int) { workflowCoordinator.stepWorkflowPDF(by: delta) }
    func zoomWorkflowView(by delta: Double) { workflowCoordinator.zoomWorkflowView(by: delta) }
    func fitWorkflowView() { workflowCoordinator.fitWorkflowView() }
    func actualSizeWorkflowView() { workflowCoordinator.actualSizeWorkflowView() }
    func performScriptSearch(query: String, show: Bool) -> String? {
        workflowCoordinator.performScriptSearch(query: query, show: show)
    }
    func performScriptRunTrigger(name: String, workflow: String, argument: String) -> String? {
        workflowCoordinator.performScriptRunTrigger(name: name, workflow: workflow, argument: argument)
    }
    func showSnippetBrowser() {
        let keyword = preferences.snippetKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (keyword.isEmpty ? "snip" : keyword) + " "
        showLauncher()
        fromHistory = false
        selectAllOnFocus = false
        query = text
        focusToken += 1
        scheduleSearch()
    }

    func runWorkflowDebug(_ id: UUID) {
        guard let workflow = workflows.first(where: { $0.id == id }),
              let input = workflow.searchInputs.first ?? workflow.objects.first else { return }
        let invocation = WorkflowInvocation(
            workflowID: workflow.id,
            inputID: input.id,
            keyword: input.keyword,
            argument: debugQuery,
            variables: workflow.resolvedVariables
        )
        let resuming = debugPaused && debugWorkflowID == id && workflowDebugState != nil
        if !resuming {
            debuggerVisible = true
            workflowCoordinator.beginDebuggerSession(message: "Running \(workflow.name) with query ‘\(debugQuery)’", workflowID: id)
            debugCursor = 0
            debugWorkflowID = id
            debugPaused = false
            debugLoggedCount = 0
            debugAppliedEffects = 0
            workflowDebugState = WorkflowRuntime.engine(for: workflow).initialState(invocation: invocation)
        }
        guard var state = workflowDebugState else { return }
        debugPaused = false
        let engine = WorkflowRuntime.engine(for: workflow)
        var skipBreakpoint = resuming
        Task {
            while !state.finished {
                if !skipBreakpoint, let next = state.pending.first,
                   let objectIndex = workflow.objects.firstIndex(where: { $0.id == next.objectID }),
                   self.debugBreakpoints.contains(objectIndex) {
                    await MainActor.run {
                        self.debugCursor = state.processed
                        self.debugPaused = true
                        self.workflowDebugState = state
                        self.workflowCoordinator.appendDebuggerNote("Paused before \(workflow.objects[objectIndex].title).", workflowID: id)
                    }
                    return
                }
                skipBreakpoint = false
                await engine.step(&state)
                await MainActor.run {
                    self.appendWorkflowDebugLogs(state, workflow: workflow)
                    self.debugCursor = state.processed
                }
            }
            await MainActor.run {
                self.appendWorkflowDebugLogs(state, workflow: workflow)
                self.workflowDebugState = state
                self.debugPaused = false
                self.debugCursor = state.processed
                self.workflowCoordinator.appendDebuggerNote("Finished.", workflowID: id)
            }
        }
    }

    func stepWorkflowDebug(_ id: UUID) {
        guard let workflow = workflows.first(where: { $0.id == id }),
              let input = workflow.searchInputs.first ?? workflow.objects.first else { return }
        if debugWorkflowID != id || workflowDebugState == nil {
            debugWorkflowID = id
            debugCursor = 0
            debugLoggedCount = 0
            debugAppliedEffects = 0
            workflowCoordinator.beginDebuggerSession(message: "Stepping \(workflow.name) with query ‘\(debugQuery)’", workflowID: id)
            let invocation = WorkflowInvocation(
                workflowID: workflow.id,
                inputID: input.id,
                keyword: input.keyword,
                argument: debugQuery,
                variables: workflow.resolvedVariables
            )
            workflowDebugState = WorkflowRuntime.engine(for: workflow).initialState(invocation: invocation)
        }
        debuggerVisible = true
        guard var state = workflowDebugState, !state.finished else {
            workflowCoordinator.appendDebuggerNote("Finished.", workflowID: id)
            return
        }
        let engine = WorkflowRuntime.engine(for: workflow)
        Task {
            await engine.step(&state)
            await MainActor.run {
                self.appendWorkflowDebugLogs(state, workflow: workflow)
                self.workflowDebugState = state
                self.debugCursor = state.processed
                if state.finished { self.workflowCoordinator.appendDebuggerNote("Finished.", workflowID: id) }
            }
        }
    }

    private func appendWorkflowDebugLogs(_ state: WorkflowRunState, workflow: Workflow) {
        let newLogs = state.logs.count > debugLoggedCount ? Array(state.logs[debugLoggedCount...]) : []
        let newEffects = state.effects.count > debugAppliedEffects ? Array(state.effects[debugAppliedEffects...]) : []
        if !newEffects.isEmpty {
            applyWorkflowEffects(newEffects)
        }
        workflowCoordinator.recordWorkflowDebugLogs(newLogs, workflowID: workflow.id, query: debugQuery)
        debugLoggedCount = state.logs.count
        debugAppliedEffects = state.effects.count
        if let last = state.logs.last {
            debugLine = "\(last.title): \(last.detail)"
        }
    }

    private func applyWorkflowEffects(_ effects: [WorkflowEffect]) {
        for effect in effects {
            switch effect {
            case .openURL(let value):
                if let url = URL(string: value) {
                    NSWorkspace.shared.open(url)
                    noteURLHistory(value)
                }
            case .openFile(let value):
                let expanded = (value as NSString).expandingTildeInPath
                if FileManager.default.fileExists(atPath: expanded) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: expanded))
                } else if !expanded.hasPrefix("/") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications/\(expanded).app"))
                }
            case .revealFile(let value):
                let expanded = (value as NSString).expandingTildeInPath
                if FileManager.default.fileExists(atPath: expanded) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: expanded)])
                }
            case .copy(let value):
                writeClipboard(value)
            case .largeType(let value):
                showLarge(value)
            case .notification(let title, let text):
                let script = "display notification \"\(appleScriptEscape(text))\" with title \"\(appleScriptEscape(title))\""
                Task.detached { _ = Shell.osascript(script) }
            case .playSound(let path):
                let expanded = (path as NSString).expandingTildeInPath
                if let sound = NSSound(contentsOfFile: expanded, byReference: true) { sound.play() } else { NSSound.beep() }
            case .speak(let text):
                Task.detached { _ = Shell.run("/usr/bin/say", [text]) }
            case .writeFile(let path, let text):
                let expanded = (path as NSString).expandingTildeInPath
                try? FileManager.default.createDirectory(at: URL(fileURLWithPath: expanded).deletingLastPathComponent(), withIntermediateDirectories: true)
                try? text.write(toFile: expanded, atomically: true, encoding: .utf8)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: expanded)
            case .terminal(let command):
                runInTerminal(command)
            case .unsupported(let detail):
                debugLine = detail
            case .presentView, .debugLog, .dispatchKeyCombo, .runExternalTrigger:
                workflowCoordinator.handleWorkflowEffect(effect)
            }
        }
    }

    private func appleScriptEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    func makeSearchContext(files: [FileHit], definition: String?, spellSuggestions: [String], forced: [SearchResult]? = nil) -> SearchContext {
        SearchContext(
            preferences: preferences,
            workflows: workflows,
            snippets: snippets,
            apps: apps,
            places: places(),
            settings: SettingsCatalog.all,
            links: links,
            clips: clips,
            files: files,
            definition: definition,
            opItems: opItems,
            knowledge: knowledge,
            selections: selections,
            queryWeights: queryWeights,
            spellSuggestions: spellSuggestions,
            browserHistory: browserHistory,
            now: Date(),
            forcedResults: forced
        )
    }

    private func places() -> [AppRecord] {
        let home = NSHomeDirectory()
        return [
            AppRecord(id: "computer", name: "Computer", path: ""),
            AppRecord(id: "home", name: "Home", path: home),
            AppRecord(id: "desktop", name: "Desktop", path: (home as NSString).appendingPathComponent("Desktop")),
            AppRecord(id: "documents", name: "Documents", path: (home as NSString).appendingPathComponent("Documents")),
            AppRecord(id: "downloads", name: "Downloads", path: (home as NSString).appendingPathComponent("Downloads")),
            AppRecord(id: "applications", name: "Applications", path: "/Applications"),
            AppRecord(id: "trash", name: "Trash", path: (home as NSString).appendingPathComponent(".Trash")),
        ]
    }

    private func openPlace(_ id: String) {
        switch id {
        case "computer":
            CommandQueue.run {
                _ = Shell.osascript("""
                tell application "Finder"
                  activate
                  if (count of Finder windows) is 0 then make new Finder window
                  set target of front Finder window to computer container
                end tell
                """)
            }
        case "trash":
            CommandQueue.run { _ = Shell.osascript("tell application \"Finder\" to open trash") }
        default:
            if let place = places().first(where: { $0.id == id }) {
                NSWorkspace.shared.open(URL(fileURLWithPath: place.path))
            }
        }
    }

    private func openWeb(_ text: String) {
        let search = preferences.webSearches.first { $0.enabled && $0.fallback } ?? preferences.webSearches[0]
        if let url = URL(string: preferences.resolvedURL(for: search, query: text)) {
            NSWorkspace.shared.open(url)
        }
    }

    private func searchFinder(_ text: String) {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Finder" to activate
        delay 0.15
        tell application "System Events" to tell process "Finder"
          keystroke "f" using command down
          delay 0.15
          keystroke "\(escaped)"
        end tell
        """
        CommandQueue.run { _ = Shell.osascript(script) }
    }

    private func reveal(_ item: SearchResult) {
        let paths = FileBufferRules.split(item.payload)
        guard !paths.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }

    private func pasteClipboardItem(_ clip: ClipItem) {
        if preferences.clipboardMoveToTopOnUse {
            _ = clipboardCoordinator.moveToTop(clip)
        }
        if clip.kind == "image", let stored = clip.imageFile, !stored.isEmpty {
            let path = SupportPaths.resolvedClipImagePath(stored, syncFolder: SupportPaths.configuredSyncFolder())
            let imageType = clip.imageType
            let autoPaste = preferences.clipboardAutoPaste
            Task { @MainActor [weak self] in
                guard let data = await ClipboardImageStore.shared.read(at: path) else { return }
                ClipboardBoard.writeImage(data: data, type: imageType, to: NSPasteboard.general)
                guard let self else { return }
                self.hideLauncher(reactivate: true)
                if autoPaste { self.pasteIntoPreviousApp() }
            }
            return
        }
        ClipboardBoard.write(clip, to: NSPasteboard.general)
        hideLauncher(reactivate: true)
        guard preferences.clipboardAutoPaste else { return }
        pasteIntoPreviousApp()
    }

    /// A snippet result's text with its placeholders filled in. The result's
    /// payload is the snippet id; `{clipboard}` reads the clipboard as it is now,
    /// before `pasteToPrevious` replaces it. `{clipboard:N}` reads history.
    private func expandedSnippet(_ item: SearchResult) -> SnippetExpansion {
        let snippet = snippets.first { $0.id.uuidString == item.payload }
        let template = snippet?.text ?? item.title
        return expandSnippet(template, clipboard: TemporaryClipboard.userText(), clipboardHistory: clipboardCoordinator.recentTextHistory())
    }

    /// Paste a snippet, keeping `snippet.rtf` when the snippet has one.
    private func pasteSnippetItem(_ item: SearchResult) {
        let snippet = snippets.first { $0.id.uuidString == item.payload }
        let template = snippet?.text ?? item.title
        switch clipboardCoordinator.pastePlan(template: template, rtf: snippet?.rtf, clipboard: TemporaryClipboard.userText()) {
        case .plain(let text, let cursorOffset):
            pasteToPrevious(text, cursorOffset: cursorOffset)
        case .rich(let plain, let rtf, let cursorOffset):
            let pending = TemporaryClipboard.writeRich(rtf: rtf, plainText: plain, restoring: preferences.selectionHotkeyMode == "restore")
            let restoreDelay = clipboardRestoreDelay()
            hideLauncher(reactivate: true)
            pasteIntoPreviousApp {
                Self.scheduleCursorOffset(cursorOffset)
                if let pending {
                    DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                        TemporaryClipboard.restore(pending)
                    }
                }
            }
        }
    }

    /// Paste `text` into the previous app. `cursorOffset` Left Arrows follow the
    /// paste to place a snippet's `{cursor}`.
    private func pasteToPrevious(_ text: String, cursorOffset: Int = 0) {
        let pending = TemporaryClipboard.write(text, restoring: preferences.selectionHotkeyMode == "restore")
        let restoreDelay = clipboardRestoreDelay()
        hideLauncher(reactivate: true)
        pasteIntoPreviousApp {
            Self.scheduleCursorOffset(cursorOffset)
            if let pending {
                DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                    TemporaryClipboard.restore(pending)
                }
            }
        }
    }

    private func clipboardRestoreDelay() -> TimeInterval {
        max(0.35, Double(max(0, preferences.pasteDelayMs)) / 1000.0 + 0.25)
    }

    private static func scheduleCursorOffset(_ cursorOffset: Int) {
        guard cursorOffset > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            SnippetExpander.shared.postSynthetic(KeyCode.leftArrow, count: cursorOffset)
        }
    }

    /// Wait for the previous app to become active (or the configured delay), then
    /// synthesize ⌘V. Retries once if the frontmost app is still Jfred.
    private func pasteIntoPreviousApp(after: (() -> Void)? = nil) {
        let delayMs = max(0, preferences.pasteDelayMs)
        let target = previousApp
        func firePaste(tries: Int) {
            let front = NSWorkspace.shared.frontmostApplication
            let ready = target == nil
                || front?.processIdentifier == target?.processIdentifier
                || front?.bundleIdentifier != Bundle.main.bundleIdentifier
            if ready || tries >= 1 {
                postKey(9, flags: .maskCommand)
                after?()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                firePaste(tries: 1)
            }
        }
        if let target {
            target.activate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delayMs)) {
            firePaste(tries: 0)
        }
    }

    private func writeClipboard(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    func showLarge(_ text: String) {
        launcher?.showLarge(text, size: preferences.largeTypeSize, font: preferences.largeTypeFont)
    }

    /// The system command for `id`, once the user has confirmed it when
    /// Preferences asks for that. Nil when it is disabled or cancelled. The
    /// alert runs here, on the main thread, before any command work starts.
    private func confirmedSystemEffect(_ id: String) -> SystemEffect? {
        guard let effect = ActionExecutor.systemEffect(id: id, disabled: preferences.systemDisabled, ejectScope: preferences.ejectScope) else { return nil }
        if case .setOutputVolume = effect { return effect }
        if preferences.systemConfirm.contains(id) {
            let alert = NSAlert()
            alert.messageText = "Run this system command?"
            alert.informativeText = "This action may interrupt what you are doing."
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        }
        return effect
    }

    private func performSystem(_ effect: SystemEffect) {
        if effect.runsOnCommandQueue {
            let exclusions = preferences.ejectExclusions
            CommandQueue.run { SystemEffectRunner.perform(effect, ejectExclusions: exclusions) }
            return
        }
        switch effect {
        case .quitAll:
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                app.terminate()
            }
        case .showDesktop: postKey(103)
        case .missionControl: NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        case .launchpad:
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.launchpad.launcher") {
                NSWorkspace.shared.open(url)
            }
        case .screenshot:
            Task.detached { _ = Shell.run("/usr/sbin/screencapture", ["-i"], timeout: 60) }
        case .unknown(let name):
            debugLine = "Unknown command \(name)"
        default:
            break
        }
    }

    /// Open `command` in the preferred terminal. The AppleScript or `open`
    /// call runs on `CommandQueue`, never on the main thread.
    private func runInTerminal(_ command: String) {
        let escaped = command
            .replacingOccurrences(of: "\0", with: "")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let terminalScript = """
        tell application "Terminal"
          activate
          do script "\(escaped)"
        end tell
        """
        switch preferences.terminalApp {
        case "iTerm":
            let script = """
            tell application "iTerm"
              activate
              create window with default profile
              tell current session of current window to write text "\(escaped)"
            end tell
            """
            CommandQueue.run { _ = Shell.osascript(script) }
        case "Ghostty":
            CommandQueue.run { _ = Shell.run("/usr/bin/open", ["-na", "Ghostty", "--args", "-e", "/bin/zsh", "-lc", command]) }
        case "Alacritty":
            CommandQueue.run { _ = Shell.run("/usr/bin/open", ["-na", "Alacritty", "--args", "-e", "/bin/zsh", "-lc", command]) }
        case "Custom":
            let custom = preferences.terminalCustomScript.replacingOccurrences(of: "{query}", with: escaped)
            let script = custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? terminalScript : custom
            CommandQueue.run { _ = Shell.osascript(script) }
        default:
            CommandQueue.run { _ = Shell.osascript(terminalScript) }
        }
    }

    private func runWorkflow(payloadText: String, forced: String) {
        guard let payload = WorkflowRunPayload.decode(payloadText) else {
            debugLine = "The workflow result was malformed."
            return
        }
        runWorkflow(payload: payload, forced: forced)
    }

    private func runWorkflow(payload: WorkflowRunPayload, forced: String) {
        workflowCoordinator.run(payload: payload, workflows: workflows, forced: forced)
    }

    func exportWorkflowArchive(_ workflow: Workflow, to destination: URL) throws {
        try workflowCoordinator.exportPackage(workflow, to: destination)
    }

    func applyHotkeys(force: Bool = false) {
        hotkeyCoordinator.apply(preferences: preferences, workflows: workflows, statusItemHidden: knowledge["statusItem"] == "hidden", force: force)
    }

    func applyLoginItem() {
        do {
            if preferences.launchAtLogin {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            hotkeyWarning = "Login item needs the app to live in a stable folder. \(error.localizedDescription)"
        }
    }

    func applyExpander() {
        SnippetExpander.shared.update(
            enabled: preferences.snippetsEnabled,
            snippets: snippets,
            wordBased: preferences.snippetWordBased,
            playSound: preferences.snippetExpandPlaySound,
            restoreClipboard: preferences.snippetExpandRestoreClipboard,
            ignoreApps: preferences.snippetIgnoreApps,
            expandImmediately: preferences.snippetExpandImmediately
        )
        snippetExpansionWarning = SnippetExpander.shared.tapWarning
    }

    func showClipboardViewer() {
        guard preferences.clipboardEnabled else { return }
        if launcherVisible && clipboardViewerActive {
            hideLauncher(reactivate: true)
            return
        }
        clipboardViewerActive = true
        selectAllOnFocus = false
        fromHistory = false
        transientItem = nil
        query = ""
        selection = 0
        universalActionsCoordinator.resetActionPanel()
        workflowCoordinator.cancelWorkflowViewWork()
        workflowCoordinator.activeWorkflowView = nil
        if launcherVisible {
            focusToken += 1
            scheduleSearch()
            launcher?.layout(animated: false)
            return
        }
        launcherEpoch += 1
        searchCoordinator.beginSession()
        previousApp = NSWorkspace.shared.frontmostApplication
        if previousApp?.bundleIdentifier == Bundle.main.bundleIdentifier { previousApp = nil }
        if previousApp != nil { sinkPreferencesBehindOtherApps() }
        SnippetExpander.shared.setSuspended(true)
        launcherVisible = true
        focusToken += 1
        scheduleSearch()
        launcher?.show()
    }

    func showSelectionActions() {
        if let text = Accessibility.selectedText() {
            let title = String(text.split(separator: "\n").first ?? Substring(text)).trimmingCharacters(in: .whitespaces)
            presentTransient(SearchResult(
                id: "selection:text", title: title.isEmpty ? "Selected Text" : String(title.prefix(120)),
                subtitle: "Universal Action", icon: "symbol:text.cursor", kind: "text",
                payload: text, category: "action", score: 2
            ))
            return
        }
        guard Self.finderIsFrontmost() else { return }
        // Asking Finder for its selection is an AppleScript round trip that can
        // take seconds. Fetch it off the main thread and present it when it
        // arrives, unless the launcher was used in the meantime.
        let epoch = launcherEpoch
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let files = Accessibility.finderSelection()
            Task { @MainActor in
                guard let self, self.launcherEpoch == epoch, Self.finderIsFrontmost() else { return }
                self.presentFinderSelection(files)
            }
        }
    }

    private static func finderIsFrontmost() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
    }

    private func presentFinderSelection(_ files: [String]) {
        let paths = files.filter { $0.hasPrefix("/") }
        guard let first = paths.first else { return }
        if preferences.fileBufferEnabled {
            fileBuffer = paths.map { path in
                SearchResult(
                    id: "selection:file:\(path)",
                    title: (path as NSString).lastPathComponent,
                    subtitle: path,
                    icon: "file:\(path)",
                    kind: "file",
                    payload: path,
                    category: "action",
                    score: 2
                )
            }
            universalActionsCoordinator.fileBufferLastUsed = Date()
        }
        let title = (first as NSString).lastPathComponent
        presentTransient(SearchResult(
            id: "selection:file:\(first)", title: title, subtitle: paths.count > 1 ? "\(paths.count) selected files" : first,
            icon: "file:\(first)", kind: "file", payload: paths.joined(separator: "\n"), category: "action", score: 2
        ))
    }

    private func presentTransient(_ item: SearchResult) {
        launcherEpoch += 1
        previousApp = NSWorkspace.shared.frontmostApplication
        if previousApp?.bundleIdentifier == Bundle.main.bundleIdentifier { previousApp = nil }
        transientItem = item
        query = ""
        anchorHover()
        results = [item]
        selection = 0
        launcherVisible = true
        focusToken += 1
        SnippetExpander.shared.setSuspended(true)
        launcher?.show()
        launcher?.layout()
        showActions()
    }

    func clearClipboardHistory() {
        clipboardCoordinator.clearHistory()
    }

    func clearUsageData() {
        usage = []
        scheduleSave()
    }

    func clearClipboardHistory(lastMinutes minutes: Int) {
        clipboardCoordinator.clearHistory(lastMinutes: minutes)
    }

    func removeDuplicateClips() {
        clipboardCoordinator.removeDuplicateClips()
    }

    private func supportDirectory() -> URL {
        SupportPaths.syncDirectory(syncFolder: preferences.syncFolder)
    }

    private func localDirectory() -> URL {
        SupportPaths.localDirectory()
    }

    private func applyDiskState(_ state: DiskState) {
        preferences = state.preferences
        workflows = state.workflows.filter { !WorkflowSync.isLegacyPlaceholder($0) }
        snippets = state.snippets
        clipboardCoordinator.replaceLoadedClips(state.clips.map { ClipboardCoordinator.resolveImagePath($0, syncFolder: state.preferences.syncFolder) })
        usage = state.usage
        knowledge = state.knowledge
        selections = state.selections
        queryWeights = searchCoordinator.loadQueryWeights()
    }

    private func load() {
        hardenSupportFolder()
        let local = localDirectory()
        let hinted = SupportPaths.configuredSyncFolder()
        JfredStore.migrateImportedWorkflowsIfNeeded(syncFolder: hinted)
        let directory = SupportPaths.syncDirectory(syncFolder: hinted)
        let loaded = StateStore.load(syncDirectory: directory, localDirectory: local)
        if let state = loaded.state {
            if loaded.usedBackup {
                let line = "Jfred: state.json was unreadable; loaded workflows from state.json.bak\n"
                FileHandle.standardError.write(Data(line.utf8))
            }
            applyDiskState(state)
            let allSkipped = state.skippedWorkflowCount > 0 && state.workflows.isEmpty
            stateWriter.configure(canOverwriteStateFile: !allSkipped, canReplaceStateBackup: !allSkipped, protectedSections: loaded.protectedSections)
        } else {
            preferences = Preferences()
            workflows = Seed.workflows()
            snippets = Seed.snippets()
            clipboardCoordinator.replaceLoadedClips(loaded.clips.map { ClipboardCoordinator.resolveImagePath($0, syncFolder: preferences.syncFolder) })
            usage = loaded.usage
            // Do not overwrite an existing unreadable state.json or a good backup
            // with a seed state. First launch (no file yet) may still write.
            let url = directory.appendingPathComponent(StateFileName.state)
            stateWriter.configure(canOverwriteStateFile: !FileManager.default.fileExists(atPath: url.path), canReplaceStateBackup: false, protectedSections: loaded.protectedSections)
        }
        var sectionsToWrite = loaded.sectionsToWrite
        if preferences.syncFolder != hinted {
            SupportPaths.storeSyncFolder(preferences.syncFolder)
            JfredStore.migrateImportedWorkflowsIfNeeded(syncFolder: preferences.syncFolder)
            sectionsToWrite.insert(.main)
        }
        lastSaveDirectory = SupportPaths.syncDirectory(syncFolder: preferences.syncFolder)
        // Loading is not a change. Clips or usage still inside state.json move
        // to their own files with the first save. A newly configured sync folder
        // still needs preferences and snippets written there.
        unsavedSections = sectionsToWrite
        unsavedLocalKnowledge = false
        unsavedLocalSelections = false
        mainNeedsLocalSync = loaded.sectionsToWrite.contains(.main)
        finishJfredStore()
        if !loaded.sectionsToWrite.isEmpty { scheduleSave() }
    }

    private func finishJfredStore() {
        if knowledge["launcher.sync"] != "1", let loaded = JfredStore.apply(self) {
            knowledge["launcher.sync"] = "1"
            JfredStore.syncWorkflows(self, loaded)
            scheduleSave()
        } else {
            JfredStore.syncWorkflows(self, JfredStore.reloadWorkflows())
        }
    }

    func importLauncherSettings() {
        guard let loaded = JfredStore.apply(self) else { return }
        knowledge["launcher.sync"] = "1"
        JfredStore.syncWorkflows(self, loaded)
        applyHotkeys()
        applyExpander()
        refreshStatusItem()
        scheduleSave()
    }

    /// Delay before saving changes. Usage events only feed the statistics
    /// pane, so they wait longer and ride along with any other save.
    private static let saveDelay: TimeInterval = 0.35
    private static let usageSaveDelay: TimeInterval = 5

    private func scheduleSave() {
        guard persistsEdits else { return }
        let usageOnly = unsavedSections.isSubset(of: .usage) && !unsavedLocalKnowledge && !unsavedLocalSelections
        // A save is already coming; usage events join it without delaying it.
        if usageOnly, saveWork != nil { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (usageOnly ? Self.usageSaveDelay : Self.saveDelay), execute: work)
    }

    private func hardenSupportFolder() {
        let local = localDirectory()
        let sync = SupportPaths.syncDirectory(syncFolder: SupportPaths.configuredSyncFolder())
        for dir in [local, sync] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            for name in [StateFileName.state, StateFileName.backup, StateFileName.usage] {
                let file = dir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: file.path) {
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
                }
            }
        }
        let images = SupportPaths.clipImagesDirectory()
        if let files = try? FileManager.default.contentsOfDirectory(at: images, includingPropertiesForKeys: nil) {
            for file in files {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
        }
    }

    /// Hands the changed sections to `stateWriter`, which encodes and writes
    /// them on its own queue. Only copying the values happens here.
    private func save() {
        saveWork = nil
        var sections = unsavedSections
        var saveKnowledge = unsavedLocalKnowledge
        var saveSelections = unsavedLocalSelections
        let local = localDirectory()
        let directory = supportDirectory()
        SupportPaths.storeSyncFolder(preferences.syncFolder)
        let directoryChanged = directory != lastSaveDirectory
        let syncLocalInMain = mainNeedsLocalSync || directoryChanged
        mainNeedsLocalSync = false
        if directoryChanged {
            sections = .all
            saveKnowledge = true
            saveSelections = true
            lastSaveDirectory = directory
        }
        guard !sections.isEmpty || saveKnowledge || saveSelections else { return }
        unsavedSections = []
        unsavedLocalKnowledge = false
        unsavedLocalSelections = false
        var snapshot = StateWriter.Snapshot()
        if sections.contains(.main) {
            snapshot.main = DiskState(preferences: preferences, workflows: workflows, snippets: snippets, clips: [], usage: [], knowledge: knowledge, selections: selections)
            snapshot.includesLocalTablesInMain = syncLocalInMain
        }
        if saveKnowledge { snapshot.knowledge = knowledge }
        if saveSelections { snapshot.selections = selections }
        if sections.contains(.clips) { snapshot.clips = clips }
        if sections.contains(.usage) { snapshot.usage = usage }
        snapshot.syncDirectory = directory
        snapshot.localDirectory = local
        stateWriter.submit(snapshot, syncDirectory: directory, localDirectory: local)
    }

    private func refreshStatusItem() {
        if showStatusItem {
            if statusItem == nil { installStatusItem() }
            return
        }
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = menuHatImage()
        statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        menu.addItem(withTitle: "Show Jfred", action: #selector(statusShow), keyEquivalent: "")
        menu.addItem(withTitle: "Preferences", action: #selector(statusPrefs), keyEquivalent: ",")
        if let version = pendingUpdate?.version {
            menu.addItem(.separator())
            menu.addItem(withTitle: "Update to \(version)…", action: #selector(statusUpdate), keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Jfred", action: #selector(statusQuit), keyEquivalent: "q")
        for entry in menu.items { entry.target = self }
        statusItem.menu = menu
    }

    private var statusItem: NSStatusItem?

    @objc private func statusShow() { showLauncher() }
    @objc private func statusPrefs() { showPreferences() }
    @objc private func statusUpdate() {
        section = .update
        showPreferences()
    }
    @objc private func statusQuit() { quit() }
}

enum PrefSection: String, CaseIterable, Identifiable {
    case general, features, workflows, appearance, advanced, usage, help, update
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: "General"
        case .features: "Features"
        case .workflows: "Workflows"
        case .appearance: "Appearance"
        case .advanced: "Advanced"
        case .usage: "Usage"
        case .help: "Help"
        case .update: "Update"
        }
    }
    var symbol: String {
        switch self {
        case .general: "hat"
        case .features: "checkmark"
        case .workflows: "square.grid.2x2"
        case .appearance: "paintbrush.fill"
        case .advanced: "slider.horizontal.3"
        case .usage: "chart.xyaxis.line"
        case .help: "lifepreserver"
        case .update: "square.and.arrow.down"
        }
    }
}

enum AppRelease {
    static var version: String {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if let raw, !raw.isEmpty { return raw }
        return "0.1.0"
    }
}

enum FeatureID: String, CaseIterable, Identifiable {
    case defaultResults, fileSearch, universalActions, webSearch, bookmarks, clipboard, snippets, calculator, dictionary, onePassword, system, terminal, largeType, previews
    var id: String { rawValue }
    var title: String {
        switch self {
        case .defaultResults: "Default Results"
        case .fileSearch: "File Search"
        case .universalActions: "Universal Actions"
        case .webSearch: "Web Search"
        case .bookmarks: "Web Bookmarks"
        case .clipboard: "Clipboard History"
        case .snippets: "Snippets"
        case .calculator: "Calculator"
        case .dictionary: "Dictionary"
        case .onePassword: "1Password"
        case .system: "System"
        case .terminal: "Terminal"
        case .largeType: "Large Type"
        case .previews: "Previews"
        }
    }
    var subtitle: String {
        switch self {
        case .defaultResults: "Scope, Types, Fallbacks"
        case .fileSearch: "Search, Navigation, Buffer"
        case .universalActions: "Files, Text, URLs"
        case .webSearch: "Custom, URLs, History"
        case .bookmarks: "Safari, Chrome"
        case .clipboard: "History, Merging"
        case .snippets: "Snippets, Clippings"
        case .calculator: "Standard, Advanced"
        case .dictionary: "Spelling, Definitions"
        case .onePassword: "1Click Bookmarks"
        case .system: "Commands, Quitting, Ejecting"
        case .terminal: "Prefix, Custom Integration"
        case .largeType: "Display, Font"
        case .previews: "Quick Look, Preview panels"
        }
    }
    var symbol: String {
        switch self {
        case .defaultResults: "magnifyingglass"
        case .fileSearch: "doc.text.magnifyingglass"
        case .universalActions: "arrow.right.square"
        case .webSearch: "globe"
        case .bookmarks: "bookmark.fill"
        case .clipboard: "list.clipboard"
        case .snippets: "note.text"
        case .calculator: "plus.slash.minus"
        case .dictionary: "character.book.closed.fill"
        case .onePassword: "key.fill"
        case .system: "power"
        case .terminal: "terminal.fill"
        case .largeType: "textformat.size"
        case .previews: "eye"
        }
    }
}

struct PreferenceHit: Identifiable {
    var id: String
    var title: String
    var detail: String
    var section: PrefSection
    var feature: FeatureID?
}

enum PreferenceIndex {
    static let hits: [PreferenceHit] = {
        var rows: [PreferenceHit] = [
            PreferenceHit(id: "login", title: "Launch at login", detail: "General", section: .general, feature: nil),
            PreferenceHit(id: "hotkey", title: "Jfred Hotkey", detail: "General", section: .general, feature: nil),
            PreferenceHit(id: "location", title: "Where are you", detail: "Google and Amazon domains", section: .general, feature: nil),
            PreferenceHit(id: "permissions", title: "Permissions", detail: "Accessibility and automation", section: .general, feature: nil),
            PreferenceHit(id: "cache", title: "Clear Application Cache", detail: "Advanced", section: .advanced, feature: nil),
            PreferenceHit(id: "metadata", title: "Rebuild macOS Metadata", detail: "Advanced", section: .advanced, feature: nil),
            PreferenceHit(id: "history", title: "Store typed query", detail: "Advanced", section: .advanced, feature: nil),
            PreferenceHit(id: "learning", title: "Top Result Keyword Latching", detail: "Advanced", section: .advanced, feature: nil),
            PreferenceHit(id: "sync", title: "Syncing folder", detail: "Advanced", section: .advanced, feature: nil),
            PreferenceHit(id: "usage", title: "Usage", detail: "Stats", section: .usage, feature: nil),
            PreferenceHit(id: "theme", title: "Appearance themes", detail: "Built-in themes, custom themes and live preview", section: .appearance, feature: nil),
            PreferenceHit(id: "theme-files", title: "Import or export themes", detail: "Appearance .alfredappearance files", section: .appearance, feature: nil),
            PreferenceHit(id: "clipboard-ignore", title: "Clipboard Ignore Apps", detail: "Privacy and excluded applications", section: .features, feature: .clipboard),
            PreferenceHit(id: "snippet-expansion", title: "Auto Expansion Options", detail: "Snippets, sound and clipboard restore", section: .features, feature: .snippets),
            PreferenceHit(id: "workflow-debugger", title: "Workflow Debugger", detail: "Test query, Run, Step and breakpoints", section: .workflows, feature: nil),
            PreferenceHit(id: "universal-actions", title: "Universal Actions", detail: "Selection hotkey and action ordering", section: .features, feature: .universalActions),
            PreferenceHit(id: "help", title: "Help and diagnostics", detail: "Troubleshooting, permissions, Copy Diagnostics", section: .help, feature: nil),
            PreferenceHit(id: "update", title: "Check for Updates", detail: "Download a GitHub release and relaunch in place", section: .update, feature: nil),
        ]
        for feature in FeatureID.allCases {
            rows.append(PreferenceHit(id: feature.id, title: feature.title, detail: feature.subtitle, section: .features, feature: feature))
        }
        return rows
    }()
}

extension AppModel {
    func workflowDestination(source: UUID, modifiers: Int) -> UUID? {
        guard let workflowID = editingWorkflowID ?? selectedWorkflow,
              let workflow = workflows.first(where: { $0.id == workflowID }) else { return nil }
        return workflow.connections.first { $0.source == source && $0.modifiers == modifiers && ($0.sourceOutputUID ?? "").isEmpty }?.destination
    }

    func setWorkflowDestination(source: UUID, modifiers: Int, destination: UUID?) {
        workflowCoordinator.setWorkflowDestination(source: source, modifiers: modifiers, destination: destination)
    }

    func workflowBranchDestination(source: UUID, sourceOutputUID: String) -> UUID? {
        guard let workflowID = editingWorkflowID ?? selectedWorkflow,
              let workflow = workflows.first(where: { $0.id == workflowID }) else { return nil }
        return workflow.connections.first { $0.source == source && $0.sourceOutputUID == sourceOutputUID }?.destination
    }

    func setWorkflowBranchDestination(source: UUID, sourceOutputUID: String, destination: UUID?) {
        workflowCoordinator.setWorkflowBranchDestination(source: source, sourceOutputUID: sourceOutputUID, destination: destination)
    }

    func workflowConditionLabel(_ workflowID: UUID, _ objectID: UUID, _ index: Int) -> String {
        guard let object = workflows.first(where: { $0.id == workflowID })?.object(id: objectID),
              let conditions = object.config["conditions"]?.arrayValue,
              conditions.indices.contains(index),
              let bits = conditions[index].objectValue else { return "Condition \\(index + 1)" }
        let label = bits[string: "outputlabel"]
        return label.isEmpty ? "Condition \\(index + 1)" : label
    }
}

extension AppModel {
    func setBreakpoint(_ index: Int, _ enabled: Bool) {
        if enabled { debugBreakpoints.insert(index) } else { debugBreakpoints.remove(index) }
    }
}

extension AppModel {
    func setWorkflowHotkey(_ id: UUID, keyCode: UInt16, modifiers: UInt) {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        workflows[index].hotkey = Hotkey(keyCode: keyCode, modifiers: modifiers)
        workflowsChanged()
    }

    func setWorkflowObjectHotkey(_ workflowID: UUID, _ objectID: UUID, keyCode: UInt16, modifiers: UInt, display: String) {
        updateWorkflowObject(workflowID, objectID) { object in
            object.config["hotkey"] = .integer(Int(keyCode))
            object.config["hotmod"] = .integer(Int(modifiers))
            object.config["hotstring"] = .string(display)
        }
        syncImportedHotkey(workflowID, source: objectID)
        applyHotkeys()
    }

    func clearWorkflowObjectHotkey(_ workflowID: UUID, _ objectID: UUID) {
        updateWorkflowObject(workflowID, objectID) { object in
            object.config["hotkey"] = .integer(0)
            object.config["hotmod"] = .integer(0)
            object.config["hotstring"] = .string("")
        }
        syncImportedHotkey(workflowID, source: objectID)
        applyHotkeys()
    }

    func setWorkflowRelatedApps(_ workflowID: UUID, _ objectID: UUID, _ apps: [WorkflowRelatedApp]) {
        let value = WorkflowValue.array(apps.map { app in
            .object(["name": .string(app.name), "bundleid": .string(app.bundleID)])
        })
        updateWorkflowObject(workflowID, objectID) { object in
            object.config["relatedApps"] = value
        }
    }

    func setWorkflowObjectIcon(_ workflowID: UUID, _ objectID: UUID, from url: URL) {
        guard let workflowIndex = workflows.firstIndex(where: { $0.id == workflowID }),
              let objectIndex = workflows[workflowIndex].objects.firstIndex(where: { $0.id == objectID }),
              let root = workflows[workflowIndex].rootPath else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let object = workflows[workflowIndex].objects[objectIndex]
        let filename = (object.alfredUID.isEmpty ? object.id.uuidString : object.alfredUID) + ".png"
        let destination = URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(filename)
        do {
            try png.write(to: destination, options: .atomic)
        } catch {
            return
        }
        workflows[workflowIndex].objects[objectIndex].config["icon"] = .string(filename)
        workflowEdited()
    }

    private func updateWorkflowObject(_ workflowID: UUID, _ objectID: UUID, _ change: (inout WorkflowObject) -> Void) {
        guard let workflowIndex = workflows.firstIndex(where: { $0.id == workflowID }),
              let objectIndex = workflows[workflowIndex].objects.firstIndex(where: { $0.id == objectID }) else { return }
        change(&workflows[workflowIndex].objects[objectIndex])
    }

    /// The workflow-level hotkey is the first Hotkey object, matching import.
    private func syncImportedHotkey(_ workflowID: UUID, source objectID: UUID) {
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }),
              workflows[index].objects.first(where: { $0.kind == .hotkey })?.id == objectID,
              let object = workflows[index].object(id: objectID) else { return }
        let code = object.config["hotkey"]?.intValue ?? 0
        if code == 0 {
            workflows[index].hotkey = nil
        } else {
            let modifiers = UInt(truncatingIfNeeded: object.config["hotmod"]?.intValue ?? 0)
            workflows[index].hotkey = Hotkey(keyCode: UInt16(truncatingIfNeeded: code), modifiers: modifiers)
        }
    }

    func clearWorkflowHotkey(_ id: UUID) {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return }
        workflows[index].hotkey = nil
        workflowsChanged()
    }

    func setWorkflowDelay(_ objectID: UUID, _ seconds: Double) {
        guard let workflowID = editingWorkflowID ?? selectedWorkflow,
              let workflowIndex = workflows.firstIndex(where: { $0.id == workflowID }),
              let objectIndex = workflows[workflowIndex].objects.firstIndex(where: { $0.id == objectID }) else { return }
        workflows[workflowIndex].objects[objectIndex].config["seconds"] = .number(max(0, min(30, seconds)))
    }
}

extension AppModel: HotkeyCoordinatorHost {
    var hotkeyWorkflows: [Workflow] { workflows }

    func hotkeyToggleLauncher() {
        toggleLauncher()
    }

    func hotkeyShowSelectionActions() {
        showSelectionActions()
    }

    func hotkeyShowClipboardViewer() {
        showClipboardViewer()
    }

    func hotkeyShowSnippets() {
        showSnippetBrowser()
    }

    func hotkeyShowLauncher(query: String) {
        if !launcherVisible { showLauncher() }
        selectAllOnFocus = false
        self.query = query
        focusToken += 1
    }

    func hotkeyRunWorkflow(payload: WorkflowRunPayload) {
        runWorkflow(payload: payload, forced: "")
    }

    func hotkeyRevealStatusItem() {
        showStatusItem = true
    }
}

extension AppModel: UniversalActionsHost {
    var uaPreferences: Preferences { preferences }
    var uaWorkflows: [Workflow] { workflows }
    var uaKnowledge: [String: String] {
        get { knowledge }
        set { knowledge = newValue }
    }
    var uaResults: [SearchResult] { results }
    var uaSelection: Int {
        get { selection }
        set { selection = newValue }
    }

    func uaScheduleSave() {
        scheduleSave()
    }

    func uaLayout() {
        launcher?.layout()
    }

    func uaRun(_ item: SearchResult, forced: String) {
        run(item, forced: forced)
    }

    func uaReveal(_ item: SearchResult) {
        reveal(item)
    }

    func uaHideLauncher(reactivate: Bool) {
        hideLauncher(reactivate: reactivate)
    }

    func uaQuickLook() {
        quickLookSelected()
    }

    func uaLargeType() {
        largeTypeSelected()
    }

    func uaPasteClipboard(_ clip: ClipItem) {
        pasteClipboardItem(clip)
    }

    func uaPasteSnippet(_ item: SearchResult) {
        pasteSnippetItem(item)
    }

    func uaPasteText(_ text: String) {
        pasteToPrevious(text)
    }

    func uaWriteClipboard(_ text: String) {
        writeClipboard(text)
    }

    func uaSnippetPlainText(_ item: SearchResult) -> String {
        expandedSnippet(item).text
    }

    func uaOpenURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func uaRunWorkflow(payloadText: String) {
        runWorkflow(payloadText: payloadText, forced: "")
    }

    func uaOpenFile(_ path: String) {
        openFile(path)
    }

    func uaClip(id: String) -> ClipItem? {
        clips.first { $0.id.uuidString == id }
    }
}

extension AppModel: SearchHost {
    var searchQuery: String { query }
    var searchClipboardViewerActive: Bool { clipboardViewerActive }
    var searchLauncherVisible: Bool { launcherVisible }
    var searchResultsEmpty: Bool { results.isEmpty }
    var searchPreferences: Preferences { preferences }
    var searchWorkflows: [Workflow] { workflows }
    var searchFromHistory: Bool {
        get { fromHistory }
        set { fromHistory = newValue }
    }
    var searchHistoryCursor: Int? {
        get { historyCursor }
        set { historyCursor = newValue }
    }
    var searchTransient: SearchResult? {
        get { transientItem }
        set { transientItem = newValue }
    }
    func makeSearchContext(files: [FileHit], definition: String?, spellSuggestions: [String]) -> SearchContext {
        makeSearchContext(files: files, definition: definition, spellSuggestions: spellSuggestions, forced: nil)
    }
    func searchInstall(_ rows: [SearchResult], resetSelection: Bool) {
        anchorHover()
        results = rows
        if resetSelection || !rows.indices.contains(selection) {
            selection = 0
        }
        func icons(_ rows: ArraySlice<SearchResult>) -> [IconCache.Request] {
            rows.flatMap { [$0.icon, $0.badge] }.compactMap(IconCache.Request.init(icon:))
        }
        IconCache.shared.prefetchResults(
            visible: icons(rows.prefix(LauncherMetrics.visibleRows)),
            rest: icons(rows.dropFirst(LauncherMetrics.visibleRows))
        )
        launcher?.layout()
    }
    func searchKnowledgeLatch(_ key: String, itemID: String) {
        knowledge[key] = itemID
    }
    func searchSetSelection(_ id: String, _ stat: SelectionStat) {
        selections[id] = stat
    }
    func searchSetQueryWeight(_ query: String, _ itemID: String, _ stat: SelectionStat) {
        var bucket = queryWeights[query] ?? [:]
        bucket[itemID] = stat
        queryWeights[query] = bucket
    }
    func searchQueryWeight(_ query: String, _ itemID: String) -> SelectionStat? {
        queryWeights[query]?[itemID]
    }
    func searchSelection(_ id: String) -> SelectionStat? {
        selections[id]
    }
}

extension AppModel: WorkflowHost {
    var wfLauncherVisible: Bool { launcherVisible }
    var wfGeneration: Int { searchCoordinator.generation }
    var wfSelections: [String: SelectionStat] { selections }
    var wfResultsEmpty: Bool { results.isEmpty }
    var wfAutomaticDelay: TimeInterval { searchCoordinator.typingCadence.delay }
    func wfDirectory(_ workflow: Workflow) -> URL? { workflowDirectory(workflow) }
    func wfMissingWorkflow() {
        debugLine = "The workflow could not be found."
    }
    func wfFinished(_ state: WorkflowRunState) {
        for entry in state.logs {
            let prefix = entry.isError ? "⚠︎" : "•"
            let output = entry.output.isEmpty ? "" : "  ↳ " + entry.output.replacingOccurrences(of: "\n", with: " ")
            appendDebugLine("\(prefix) \(entry.title): \(entry.detail)\(output)")
        }
        debugLine = state.logs.last.map { "\($0.title): \($0.detail)" } ?? "Workflow finished"
        applyWorkflowEffects(state.effects)
        if !state.keepLauncherOpen, launcherVisible {
            hideLauncher(reactivate: false)
        }
    }
}

extension AppModel: WorkflowEditing {
    var editWorkflows: [Workflow] {
        get { workflows }
        set { workflows = newValue }
    }
    var editWorkflowID: UUID? { editingWorkflowID ?? selectedWorkflow }
    var editConfigPresented: Bool { workflowConfigPresented }
    var editSelectedObject: UUID? {
        get { selectedWorkflowObject }
        set { selectedWorkflowObject = newValue }
    }
    var editDebugQuery: String { debugQuery }
    func editGraphChanged() { workflowEdited() }
    func editPersist() { save() }
    func editApplyHotkeys() { applyHotkeys() }
    func editOrderLauncher() {
        launcherVisible = true
        universalActionsCoordinator.resetActionPanel()
        SnippetExpander.shared.setSuspended(true)
        launcher?.show()
    }
    func editLayoutLauncher(animated: Bool) { launcher?.layout(animated: animated) }
    func editActivatePreviousApp() { previousApp?.activate() }
    func editSetDebugLine(_ text: String) { debugLine = text }
    func editAppendDebugLine(_ text: String) { appendDebugLine(text) }
    func editReplaceDebugLines(_ lines: [String]) { debugLines = Array(lines.suffix(500)) }

    private func appendDebugLine(_ line: String) {
        debugLines.append(line)
        if debugLines.count > 500 {
            debugLines.removeFirst(debugLines.count - 500)
        }
    }
    func editRevealDebugger() { debuggerVisible = true }
    func editSelectWorkflowIfNeeded(_ id: UUID) {
        if selectedWorkflow == nil { selectedWorkflow = id }
    }
    func editSearch(query: String, show: Bool) {
        let clamped = String(query.prefix(512))
        selectAllOnFocus = false
        if show {
            showLauncher()
            fromHistory = false
            selectAllOnFocus = false
            self.query = clamped
            focusToken += 1
            scheduleSearch()
        } else {
            fromHistory = false
            self.query = clamped
            if launcherVisible { scheduleSearch() }
        }
    }
    func editShowSnippets() { showSnippetBrowser() }
    func editApplyEffects(_ effects: [WorkflowEffect]) { applyWorkflowEffects(effects) }
}
