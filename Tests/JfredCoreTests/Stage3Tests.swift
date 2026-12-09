import Foundation
import Testing
@testable import JfredCore

struct Stage3Tests {
    @Test func stage3PreferencesDecodeMissingKeys() throws {
        let decoded = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(decoded.clipboardHotkey == Hotkey.clipboardDefault)
        #expect(decoded.clipboardHotkey.keyCode == 8)
        #expect(decoded.clipboardHotkey.modifiers == Hotkey.command | Hotkey.option)
        #expect(decoded.selectionHotkey == Hotkey.selectionDefault)
        #expect(decoded.selectionHotkey.keyCode == 42)
        #expect(decoded.selectionHotkey.modifiers == Hotkey.command | Hotkey.option)
        #expect(decoded.snippetIgnoreApps == [])
        #expect(decoded.snippetExpandImmediately == false)
        #expect(decoded.snippetWordBased == true)
    }

    @Test func stage3PreferencesRoundTrip() throws {
        var prefs = Preferences()
        prefs.clipboardHotkey = Hotkey(keyCode: 9, modifiers: Hotkey.control)
        prefs.selectionHotkey = Hotkey(keyCode: 1, modifiers: Hotkey.option | Hotkey.shift)
        prefs.snippetIgnoreApps = ["com.apple.Terminal", "Notes"]
        prefs.snippetExpandImmediately = true
        let decoded = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(prefs))
        #expect(decoded.clipboardHotkey == prefs.clipboardHotkey)
        #expect(decoded.selectionHotkey == prefs.selectionHotkey)
        #expect(decoded.snippetIgnoreApps == ["com.apple.Terminal", "Notes"])
        #expect(decoded.snippetExpandImmediately == true)
    }

    @Test func snippetAppExclusionMatchesBundleOrName() {
        let rules = ["com.apple.Terminal", "Notes"]
        #expect(SnippetMatching.appExcluded(bundleIdentifier: "com.apple.Terminal", localizedName: "Terminal", rules: rules))
        #expect(SnippetMatching.appExcluded(bundleIdentifier: "com.apple.Notes", localizedName: "notes", rules: rules))
        #expect(!SnippetMatching.appExcluded(bundleIdentifier: "com.apple.TextEdit", localizedName: "TextEdit", rules: rules))
        #expect(!SnippetMatching.appExcluded(bundleIdentifier: "com.apple.Terminal", localizedName: "Terminal", rules: []))
    }

    @Test func snippetImmediateMatchDropsKeywordOnly() {
        let table = ["addr": "1 Infinite Loop", "sig": "Thanks"]
        let immediate = SnippetMatching.expansion(buffer: "hello addr", table: table, wordBased: true, expandImmediately: true)
        #expect(immediate?.keyword == "addr")
        #expect(immediate?.replacement == "1 Infinite Loop")
        #expect(immediate?.deletes == 4)
        let glued = SnippetMatching.expansion(buffer: "helloaddr", table: table, wordBased: true, expandImmediately: true)
        #expect(glued == nil)
        let waiting = SnippetMatching.expansion(buffer: "hello addr", table: table, wordBased: true, expandImmediately: false)
        #expect(waiting == nil)
        let delimited = SnippetMatching.expansion(buffer: "hello addr ", table: table, wordBased: true, expandImmediately: false)
        #expect(delimited?.deletes == 5)
        #expect(delimited?.keyword == "addr")
    }
}
