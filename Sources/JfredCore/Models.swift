import Foundation

public struct Hotkey: Codable, Equatable, Sendable {
    public var keyCode: UInt16
    public var modifiers: UInt

    public init(keyCode: UInt16, modifiers: UInt) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let screenshotDefault = Hotkey(keyCode: 49, modifiers: Hotkey.controlOptionShiftCommand)
    public static let fallback = Hotkey(keyCode: 49, modifiers: Hotkey.controlOption)

    public static let clipboardDefault = Hotkey(keyCode: 8, modifiers: Hotkey.command | Hotkey.option)
    public static let selectionDefault = Hotkey(keyCode: 42, modifiers: Hotkey.command | Hotkey.option)

    public static let command: UInt = 1 << 20
    public static let shift: UInt = 1 << 17
    public static let option: UInt = 1 << 19
    public static let control: UInt = 1 << 18
    public static let controlOptionShiftCommand: UInt = command | shift | option | control
    public static let controlOption: UInt = control | option

    public var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers & Hotkey.command != 0 { mask |= 256 }
        if modifiers & Hotkey.shift != 0 { mask |= 512 }
        if modifiers & Hotkey.option != 0 { mask |= 2048 }
        if modifiers & Hotkey.control != 0 { mask |= 4096 }
        return mask
    }
}

public struct WebSearch: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var keyword: String
    public var urlTemplate: String
    public var enabled: Bool
    public var fallback: Bool
    public var symbol: String

    public init(id: String, title: String, keyword: String, urlTemplate: String, enabled: Bool, fallback: Bool, symbol: String) {
        self.id = id
        self.title = title
        self.keyword = keyword
        self.urlTemplate = urlTemplate
        self.enabled = enabled
        self.fallback = fallback
        self.symbol = symbol
    }

    public static let defaults: [WebSearch] = [
        WebSearch(id: "google", title: "Google", keyword: "g", urlTemplate: "https://{google}/search?q={query}", enabled: true, fallback: true, symbol: "magnifyingglass"),
        WebSearch(id: "amazon", title: "Amazon", keyword: "amazon", urlTemplate: "https://{amazon}/s?k={query}", enabled: true, fallback: true, symbol: "cart"),
        WebSearch(id: "wiki", title: "Wikipedia", keyword: "wiki", urlTemplate: "https://en.wikipedia.org/wiki/Special:Search?search={query}", enabled: true, fallback: true, symbol: "book"),
        WebSearch(id: "youtube", title: "YouTube", keyword: "yt", urlTemplate: "https://www.youtube.com/results?search_query={query}", enabled: true, fallback: false, symbol: "play.rectangle"),
        WebSearch(id: "maps", title: "Maps", keyword: "maps", urlTemplate: "https://maps.apple.com/?q={query}", enabled: true, fallback: false, symbol: "map"),
        WebSearch(id: "github", title: "GitHub", keyword: "gh", urlTemplate: "https://github.com/search?q={query}", enabled: true, fallback: false, symbol: "chevron.left.forwardslash.chevron.right"),
    ]
}

