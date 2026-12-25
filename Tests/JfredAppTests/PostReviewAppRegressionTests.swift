import AppKit
import Darwin
import Foundation
import Testing
@testable import Jfred
@testable import JfredCore

@MainActor
struct PostReviewAppRegressionTests {
    @Test func iconCacheBucketsKeepTheLegacyFortyPointKey() {
        #expect(IconCache.bucketSide(1) == 40)
        #expect(IconCache.bucketSide(40) == 40)
        #expect(IconCache.bucketSide(41) == 64)
        #expect(IconCache.bucketSide(64) == 64)
        #expect(IconCache.bucketSide(65) == 96)
        #expect(IconCache.bucketSide(96) == 96)
        #expect(IconCache.bucketSide(97) == 192)
        #expect(IconCache.bucketSide(400) == 192)

        let artwork = IconCache.Request(path: "/tmp/a.png", style: .artwork)
        #expect(artwork.key == "image:/tmp/a.png")
        #expect(artwork.pointSide == 40)
        #expect(IconCache.Request(path: "/tmp/a.png", style: .artwork, pointSide: 40).key == "image:/tmp/a.png")
        #expect(IconCache.Request(path: "/tmp/a.png", style: .artwork, pointSide: 64).key == "image:/tmp/a.png@64")
        #expect(IconCache.Request(path: "/tmp/a.png", style: .file, pointSide: 96).key == "/tmp/a.png@96")
        #expect(IconCache.Request(path: "png", style: .fileType, pointSide: 192).key == "filetype:png@192")
        #expect(IconCache.Request(path: "/tmp/a.png", style: .preview, pointSide: 64).key == "preview:/tmp/a.png@64")
    }

