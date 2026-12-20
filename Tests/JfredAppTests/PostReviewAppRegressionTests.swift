import AppKit
import Foundation
import Testing
@testable import Jfred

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
}