public struct CustomTheme: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var width: Double
    public var radius: Double
    public var paddingH: Double
    public var paddingV: Double
    public var querySize: Double
    public var resultTextSize: Double
    public var resultSubtextSize: Double
    public var shortcutSize: Double
    public var iconSize: Double
    public var iconPadding: Double
    public var rowPaddingV: Double
    public var textSpacing: Double
    public var background: String
    public var query: String
    public var title: String
    public var subtitle: String
    public var selected: String
    public var selectedTitle: String
    public var selectedSubtitle: String
    public var searchBackground: String
    public var border: String
    public var fontName: String?

    public init(id: String = UUID().uuidString, name: String, width: Double = 559, radius: Double = 3, paddingH: Double = 9, paddingV: Double = 8, querySize: Double = 34, resultTextSize: Double = 18, resultSubtextSize: Double = 12, shortcutSize: Double = 16, iconSize: Double = 40, iconPadding: Double = 4, rowPaddingV: Double = 3, textSpacing: Double = 5, background: String = "#FFFFFFDB", query: String = "#000000FF", title: String = "#000000E5", subtitle: String = "#00000065", selected: String = "#480069E4", selectedTitle: String = "#FFFFFFFF", selectedSubtitle: String = "#FFFFFFC4", searchBackground: String = "#0000001A", border: String = "#0000007F", fontName: String? = nil) {
        self.id = id
        self.name = name
        self.width = width
        self.radius = radius
        self.paddingH = paddingH
        self.paddingV = paddingV
        self.querySize = querySize
        self.resultTextSize = resultTextSize
        self.resultSubtextSize = resultSubtextSize
        self.shortcutSize = shortcutSize
        self.iconSize = iconSize
        self.iconPadding = iconPadding
        self.rowPaddingV = rowPaddingV
        self.textSpacing = textSpacing
        self.background = background
        self.query = query
        self.title = title
        self.subtitle = subtitle
        self.selected = selected
        self.selectedTitle = selectedTitle
        self.selectedSubtitle = selectedSubtitle
        self.searchBackground = searchBackground
        self.border = border
        self.fontName = fontName
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    public var launchAtLogin: Bool
    public var hotkey: Hotkey
    public var location: String
    public var useDotCom: Bool
    public var systemSettingsEnabled: Bool
    public var extraFolders: Bool
    public var extraDocuments: Bool
    public var extraText: Bool
    public var extraImages: Bool
    public var extraArchives: Bool
    public var extraScripts: Bool
    public var searchAllFileTypes: Bool
    public var scopeApplications: Bool
    public var scopeHome: Bool
    public var scopePaths: [String]
    public var includeSystemApps: Bool
    public var includeUserApps: Bool
    public var includePreferencePanes: Bool
    public var fallbackMode: String
    public var webSearches: [WebSearch]
    public var urlHistory: [String]
    public var themeID: String
    public var customThemes: [CustomTheme]
    public var storeTypedQuery: Bool
    public var showLatestQuery: Bool
    public var topResultLatching: Bool
    public var selectionHotkeyMode: String
    public var modifierControl: String
    public var modifierOption: String
    public var modifierCommand: String
    public var syncFolder: String
    public var snippetsEnabled: Bool
    public var clipboardEnabled: Bool
    public var clipboardLimit: Int
    public var calculatorEnabled: Bool
    public var dictionaryEnabled: Bool
    public var onePasswordEnabled: Bool
    public var largeTypeSize: Double
    public var largeTypeFont: String
    public var quickLookEnabled: Bool
    /// Milliseconds to wait after activating the previous app before synthesizing ⌘V.
    public var pasteDelayMs: Int
    public var terminalApp: String
    public var fileSearchMax: Int
    public var autoUpdateCheck: String
    public var recentQueries: [String]
    public var lastQueryDate: Date?
    public var newsletterEmail: String
    public var safariBookmarks: Bool
    public var chromeBookmarks: Bool
    public var fileBufferEnabled: Bool

    // File search keywords, filters and result limit.
    public var quickSearchEnabled: Bool
    public var fileOpenKeyword: String
    public var fileFindKeyword: String
    public var fileInsideKeyword: String
    public var fileTagsKeyword: String
    public var hiddenFileTypes: [String]
    public var fileOpenEnabled: Bool
    public var fileFindEnabled: Bool
    public var fileInsideEnabled: Bool
    public var fileTagsEnabled: Bool

    // Bookmark result behaviour.
    public var bookmarkResultMode: String
    public var bookmarkOpenMode: String
    public var bookmarkKeyword: String
    public var fileOpenWithFinder: Bool
    public var clipboardIgnoreDuplicates: Bool
    public var clipboardClearOnQuit: Bool
    public var clipboardIgnoreUniversalText: Bool
    public var clipboardIgnoreUniversalFiles: Bool

    // Clipboard history.
    public var clipboardKeepText: Bool
    public var clipboardKeepImages: Bool
    public var clipboardKeepFiles: Bool
    public var clipboardRetention: String
    public var clipboardRetentionText: String
    public var clipboardRetentionImages: String
    public var clipboardRetentionFiles: String
    /// Per-type retention in days. Missing keys in older `state.json` files are
    /// derived from the matching retention label (`3 months` is 90 days).
    public var clipboardTextDays: Int
    public var clipboardImageDays: Int
    public var clipboardFileDays: Int
    public var clipboardViewerKeyword: String
    public var clipboardClearKeyword: String
    public var clipboardClearKeywordEnabled: Bool

    // Snippets.
    public var snippetKeyword: String
    public var snippetShowKeywordInResult: Bool
    public var snippetMatching: String
    public var snippetWordBased: Bool
    public var snippetExpandPlaySound: Bool
    public var snippetExpandRestoreClipboard: Bool
    public var snippetIgnoreApps: [String]
    public var snippetExpandImmediately: Bool
    public var clipboardHotkey: Hotkey
    public var selectionHotkey: Hotkey

    // Large type.
    public var largeTypeBackgroundMode: String
    public var largeTypeAutoHide: Bool
    public var largeTypeShowOnMouseScreen: Bool

    // Previews.
    public var noPreviewTypes: [String]
    public var noPreviewPaths: [String]

    // Clipboard additions.
    public var clipboardAutoPaste: Bool
    public var clipboardMaxSize: Int
    public var clipboardIgnoreConcealed: Bool
    public var clipboardIgnoreAutoGenerated: Bool
    public var clipboardMoveToTopOnUse: Bool
    public var clipboardSnippetsAtTop: Bool
    public var clipboardSnippetsWhenSearching: Bool
    public var clipboardIgnoreApps: [String]

    // File search additions.
    public var fileOpenFoldersInFinder: Bool
    public var fileClearBufferAfterAction: Bool
    public var fileBufferTimeoutMinutes: Int
    public var fileCustomHomeFolder: String
    public var fileEscapePathForTerminal: Bool
    public var fileRunAppleScriptsInsteadOfOpening: Bool
    public var fileUseTypeIconsForExternal: Bool
    public var fileTouchFolders: Bool
    public var fileTouchAliases: Bool

    // Calculator additions.
    public var calculatorAdvanced: Bool
    public var calculatorUseGroupingSeparator: Bool

    // Dictionary.
    public var dictionaryDefineEnabled: Bool
    public var dictionaryDefineKeyword: String
    public var dictionaryPasteOnAction: Bool
    public var dictionarySpellEnabled: Bool
    public var dictionarySpellKeyword: String

    // Extra bookmark sources and browser history.
    public var firefoxBookmarks: Bool
    public var arcBookmarks: Bool
    public var braveBookmarks: Bool
    public var edgeBookmarks: Bool
    public var browserHistoryEnabled: Bool
    public var browserHistoryKeyword: String
    /// "default" mixes history into normal results. "keyword" waits for `browserHistoryKeyword`.
    public var browserHistoryResultMode: String

    // Clipboard fast append.
    public var clipboardFastAppendEnabled: Bool
    public var clipboardFastAppendSeparator: String
    public var clipboardFastAppendPlaySound: Bool

    // Terminal.
    public var terminalPrefix: String
    public var terminalCustomScript: String

    // Universal Actions.
    public var uaShowRightArrow: Bool
    public var uaShowFunction: Bool
    public var uaShowControl: Bool
    public var uaShowCommand: Bool
    public var uaSortByUsage: Bool

    // System commands.
    public var systemKeywords: [String: String]
    public var systemConfirm: [String]
    public var systemDisabled: [String]
    public var ejectScope: String
    public var ejectAllEnabled: Bool
    public var ejectExclusions: [String]

    /// Where the launcher panel opens.
    public var launcherScreenPolicy: LauncherScreenPolicy
    /// Modifier that arms a double-tap. `.none` disables the gesture.
    public var doubleTapModifier: DoubleTapModifier
    public var doubleTapAction: DoubleTapAction
    /// Maximum gap between the two taps, in seconds.
    public var doubleTapThreshold: Double

    public static let defaultScope: [String] = [
        "/Applications/Xcode.app/Contents/Applications",
        "/Developer/Applications",
        "/Library/PreferencePanes",
        "/opt/homebrew/Cellar",
        "/System/Library/CoreServices/Applications",
        "/System/Library/PreferencePanes",
        "/usr/local/Cellar",
        "~/Library/Caches/Metadata",
        "~/Library/CloudStorage",
        "~/Library/Mobile Documents",
        "~/Library/PreferencePanes",
    ]

    public static let locations: [String] = [
        "International", "United States", "United Kingdom", "Australia", "Canada",
        "Germany", "France", "Japan", "China", "Hong Kong", "Taiwan", "Singapore",
        "India", "Brazil", "Spain", "Italy", "Netherlands", "Sweden", "Switzerland",
        "Ireland", "New Zealand", "South Korea",
    ]

    public init() {
        launchAtLogin = true
        hotkey = Hotkey(keyCode: 49, modifiers: Hotkey.command)
        location = "International"
        useDotCom = true
        systemSettingsEnabled = true
        extraFolders = false
        extraDocuments = false
        extraText = false
        extraImages = false
        extraArchives = false
        extraScripts = false
        searchAllFileTypes = false
        scopeApplications = true
        scopeHome = true
        scopePaths = Preferences.defaultScope
        includeSystemApps = true
        includeUserApps = true
        includePreferencePanes = true
        fallbackMode = "none"
        webSearches = WebSearch.defaults
        urlHistory = []
        themeID = "system"
        customThemes = []
        storeTypedQuery = true
        showLatestQuery = false
        topResultLatching = true
        selectionHotkeyMode = "leave"
        modifierControl = "web"
        modifierOption = "finder"
        modifierCommand = "reveal"
        syncFolder = ""
        snippetsEnabled = true
        clipboardEnabled = true
        clipboardLimit = 250
        calculatorEnabled = true
        dictionaryEnabled = true
        onePasswordEnabled = false
        largeTypeSize = 96
        largeTypeFont = "System"
        quickLookEnabled = true
        pasteDelayMs = 80
        terminalApp = "iTerm"
        fileSearchMax = 20
        autoUpdateCheck = "updates"
        recentQueries = []
        lastQueryDate = nil
        newsletterEmail = ""
        safariBookmarks = true
        chromeBookmarks = true
        fileBufferEnabled = true
        quickSearchEnabled = true
        fileOpenKeyword = "open"
        fileFindKeyword = "find"
        fileInsideKeyword = "in"
        fileTagsKeyword = "tags"
        hiddenFileTypes = []
        fileOpenEnabled = true
        fileFindEnabled = true
        fileInsideEnabled = true
        fileTagsEnabled = true
        bookmarkResultMode = "default"
        bookmarkOpenMode = "macos"
        bookmarkKeyword = "bm"
        fileOpenWithFinder = false
        clipboardIgnoreDuplicates = true
        clipboardClearOnQuit = false
        clipboardIgnoreUniversalText = false
        clipboardIgnoreUniversalFiles = false
        clipboardKeepText = true
        clipboardKeepImages = true
        clipboardKeepFiles = true
        clipboardRetention = "3 months"
        clipboardRetentionText = "3 months"
        clipboardRetentionImages = "3 months"
        clipboardRetentionFiles = "3 months"
        clipboardTextDays = Self.retentionDays(for: "3 months")
        clipboardImageDays = Self.retentionDays(for: "3 months")
        clipboardFileDays = Self.retentionDays(for: "3 months")
        clipboardViewerKeyword = "clipboard"
        clipboardClearKeyword = "clear"
        clipboardClearKeywordEnabled = true
        snippetKeyword = "snip"
        snippetShowKeywordInResult = true
        snippetMatching = "nameandkeyword"
        snippetWordBased = true
        snippetExpandPlaySound = true
        snippetExpandRestoreClipboard = true
        snippetIgnoreApps = []
        snippetExpandImmediately = false
        clipboardHotkey = Hotkey.clipboardDefault
        selectionHotkey = Hotkey.selectionDefault
        largeTypeBackgroundMode = "fit"
        largeTypeAutoHide = true
        largeTypeShowOnMouseScreen = false
        noPreviewTypes = []
        noPreviewPaths = []
        clipboardAutoPaste = true
        clipboardMaxSize = 262144
        clipboardIgnoreConcealed = true
        clipboardIgnoreAutoGenerated = true
        clipboardMoveToTopOnUse = true
        clipboardSnippetsAtTop = true
        clipboardSnippetsWhenSearching = true
        clipboardIgnoreApps = [
            "com.1password.1password",
            "com.agilebits.onepassword7",
            "com.apple.keychainaccess",
            "com.apple.Passwords",
            "com.apple.Passbook",
            "com.apple.SecurityAgent",
        ]
        fileOpenFoldersInFinder = false
        fileClearBufferAfterAction = false
        fileBufferTimeoutMinutes = 5
        fileCustomHomeFolder = "~"
        fileEscapePathForTerminal = false
        fileRunAppleScriptsInsteadOfOpening = false
        fileUseTypeIconsForExternal = false
        fileTouchFolders = false
        fileTouchAliases = false
        calculatorAdvanced = true
        calculatorUseGroupingSeparator = false
        dictionaryDefineEnabled = true
        dictionaryDefineKeyword = "define"
        dictionaryPasteOnAction = false
        dictionarySpellEnabled = true
        dictionarySpellKeyword = "spell"
        firefoxBookmarks = true
        arcBookmarks = true
        braveBookmarks = true
        edgeBookmarks = true
        browserHistoryEnabled = true
        browserHistoryKeyword = "history"
        browserHistoryResultMode = "keyword"
        clipboardFastAppendEnabled = false
        clipboardFastAppendSeparator = "newline"
        clipboardFastAppendPlaySound = true
        terminalPrefix = ">"
        terminalCustomScript = ""
        uaShowRightArrow = true
        uaShowFunction = true
        uaShowControl = false
        uaShowCommand = false
        uaSortByUsage = false
        systemKeywords = [:]
        systemConfirm = []
        systemDisabled = []
        ejectScope = "local"
        ejectAllEnabled = false
        ejectExclusions = []
        launcherScreenPolicy = .mouseScreen
        doubleTapModifier = .none
        doubleTapAction = .launcher
        doubleTapThreshold = 0.35
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, hotkey, location, useDotCom, systemSettingsEnabled
        case extraFolders, extraDocuments, extraText, extraImages, extraArchives, extraScripts
        case searchAllFileTypes, scopeApplications, scopeHome, scopePaths
        case includeSystemApps, includeUserApps, includePreferencePanes
        case fallbackMode, webSearches, urlHistory, themeID, customThemes
        case storeTypedQuery, showLatestQuery, topResultLatching
        case selectionHotkeyMode, modifierControl, modifierOption, modifierCommand
        case syncFolder, snippetsEnabled, clipboardEnabled, clipboardLimit
        case calculatorEnabled, dictionaryEnabled, onePasswordEnabled
        case largeTypeSize, largeTypeFont, quickLookEnabled, pasteDelayMs, terminalApp, fileSearchMax
        case autoUpdateCheck
        case recentQueries, lastQueryDate, newsletterEmail, safariBookmarks, chromeBookmarks
        case fileBufferEnabled
        case quickSearchEnabled, fileOpenKeyword, fileFindKeyword, fileInsideKeyword
        case fileTagsKeyword, hiddenFileTypes, fileOpenEnabled, fileFindEnabled
        case fileInsideEnabled, fileTagsEnabled, bookmarkResultMode, bookmarkOpenMode, bookmarkKeyword
        case fileOpenWithFinder, clipboardIgnoreDuplicates, clipboardClearOnQuit
        case clipboardIgnoreUniversalText, clipboardIgnoreUniversalFiles
        case clipboardKeepText, clipboardKeepImages, clipboardKeepFiles, clipboardRetention
        case clipboardRetentionText, clipboardRetentionImages, clipboardRetentionFiles
        case clipboardTextDays, clipboardImageDays, clipboardFileDays
        case clipboardViewerKeyword, clipboardClearKeyword, clipboardClearKeywordEnabled
        case snippetKeyword, snippetShowKeywordInResult, snippetMatching, snippetWordBased
        case snippetExpandPlaySound, snippetExpandRestoreClipboard
        case snippetIgnoreApps, snippetExpandImmediately
        case clipboardHotkey, selectionHotkey
        case largeTypeBackgroundMode, largeTypeAutoHide, largeTypeShowOnMouseScreen
        case noPreviewTypes, noPreviewPaths
        case systemKeywords, systemConfirm, systemDisabled, ejectScope, ejectAllEnabled, ejectExclusions
        case launcherScreenPolicy, doubleTapModifier, doubleTapAction, doubleTapThreshold
        case dictionaryDefineEnabled, dictionaryDefineKeyword, dictionaryPasteOnAction
        case terminalPrefix, terminalCustomScript
        case uaShowRightArrow, uaShowFunction, uaShowControl, uaShowCommand, uaSortByUsage
        case clipboardAutoPaste, clipboardMaxSize
        case clipboardIgnoreConcealed, clipboardIgnoreAutoGenerated
        case clipboardMoveToTopOnUse, clipboardSnippetsAtTop, clipboardSnippetsWhenSearching
        case clipboardIgnoreApps
        case fileOpenFoldersInFinder
        case fileClearBufferAfterAction, fileBufferTimeoutMinutes, fileCustomHomeFolder
        case fileEscapePathForTerminal, fileRunAppleScriptsInsteadOfOpening
        case fileUseTypeIconsForExternal, fileTouchFolders, fileTouchAliases
        case calculatorAdvanced, calculatorUseGroupingSeparator
        case dictionarySpellEnabled, dictionarySpellKeyword
        case firefoxBookmarks, arcBookmarks, braveBookmarks, edgeBookmarks
        case browserHistoryEnabled, browserHistoryKeyword, browserHistoryResultMode
        case clipboardFastAppendEnabled, clipboardFastAppendSeparator, clipboardFastAppendPlaySound
    }

    /// Decodes older saved state: every key is optional and falls back to the
    /// current default, so adding a preference never wipes existing settings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decode(T.self, forKey: key)) ?? fallback
        }
        launchAtLogin = value(.launchAtLogin, d.launchAtLogin)
        hotkey = value(.hotkey, d.hotkey)
        location = value(.location, d.location)
        useDotCom = value(.useDotCom, d.useDotCom)
        systemSettingsEnabled = value(.systemSettingsEnabled, d.systemSettingsEnabled)
        extraFolders = value(.extraFolders, d.extraFolders)
        extraDocuments = value(.extraDocuments, d.extraDocuments)
        extraText = value(.extraText, d.extraText)
        extraImages = value(.extraImages, d.extraImages)
        extraArchives = value(.extraArchives, d.extraArchives)
        extraScripts = value(.extraScripts, d.extraScripts)
        searchAllFileTypes = value(.searchAllFileTypes, d.searchAllFileTypes)
        scopeApplications = value(.scopeApplications, d.scopeApplications)
        scopeHome = value(.scopeHome, d.scopeHome)
        scopePaths = value(.scopePaths, d.scopePaths)
        includeSystemApps = value(.includeSystemApps, d.includeSystemApps)
        includeUserApps = value(.includeUserApps, d.includeUserApps)
        includePreferencePanes = value(.includePreferencePanes, d.includePreferencePanes)
        fallbackMode = value(.fallbackMode, d.fallbackMode)
        webSearches = value(.webSearches, d.webSearches)
        urlHistory = value(.urlHistory, d.urlHistory)
        themeID = value(.themeID, d.themeID)
        customThemes = value(.customThemes, d.customThemes)
        storeTypedQuery = value(.storeTypedQuery, d.storeTypedQuery)
        showLatestQuery = value(.showLatestQuery, d.showLatestQuery)
        topResultLatching = value(.topResultLatching, d.topResultLatching)
        selectionHotkeyMode = value(.selectionHotkeyMode, d.selectionHotkeyMode)
        modifierControl = value(.modifierControl, d.modifierControl)
        modifierOption = value(.modifierOption, d.modifierOption)
        modifierCommand = value(.modifierCommand, d.modifierCommand)
        syncFolder = value(.syncFolder, d.syncFolder)
        snippetsEnabled = value(.snippetsEnabled, d.snippetsEnabled)
        clipboardEnabled = value(.clipboardEnabled, d.clipboardEnabled)
        clipboardLimit = value(.clipboardLimit, d.clipboardLimit)
        calculatorEnabled = value(.calculatorEnabled, d.calculatorEnabled)
        dictionaryEnabled = value(.dictionaryEnabled, d.dictionaryEnabled)
        onePasswordEnabled = value(.onePasswordEnabled, d.onePasswordEnabled)
        largeTypeSize = value(.largeTypeSize, d.largeTypeSize)
        largeTypeFont = value(.largeTypeFont, d.largeTypeFont)
        quickLookEnabled = value(.quickLookEnabled, d.quickLookEnabled)
        pasteDelayMs = value(.pasteDelayMs, d.pasteDelayMs)
        terminalApp = value(.terminalApp, d.terminalApp)
        fileSearchMax = value(.fileSearchMax, d.fileSearchMax)
        autoUpdateCheck = value(.autoUpdateCheck, d.autoUpdateCheck)
        recentQueries = value(.recentQueries, d.recentQueries)
        lastQueryDate = value(.lastQueryDate, d.lastQueryDate)
        newsletterEmail = value(.newsletterEmail, d.newsletterEmail)
        safariBookmarks = value(.safariBookmarks, d.safariBookmarks)
        chromeBookmarks = value(.chromeBookmarks, d.chromeBookmarks)
        fileBufferEnabled = value(.fileBufferEnabled, d.fileBufferEnabled)
        quickSearchEnabled = value(.quickSearchEnabled, d.quickSearchEnabled)
        fileOpenKeyword = value(.fileOpenKeyword, d.fileOpenKeyword)
        fileFindKeyword = value(.fileFindKeyword, d.fileFindKeyword)
        fileInsideKeyword = value(.fileInsideKeyword, d.fileInsideKeyword)
        fileTagsKeyword = value(.fileTagsKeyword, d.fileTagsKeyword)
        hiddenFileTypes = value(.hiddenFileTypes, d.hiddenFileTypes)
        fileOpenEnabled = value(.fileOpenEnabled, d.fileOpenEnabled)
        fileFindEnabled = value(.fileFindEnabled, d.fileFindEnabled)
        fileInsideEnabled = value(.fileInsideEnabled, d.fileInsideEnabled)
        fileTagsEnabled = value(.fileTagsEnabled, d.fileTagsEnabled)
        bookmarkResultMode = value(.bookmarkResultMode, d.bookmarkResultMode)
        bookmarkOpenMode = value(.bookmarkOpenMode, d.bookmarkOpenMode)
        bookmarkKeyword = value(.bookmarkKeyword, d.bookmarkKeyword)
        fileOpenWithFinder = value(.fileOpenWithFinder, d.fileOpenWithFinder)
        clipboardIgnoreDuplicates = value(.clipboardIgnoreDuplicates, d.clipboardIgnoreDuplicates)
        clipboardClearOnQuit = value(.clipboardClearOnQuit, d.clipboardClearOnQuit)
        clipboardIgnoreUniversalText = value(.clipboardIgnoreUniversalText, d.clipboardIgnoreUniversalText)
        clipboardIgnoreUniversalFiles = value(.clipboardIgnoreUniversalFiles, d.clipboardIgnoreUniversalFiles)
        clipboardKeepText = value(.clipboardKeepText, d.clipboardKeepText)
        clipboardKeepImages = value(.clipboardKeepImages, d.clipboardKeepImages)
        clipboardKeepFiles = value(.clipboardKeepFiles, d.clipboardKeepFiles)
        clipboardRetention = value(.clipboardRetention, d.clipboardRetention)
        clipboardRetentionText = value(.clipboardRetentionText, d.clipboardRetentionText)
        clipboardRetentionImages = value(.clipboardRetentionImages, d.clipboardRetentionImages)
        clipboardRetentionFiles = value(.clipboardRetentionFiles, d.clipboardRetentionFiles)
        clipboardTextDays = value(.clipboardTextDays, Self.retentionDays(for: clipboardRetentionText))
        clipboardImageDays = value(.clipboardImageDays, Self.retentionDays(for: clipboardRetentionImages))
        clipboardFileDays = value(.clipboardFileDays, Self.retentionDays(for: clipboardRetentionFiles))
        clipboardViewerKeyword = value(.clipboardViewerKeyword, d.clipboardViewerKeyword)
        clipboardClearKeyword = value(.clipboardClearKeyword, d.clipboardClearKeyword)
        clipboardClearKeywordEnabled = value(.clipboardClearKeywordEnabled, d.clipboardClearKeywordEnabled)
        snippetKeyword = value(.snippetKeyword, d.snippetKeyword)
        snippetShowKeywordInResult = value(.snippetShowKeywordInResult, d.snippetShowKeywordInResult)
        snippetMatching = value(.snippetMatching, d.snippetMatching)
        snippetWordBased = value(.snippetWordBased, d.snippetWordBased)
        snippetExpandPlaySound = value(.snippetExpandPlaySound, d.snippetExpandPlaySound)
        snippetExpandRestoreClipboard = value(.snippetExpandRestoreClipboard, d.snippetExpandRestoreClipboard)
        snippetIgnoreApps = value(.snippetIgnoreApps, d.snippetIgnoreApps)
        snippetExpandImmediately = value(.snippetExpandImmediately, d.snippetExpandImmediately)
        clipboardHotkey = value(.clipboardHotkey, d.clipboardHotkey)
        selectionHotkey = value(.selectionHotkey, d.selectionHotkey)
        largeTypeBackgroundMode = value(.largeTypeBackgroundMode, d.largeTypeBackgroundMode)
        largeTypeAutoHide = value(.largeTypeAutoHide, d.largeTypeAutoHide)
        largeTypeShowOnMouseScreen = value(.largeTypeShowOnMouseScreen, d.largeTypeShowOnMouseScreen)
        noPreviewTypes = value(.noPreviewTypes, d.noPreviewTypes)
        noPreviewPaths = value(.noPreviewPaths, d.noPreviewPaths)
        clipboardAutoPaste = value(.clipboardAutoPaste, d.clipboardAutoPaste)
        clipboardMaxSize = value(.clipboardMaxSize, d.clipboardMaxSize)
        clipboardIgnoreConcealed = value(.clipboardIgnoreConcealed, d.clipboardIgnoreConcealed)
        clipboardIgnoreAutoGenerated = value(.clipboardIgnoreAutoGenerated, d.clipboardIgnoreAutoGenerated)
        clipboardMoveToTopOnUse = value(.clipboardMoveToTopOnUse, d.clipboardMoveToTopOnUse)
        clipboardSnippetsAtTop = value(.clipboardSnippetsAtTop, d.clipboardSnippetsAtTop)
        clipboardSnippetsWhenSearching = value(.clipboardSnippetsWhenSearching, d.clipboardSnippetsWhenSearching)
        clipboardIgnoreApps = value(.clipboardIgnoreApps, d.clipboardIgnoreApps)
        fileOpenFoldersInFinder = value(.fileOpenFoldersInFinder, d.fileOpenFoldersInFinder)
        fileClearBufferAfterAction = value(.fileClearBufferAfterAction, d.fileClearBufferAfterAction)
        fileBufferTimeoutMinutes = value(.fileBufferTimeoutMinutes, d.fileBufferTimeoutMinutes)
        fileCustomHomeFolder = value(.fileCustomHomeFolder, d.fileCustomHomeFolder)
        fileEscapePathForTerminal = value(.fileEscapePathForTerminal, d.fileEscapePathForTerminal)
        fileRunAppleScriptsInsteadOfOpening = value(.fileRunAppleScriptsInsteadOfOpening, d.fileRunAppleScriptsInsteadOfOpening)
        fileUseTypeIconsForExternal = value(.fileUseTypeIconsForExternal, d.fileUseTypeIconsForExternal)
        fileTouchFolders = value(.fileTouchFolders, d.fileTouchFolders)
        fileTouchAliases = value(.fileTouchAliases, d.fileTouchAliases)
        calculatorAdvanced = value(.calculatorAdvanced, d.calculatorAdvanced)
        calculatorUseGroupingSeparator = value(.calculatorUseGroupingSeparator, d.calculatorUseGroupingSeparator)
        dictionaryDefineEnabled = value(.dictionaryDefineEnabled, d.dictionaryDefineEnabled)
        dictionaryDefineKeyword = value(.dictionaryDefineKeyword, d.dictionaryDefineKeyword)
        dictionaryPasteOnAction = value(.dictionaryPasteOnAction, d.dictionaryPasteOnAction)
        dictionarySpellEnabled = value(.dictionarySpellEnabled, d.dictionarySpellEnabled)
        dictionarySpellKeyword = value(.dictionarySpellKeyword, d.dictionarySpellKeyword)
        firefoxBookmarks = value(.firefoxBookmarks, d.firefoxBookmarks)
        arcBookmarks = value(.arcBookmarks, d.arcBookmarks)
        braveBookmarks = value(.braveBookmarks, d.braveBookmarks)
        edgeBookmarks = value(.edgeBookmarks, d.edgeBookmarks)
        browserHistoryEnabled = value(.browserHistoryEnabled, d.browserHistoryEnabled)
        browserHistoryKeyword = value(.browserHistoryKeyword, d.browserHistoryKeyword)
        browserHistoryResultMode = value(.browserHistoryResultMode, d.browserHistoryResultMode)
        clipboardFastAppendEnabled = value(.clipboardFastAppendEnabled, d.clipboardFastAppendEnabled)
        clipboardFastAppendSeparator = value(.clipboardFastAppendSeparator, d.clipboardFastAppendSeparator)
        clipboardFastAppendPlaySound = value(.clipboardFastAppendPlaySound, d.clipboardFastAppendPlaySound)
        terminalPrefix = value(.terminalPrefix, d.terminalPrefix)
        terminalCustomScript = value(.terminalCustomScript, d.terminalCustomScript)
        uaShowRightArrow = value(.uaShowRightArrow, d.uaShowRightArrow)
        uaShowFunction = value(.uaShowFunction, d.uaShowFunction)
        uaShowControl = value(.uaShowControl, d.uaShowControl)
        uaShowCommand = value(.uaShowCommand, d.uaShowCommand)
        uaSortByUsage = value(.uaSortByUsage, d.uaSortByUsage)
        systemKeywords = value(.systemKeywords, d.systemKeywords)
        systemConfirm = value(.systemConfirm, d.systemConfirm)
        systemDisabled = value(.systemDisabled, d.systemDisabled)
        ejectScope = value(.ejectScope, d.ejectScope)
        ejectAllEnabled = value(.ejectAllEnabled, d.ejectAllEnabled)
        ejectExclusions = value(.ejectExclusions, d.ejectExclusions)
        launcherScreenPolicy = value(.launcherScreenPolicy, d.launcherScreenPolicy)
        doubleTapModifier = value(.doubleTapModifier, d.doubleTapModifier)
        doubleTapAction = value(.doubleTapAction, d.doubleTapAction)
        doubleTapThreshold = value(.doubleTapThreshold, d.doubleTapThreshold)
    }

    public var googleHost: String {
        if useDotCom { return "www.google.com" }
        switch location {
        case "United Kingdom": return "www.google.co.uk"
        case "Australia": return "www.google.com.au"
        case "Canada": return "www.google.ca"
        case "Germany": return "www.google.de"
        case "France": return "www.google.fr"
        case "Japan": return "www.google.co.jp"
        case "Hong Kong": return "www.google.com.hk"
        case "Taiwan": return "www.google.com.tw"
        case "India": return "www.google.co.in"
        case "Brazil": return "www.google.com.br"
        case "Spain": return "www.google.es"
        case "Italy": return "www.google.it"
        case "Netherlands": return "www.google.nl"
        case "Sweden": return "www.google.se"
        case "Switzerland": return "www.google.ch"
        case "Ireland": return "www.google.ie"
        case "New Zealand": return "www.google.co.nz"
        case "South Korea": return "www.google.co.kr"
        default: return "www.google.com"
        }
    }

    public var amazonHost: String {
        switch location {
        case "United Kingdom", "Ireland": return "www.amazon.co.uk"
        case "Germany", "Austria": return "www.amazon.de"
        case "France": return "www.amazon.fr"
        case "Japan": return "www.amazon.co.jp"
        case "Canada": return "www.amazon.ca"
        case "Australia": return "www.amazon.com.au"
        case "Italy": return "www.amazon.it"
        case "Spain": return "www.amazon.es"
        case "Netherlands": return "www.amazon.nl"
        case "Sweden": return "www.amazon.se"
        case "Brazil": return "www.amazon.com.br"
        case "India": return "www.amazon.in"
        case "China": return "www.amazon.cn"
        default: return "www.amazon.com"
        }
    }

    /// Days for a clipboard retention label. Unknown labels use 90 days, matching "3 months".
    public static func retentionDays(for label: String) -> Int {
        guard let seconds = ClipboardRetention.interval(for: label) else { return 90 }
        return max(1, Int((seconds / 86_400).rounded()))
    }

    public func resolvedURL(for search: WebSearch, query: String) -> String {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        return search.urlTemplate
            .replacingOccurrences(of: "{query}", with: encoded)
            .replacingOccurrences(of: "{google}", with: googleHost)
            .replacingOccurrences(of: "{amazon}", with: amazonHost)
    }
}