    @Test func expandRichTextFillsTokensAndKeepsBold() throws {
        let source = NSMutableAttributedString(string: "Hi {date:yyyy-MM-dd} {clipboard}{cursor}!")
        let bold = NSFont.boldSystemFont(ofSize: 14)
        source.addAttribute(.font, value: bold, range: NSRange(location: 0, length: source.length))
        let rtf = try #require(source.rtf(from: NSRange(location: 0, length: source.length), documentAttributes: [:]))
        let now = Date(timeIntervalSince1970: 1_772_600_767)
        let expanded = try #require(ClipboardBoard.expandRichText(
            rtf: rtf,
            now: now,
            clipboard: "CLIP",
            locale: Locale(identifier: "en_US_POSIX"),
            timeZone: TimeZone(identifier: "UTC")!
        ))
        #expect(expanded.plainText == "Hi 2026-03-04 CLIP!")
        #expect(expanded.cursorOffset == 1)
        #expect(!expanded.plainText.contains("{cursor}"))
        #expect(!expanded.plainText.contains("{clipboard}"))
        #expect(!expanded.plainText.contains("{date:"))
        let roundTrip = try #require(NSAttributedString(rtf: expanded.rtf, documentAttributes: nil))
        #expect(roundTrip.string == "Hi 2026-03-04 CLIP!")
        let font = roundTrip.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
        #expect(font?.fontDescriptor.symbolicTraits.contains(.bold) == true)
    }

    @Test func scanKeepsHiddenSymlinksAndDedupesTheTarget() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("jfred-scan-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let target = root.appendingPathComponent("Real/Foo.app")
        try fm.createDirectory(at: target.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let apps = root.appendingPathComponent("Apps")
        try fm.createDirectory(at: apps, withIntermediateDirectories: true)
        let link = apps.appendingPathComponent("Foo.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(link.path.withCString { lchflags($0, UInt32(UF_HIDDEN)) } == 0)
        #expect(try link.resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
        #expect(try target.resourceValues(forKeys: [.isHiddenKey]).isHidden != true)

        let secret = apps.appendingPathComponent("Secret.app")
        try fm.createDirectory(at: secret.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        #expect(secret.path.withCString { chflags($0, UInt32(UF_HIDDEN)) } == 0)

        let hiddenDir = apps.appendingPathComponent("Private")
        try fm.createDirectory(at: hiddenDir.appendingPathComponent("Nested.app/Contents"), withIntermediateDirectories: true)
        #expect(hiddenDir.path.withCString { chflags($0, UInt32(UF_HIDDEN)) } == 0)
        try fm.createDirectory(at: apps.appendingPathComponent(".Dot.app/Contents"), withIntermediateDirectories: true)

        let found = AppIndexer.scan(root: apps.path, maxDepth: 4).map(\.path)
        #expect(found.contains(target.path))
        #expect(!found.contains { $0.contains("Secret.app") })
        #expect(!found.contains { $0.contains("Nested.app") })
        #expect(!found.contains { $0.contains(".Dot.app") })

        var preferences = Preferences()
        preferences.includeSystemApps = false
        preferences.scopeApplications = false
        preferences.includeUserApps = false
        preferences.includePreferencePanes = false
        preferences.scopePaths = [apps.path, target.deletingLastPathComponent().path]
        let indexed = AppIndexer.applications(preferences: preferences).filter { $0.path == target.path }
        #expect(indexed.count == 1)
    }

    @Test func screenSharingAliasesIncludeVNCAndLoctableKeywords() throws {
        let bundle = try makeScreenSharingFixture()
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        let aliases = AppIndexer.bundleAliases(for: bundle, displayName: "屏幕共享")
        #expect(aliases.contains { $0.caseInsensitiveCompare("VNC") == .orderedSame })
        #expect(aliases.contains("Remote Desktop"))
        #expect(aliases.contains("Screen Sharing"))
        if Locale.preferredLanguages.contains(where: { $0.hasPrefix("zh") }) {
            #expect(aliases.contains("远程桌面"))
        }
    }

    @Test func chineseSafariAndScreenSharingMatchShortQueries() throws {
        let bundle = try makeScreenSharingFixture()
        defer { try? FileManager.default.removeItem(at: bundle.deletingLastPathComponent()) }
        let sharingAliases = AppIndexer.bundleAliases(for: bundle, displayName: "屏幕共享")
        var context = SearchContext()
        context.preferences.fallbackMode = "never"
        context.apps = [
            AppRecord(id: "/Applications/Safari.app", name: "Safari浏览器", path: "/Applications/Safari.app"),
            AppRecord(
                id: "/System/Applications/Utilities/Screen Sharing.app",
                name: "屏幕共享",
                path: "/System/Applications/Utilities/Screen Sharing.app",
                aliases: sharingAliases
            ),
        ]
        let safari = Search.results(for: "saf", context: context)
        #expect(safari.first?.title == "Safari浏览器")
        #expect(safari.first?.payload == "/Applications/Safari.app")
        let vnc = Search.results(for: "vnc", context: context)
        #expect(vnc.first?.title == "屏幕共享")
        #expect(vnc.first?.payload == "/System/Applications/Utilities/Screen Sharing.app")
    }

    private func makeScreenSharingFixture() throws -> URL {
        let fm = FileManager.default
        let bundle = fm.temporaryDirectory
            .appendingPathComponent("jfred-alias-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Screen Sharing.app")
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.apple.ScreenSharing",
            "CFBundleName": "Screen Sharing",
            "CFBundleDisplayName": "Screen Sharing",
        ]
        let loctable: [String: Any] = [
            "zh_CN": ["MDItemKeywords": "远程桌面，屏幕共享"],
            "en": ["MDItemKeywords": "Remote Desktop; Screen Share"],
            "Base": ["MDItemKeywords": "Remote Desktop"],
        ]
        try writePlist(plist, to: bundle.appendingPathComponent("Contents/Info.plist"))
        try writePlist(loctable, to: bundle.appendingPathComponent("Contents/Resources/InfoPlist.loctable"))
        return bundle
    }

    private func writePlist(_ object: Any, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        try data.write(to: url)
    }
}