public struct WorkflowAction: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case openURL
        case openApp
        case shell
        case copy
        case largeType
        case appleScript
        case terminal
    }

    public var id: UUID
    public var kind: Kind
    public var value: String

    public init(id: UUID = UUID(), kind: Kind, value: String) {
        self.id = id
        self.kind = kind
        self.value = value
    }
}

public struct Snippet: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var keyword: String
    public var text: String
    public var autoExpand: Bool
    public var collection: String
    /// Original RTF flavor. Missing on snippets saved before rich text.
    public var rtf: Data?

    public init(id: UUID = UUID(), name: String, keyword: String, text: String, autoExpand: Bool = true, collection: String = "", rtf: Data? = nil) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.text = text
        self.autoExpand = autoExpand
        self.collection = collection
        self.rtf = rtf
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, keyword, text, autoExpand, collection, rtf
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        keyword = try container.decode(String.self, forKey: .keyword)
        text = try container.decode(String.self, forKey: .text)
        autoExpand = try container.decodeIfPresent(Bool.self, forKey: .autoExpand) ?? true
        collection = try container.decodeIfPresent(String.self, forKey: .collection) ?? ""
        rtf = try container.decodeIfPresent(Data.self, forKey: .rtf)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(keyword, forKey: .keyword)
        try container.encode(text, forKey: .text)
        try container.encode(autoExpand, forKey: .autoExpand)
        try container.encode(collection, forKey: .collection)
        try container.encodeIfPresent(rtf, forKey: .rtf)
    }
}

public enum ClipKind: String, Codable, Equatable, Sendable {
    case text
    case image
    case file
}

public struct ClipItem: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var text: String
    public var date: Date
    /// "text", "image" or "file"; older saved clips have nil and are treated as text.
    public var kind: String?
    public var imageFile: String?
    public var filePaths: [String]?
    /// Original HTML flavor, restored when the clip is pasted.
    public var html: Data?
    /// Original RTF flavor, restored when the clip is pasted.
    public var rtf: Data?
    /// "png" or "tiff". Absent clips were saved as PNG.
    public var imageType: String?
    /// Bundle path of the app that owned the pasteboard when this clip was copied.
    public var sourcePath: String?
    public var sourceName: String?
    /// Text recognized from an image clip. Empty for clips saved before OCR.
    public var ocrText: String

    public init(id: UUID = UUID(), text: String, date: Date, kind: String? = nil, imageFile: String? = nil, filePaths: [String]? = nil, html: Data? = nil, rtf: Data? = nil, imageType: String? = nil, sourcePath: String? = nil, sourceName: String? = nil, ocrText: String = "") {
        self.id = id
        self.text = text
        self.date = date
        self.kind = kind
        self.imageFile = imageFile
        self.filePaths = filePaths
        self.html = html
        self.rtf = rtf
        self.imageType = imageType
        self.sourcePath = sourcePath
        self.sourceName = sourceName
        self.ocrText = ocrText
    }

    private enum CodingKeys: String, CodingKey {
        case id, text, date, kind, imageFile, filePaths, html, rtf, imageType, sourcePath, sourceName, ocrText
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decode(String.self, forKey: .text)
        date = try container.decode(Date.self, forKey: .date)
        kind = try container.decodeIfPresent(String.self, forKey: .kind)
        imageFile = try container.decodeIfPresent(String.self, forKey: .imageFile)
        filePaths = try container.decodeIfPresent([String].self, forKey: .filePaths)
        html = try container.decodeIfPresent(Data.self, forKey: .html)
        rtf = try container.decodeIfPresent(Data.self, forKey: .rtf)
        imageType = try container.decodeIfPresent(String.self, forKey: .imageType)
        sourcePath = try container.decodeIfPresent(String.self, forKey: .sourcePath)
        sourceName = try container.decodeIfPresent(String.self, forKey: .sourceName)
        ocrText = try container.decodeIfPresent(String.self, forKey: .ocrText) ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(text, forKey: .text)
        try container.encode(date, forKey: .date)
        try container.encodeIfPresent(kind, forKey: .kind)
        try container.encodeIfPresent(imageFile, forKey: .imageFile)
        try container.encodeIfPresent(filePaths, forKey: .filePaths)
        try container.encodeIfPresent(html, forKey: .html)
        try container.encodeIfPresent(rtf, forKey: .rtf)
        try container.encodeIfPresent(imageType, forKey: .imageType)
        try container.encodeIfPresent(sourcePath, forKey: .sourcePath)
        try container.encodeIfPresent(sourceName, forKey: .sourceName)
        if !ocrText.isEmpty {
            try container.encode(ocrText, forKey: .ocrText)
        }
    }
}

public struct UsageEvent: Codable, Equatable, Sendable {
    public var date: Date
    public var category: String

    public init(date: Date, category: String) {
        self.date = date
        self.category = category
    }

    public static let categories = ["general", "expansion", "clipboard", "navigation", "action", "hotkeys"]
}

public struct AppRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var path: String
    /// Extra match keys: CFBundleName, English name, pinyin, camel initials.
    public var aliases: [String]

    public init(id: String, name: String, path: String, aliases: [String] = []) {
        self.id = id
        self.name = name
        self.path = path
        self.aliases = aliases
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        path = try container.decode(String.self, forKey: .path)
        aliases = try container.decodeIfPresent([String].self, forKey: .aliases) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, path, aliases
    }
}

public struct SettingRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var url: String

    public init(id: String, name: String, url: String) {
        self.id = id
        self.name = name
        self.url = url
    }
}

/// A browser bookmark or history visit supplied by the app.
public struct BookmarkRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var url: String
    public var source: String
    public var lastVisited: Date?

    public init(id: String, title: String, url: String, source: String, lastVisited: Date? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.source = source
        self.lastVisited = lastVisited
    }
}

public struct LinkRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var url: String
    public var source: String

    public init(id: String, title: String, url: String, source: String) {
        self.id = id
        self.title = title
        self.url = url
        self.source = source
    }
}

public struct SelectionStat: Codable, Equatable, Sendable {
    public var count: Int
    public var lastSelected: Date

    public init(count: Int, lastSelected: Date) {
        self.count = count
        self.lastSelected = lastSelected
    }
}

public struct SearchResult: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var icon: String
    public var kind: String
    public var payload: String
    public var category: String
    public var score: Double
    /// Match quality. Lower is better: exact, prefix, word prefix, substring, fuzzy.
    public var tier: Int
    /// Small icon drawn at the top-right of a launcher row. Empty hides it.
    public var badge: String
    public var badgeName: String
    /// When true, ranking ignores latching, per-query weights and selection frecency.
    public var skipsKnowledge: Bool

    public init(id: String, title: String, subtitle: String, icon: String, kind: String, payload: String, category: String, score: Double, tier: Int = 0, badge: String = "", badgeName: String = "", skipsKnowledge: Bool = false) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.kind = kind
        self.payload = payload
        self.category = category
        self.score = score
        self.tier = tier
        self.badge = badge
        self.badgeName = badgeName
        self.skipsKnowledge = skipsKnowledge
    }
}

public struct SearchContext: Sendable {
    public var preferences: Preferences
    public var workflows: [Workflow]
    public var snippets: [Snippet]
    public var apps: [AppRecord]
    public var places: [AppRecord]
    public var settings: [SettingRecord]
    public var links: [LinkRecord]
    public var clips: [ClipItem]
    /// Files a Spotlight file search found for the current query.
    public var files: [FileHit]
    public var definition: String?
    public var opItems: [AppRecord]
    public var knowledge: [String: String]
    public var selections: [String: SelectionStat]
    /// Per-query selection stats. The outer key is the folded query.
    public var queryWeights: [String: [String: SelectionStat]]
    public var spellSuggestions: [String]
    public var browserHistory: [BookmarkRecord]
    public var now: Date
    public var forcedResults: [SearchResult]?
    /// Prepared match keys. Search refreshes a copy against the records above, so
    /// a stale or missing index costs a rebuild but never changes results.
    public var index: SearchIndex?
    /// Alfred-style Clipboard History Viewer. The raw query is a filter over
    /// clips, not a launcher search, so paths and keywords stay inside history.
    public var clipboardViewerMode: Bool = false

    public init(
        preferences: Preferences = Preferences(),
        workflows: [Workflow] = [],
        snippets: [Snippet] = [],
        apps: [AppRecord] = [],
        places: [AppRecord] = [],
        settings: [SettingRecord] = [],
        links: [LinkRecord] = [],
        clips: [ClipItem] = [],
        files: [FileHit] = [],
        definition: String? = nil,
        opItems: [AppRecord] = [],
        knowledge: [String: String] = [:],
        selections: [String: SelectionStat] = [:],
        queryWeights: [String: [String: SelectionStat]] = [:],
        spellSuggestions: [String] = [],
        browserHistory: [BookmarkRecord] = [],
        now: Date = Date(),
        forcedResults: [SearchResult]? = nil,
        index: SearchIndex? = nil,
        clipboardViewerMode: Bool = false
    ) {
        self.preferences = preferences
        self.workflows = workflows
        self.snippets = snippets
        self.apps = apps
        self.places = places
        self.settings = settings
        self.links = links
        self.clips = clips
        self.files = files
        self.definition = definition
        self.opItems = opItems
        self.knowledge = knowledge
        self.selections = selections
        self.queryWeights = queryWeights
        self.spellSuggestions = spellSuggestions
        self.browserHistory = browserHistory
        self.now = now
        self.forcedResults = forcedResults
        self.index = index
        self.clipboardViewerMode = clipboardViewerMode
    }
}

public enum UsageMath {
    public static func counts(events: [UsageEvent], days: Int, now: Date = Date()) -> (days: [Date], series: [String: [Int]], total: Int, average: Double, since: Date?) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        var dayStarts: [Date] = []
        for offset in stride(from: days - 1, through: 0, by: -1) {
            dayStarts.append(calendar.date(byAdding: .day, value: -offset, to: startOfToday) ?? startOfToday)
        }
        var series: [String: [Int]] = [:]
        for category in UsageEvent.categories {
            series[category] = Array(repeating: 0, count: days)
        }
        var total = 0
        var earliest: Date?
        for event in events {
            if earliest == nil || event.date < earliest! { earliest = event.date }
            guard let day = calendar.dateInterval(of: .day, for: event.date)?.start else { continue }
            guard let index = dayStarts.firstIndex(of: day) else { continue }
            total += 1
            var bucket = series[event.category] ?? Array(repeating: 0, count: days)
            if bucket.count != days { bucket = Array(repeating: 0, count: days) }
            bucket[index] += 1
            series[event.category] = bucket
        }
        let span = max(1, days)
        return (dayStarts, series, total, Double(total) / Double(span), earliest)
    }
}

public func fillTemplate(_ template: String, query: String) -> String {
    template.replacingOccurrences(of: "{query}", with: query)
}
