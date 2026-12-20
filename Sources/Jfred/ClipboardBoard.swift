import AppKit
import Foundation
import ImageIO
import JfredCore
import UniformTypeIdentifiers
import Vision

enum ClipboardBoard {
    static let origin = NSPasteboard.PasteboardType("dev.jim.jfred.clipboard-origin")

    struct Capture {
        var string: String?
        var html: Data?
        var rtf: Data?
        var image: Data?
        var imageType: String?
        var fileURLs: [URL]
    }

    private static let privateBundles: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.apple.Passbook",
        "com.apple.SecurityAgent",
        "com.apple.systempreferences",
    ]

    private static let privateNames: Set<String> = [
        "1Password", "1Password 7", "Keychain Access", "Passwords", "Wallet",
        "SecurityAgent", "System Settings", "System Preferences",
    ]

    static func isOwnWrite(_ board: NSPasteboard) -> Bool {
        (board.types ?? []).contains(origin)
    }

    static func shouldIgnore(app: NSRunningApplication?, extra: [String]) -> Bool {
        shouldIgnore(bundle: app?.bundleIdentifier ?? "", name: app?.localizedName ?? "", extra: extra)
    }

    static func shouldIgnore(bundle: String, name: String, extra: [String]) -> Bool {
        if privateBundles.contains(bundle) || privateNames.contains(name) { return true }
        return extra.contains { entry in
            entry.caseInsensitiveCompare(bundle) == .orderedSame || entry.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    static func capture(_ board: NSPasteboard) -> Capture {
        var capture = Capture(string: nil, html: nil, rtf: nil, image: nil, imageType: nil, fileURLs: [])
        let items = board.pasteboardItems ?? []
        if items.isEmpty {
            capture.string = board.string(forType: .string)
            capture.html = board.data(forType: .html)
            capture.rtf = board.data(forType: .rtf)
            if let png = board.data(forType: .png) {
                capture.image = png
                capture.imageType = "png"
            } else if let tiff = board.data(forType: .tiff) {
                capture.image = tiff
                capture.imageType = "tiff"
            }
        } else {
            for item in items {
                if capture.string == nil { capture.string = item.string(forType: .string) }
                if capture.html == nil { capture.html = item.data(forType: .html) }
                if capture.rtf == nil { capture.rtf = item.data(forType: .rtf) }
                if capture.image == nil, let png = item.data(forType: .png) {
                    capture.image = png
                    capture.imageType = "png"
                } else if capture.image == nil, let tiff = item.data(forType: .tiff) {
                    capture.image = tiff
                    capture.imageType = "tiff"
                }
            }
        }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        capture.fileURLs = (board.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
        capture.html = bounded(capture.html)
        capture.rtf = bounded(capture.rtf)
        let cleaned = ClipboardText.sanitized(capture.string ?? "")
        if cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            capture.string = plainText(html: capture.html, rtf: capture.rtf)
        } else {
            capture.string = cleaned
        }
        return capture
    }

    /// Puts RTF on the general pasteboard with a plain-text fallback.
    /// The origin marker tells clipboard history to ignore the write.
    static func writeRichText(rtf: Data, plainText: String, to board: NSPasteboard = .general) {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(plainText, forType: .string)
        if !rtf.isEmpty { item.setData(rtf, forType: .rtf) }
        item.setData(Data(), forType: origin)
        board.writeObjects([item])
    }

    /// Writes pre-loaded clipboard image bytes to `board` without doing disk I/O on the main actor.
    static func writeImage(data: Data, type: String?, to board: NSPasteboard = .general) {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setData(data, forType: type == "tiff" ? .tiff : .png)
        item.setData(Data(), forType: origin)
        board.writeObjects([item])
    }

    static func write(_ clip: ClipItem, to board: NSPasteboard) {
        board.clearContents()
        switch clip.kind {
        case "image":
            guard let path = resolvedImagePath(clip.imageFile), let data = ClipboardImageFiles.read(at: path) else { return }
            let item = NSPasteboardItem()
            item.setData(data, forType: clip.imageType == "tiff" ? .tiff : .png)
            item.setData(Data(), forType: origin)
            board.writeObjects([item])
        case "file":
            let urls = (clip.filePaths ?? []).map { URL(fileURLWithPath: $0) as NSURL }
            guard !urls.isEmpty else { return }
            board.writeObjects(urls)
            board.setData(Data(), forType: origin)
        default:
            let item = NSPasteboardItem()
            item.setString(clip.text, forType: .string)
            if let html = clip.html { item.setData(html, forType: .html) }
            if let rtf = clip.rtf { item.setData(rtf, forType: .rtf) }
            item.setData(Data(), forType: origin)
            board.writeObjects([item])
        }
    }

    static func sameImage(_ data: Data, as clip: ClipItem?) -> Bool {
        guard clip?.kind == "image", let path = resolvedImagePath(clip?.imageFile),
              let existing = ClipboardImageFiles.read(at: path) else { return false }
        return existing == data
    }

    private static func resolvedImagePath(_ stored: String?) -> String? {
        guard let stored, !stored.isEmpty else { return nil }
        return SupportPaths.resolvedClipImagePath(stored, syncFolder: SupportPaths.configuredSyncFolder())
    }

    static func saveImage(_ data: Data, type: String, directory: URL) -> String? {
        ClipboardImageFiles.write(data: data, type: type, directory: directory)
    }

    /// Builds an `NSImage` from clipboard bytes. Call on the main actor; the
    /// bytes themselves come from `ClipboardImageStore`.
    @MainActor
    static func image(from data: Data) -> NSImage? {
        guard let image = NSImage(data: data), image.isValid else { return nil }
        return image
    }

    nonisolated static func recognizeText(in data: Data) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        let handler = VNImageRequestHandler(data: data, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let text = request.results?
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let text, !text.isEmpty else { return nil }
        return ClipboardText.sanitized(text)
    }

    private static func bounded(_ data: Data?) -> Data? {
        guard let data, !data.isEmpty, data.count <= 2_000_000 else { return nil }
        return data
    }

    private static func plainText(html: Data?, rtf: Data?) -> String? {
        if let rtf, let string = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            let plain = ClipboardText.sanitized(string.string).trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty { return plain }
        }
        if let html, let plain = htmlPlainText(html) {
            return plain
        }
        return nil
    }

    /// Pure-Swift HTML-to-plain-text extraction. Avoids `NSAttributedString(.html)`,
    /// which spins WebKit on the main run loop and can fetch remote subresources.
    nonisolated static func htmlPlainText(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        guard !raw.isEmpty else { return nil }
        var text = replacingRegex(in: raw, pattern: #"<!--[\s\S]*?-->"#, with: "")
        text = replacingRegex(in: text, pattern: #"<(script|style|head|noscript)\b[^>]*>[\s\S]*?</\1>"#, with: "")
        text = replacingRegex(in: text, pattern: #"[\r\n\t ]+"#, with: " ")
        text = replacingRegex(in: text, pattern: #"<br\s*/?>"#, with: "\n")
        text = replacingRegex(in: text, pattern: #"</(p|div|li|tr|h[1-6]|blockquote|pre|section|article)\b[^>]*>"#, with: "\n")
        text = replacingRegex(in: text, pattern: #"<[^>]+>"#, with: "")
        text = decodeHTMLEntities(text)
        text = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
        text = replacingRegex(in: text, pattern: #"\n{3,}"#, with: "\n\n")
        let cleaned = ClipboardText.sanitized(text).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    nonisolated private static func replacingRegex(in text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    nonisolated private static func decodeHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "&", let semi = text[index...].firstIndex(of: ";") {
                let body = text[text.index(after: index)..<semi]
                if let decoded = decodeHTMLEntity(body) {
                    result.append(decoded)
                    index = text.index(after: semi)
                    continue
                }
            }
            result.append(text[index])
            index = text.index(after: index)
        }
        return result
    }

    nonisolated private static func decodeHTMLEntity(_ body: Substring) -> String? {
        switch body {
        case "nbsp": return " "
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default: break
        }
        guard body.hasPrefix("#") else { return nil }
        let rest = body.dropFirst()
        let codePoint: UInt32?
        if rest.hasPrefix("x") || rest.hasPrefix("X") {
            let hex = rest.dropFirst()
            guard (1...6).contains(hex.count) else { return nil }
            codePoint = UInt32(hex, radix: 16)
        } else {
            guard (1...7).contains(rest.count) else { return nil }
            codePoint = UInt32(rest, radix: 10)
        }
        guard let codePoint, let scalar = UnicodeScalar(codePoint) else { return nil }
        return String(scalar)
    }

    /// Expands snippet tokens inside RTF, keeping the attributes of each replaced run.
    /// Nil when `rtf` is empty or not a readable RTF document.
    nonisolated static func expandRichText(
        rtf: Data,
        now: Date = Date(),
        clipboard: String? = nil,
        clipboardHistory: [String] = [],
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> (rtf: Data, plainText: String, cursorOffset: Int)? {
        guard !rtf.isEmpty,
              let attr = NSMutableAttributedString(rtf: rtf, documentAttributes: nil) else { return nil }
        let source = attr.string
        let tokens = resolveSnippetTokens(
            in: source,
            now: now,
            clipboard: clipboard,
            clipboardHistory: clipboardHistory,
            locale: locale,
            timeZone: timeZone
        )
        var cursorUTF16: Int?
        var shift = 0
        for token in tokens {
            let range = NSRange(token.range, in: source)
            if token.isCursor, cursorUTF16 == nil {
                cursorUTF16 = range.location + shift
            }
            shift += (token.replacement as NSString).length - range.length
        }
        for token in tokens.reversed() {
            let range = NSRange(token.range, in: source)
            attr.replaceCharacters(in: range, with: token.replacement)
        }
        let plain = attr.string
        let cursorOffset: Int
        if let cursorUTF16 {
            let index = String.Index(utf16Offset: cursorUTF16, in: plain)
            cursorOffset = plain[index...].count
        } else {
            cursorOffset = 0
        }
        guard let data = attr.rtf(from: NSRange(location: 0, length: attr.length), documentAttributes: [:]) else {
            return nil
        }
        return (data, plain, cursorOffset)
    }
}

/// Disk work for clipboard images. The actor's executor is not the main actor,
/// so writes, reads, PNG transcodes and deletions stay off the UI thread.
/// `ClipboardBoard.saveImage` still calls the same helpers synchronously so
/// existing call sites keep compiling.
actor ClipboardImageStore {
    static let shared = ClipboardImageStore()

    func write(data: Data, type: String, directory: URL) -> String? {
        ClipboardImageFiles.write(data: data, type: type, directory: directory)
    }

    func read(at path: String) -> Data? {
        ClipboardImageFiles.read(at: path)
    }

    /// File bytes decoded through ImageIO and re-encoded as PNG.
    /// A path that is already PNG is returned unchanged.
    func pngData(at path: String) -> Data? {
        guard let data = ClipboardImageFiles.read(at: path) else { return nil }
        if path.lowercased().hasSuffix(".png") { return data }
        return ClipboardImageFiles.pngData(from: data)
    }

    func remove(at path: String) {
        ClipboardImageFiles.remove(at: path)
    }
}

enum ClipboardImageFiles {
    static func write(data: Data, type: String, directory: URL) -> String? {
        let ext = type == "tiff" ? "tiff" : "png"
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent("\(UUID().uuidString).\(ext)")
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url.path
        } catch {
            return nil
        }
    }

    static func read(at path: String) -> Data? {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    static func remove(at path: String) {
        guard !path.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    static func pngData(from data: Data) -> Data? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return encoded as Data
    }
}

/// Text Jfred puts on the general pasteboard only to send a synthetic ⌘V, and
/// putting the user's clipboard back afterwards. Main thread only.
@MainActor
enum TemporaryClipboard {
    /// The last temporary write still waiting to be restored.
    private static var pending: ClipboardRestore?

    /// Replace the pasteboard with `text`. With `restoring`, every item and
    /// type on the pasteboard is saved first, and the write carries
    /// `ClipboardBoard.origin` so clipboard history skips it. Pass the result
    /// to `restore(_:)` once the paste has landed.
    static func write(_ text: String, restoring: Bool) -> ClipboardRestore? {
        let board = NSPasteboard.general
        let saved: ClipboardSnapshot? = restoring
            ? ClipboardRestore.contentsToSave(currentChangeCount: board.changeCount, pending: pending) { snapshot(board) }
            : nil
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if restoring { item.setData(Data(), forType: ClipboardBoard.origin) }
        board.writeObjects([item])
        guard let saved else {
            pending = nil
            return nil
        }
        let restore = ClipboardRestore(saved: saved, changeCount: board.changeCount)
        pending = restore
        return restore
    }

    /// Replace the pasteboard with RTF plus a plain-text fallback. Saves and
    /// marks the pasteboard when `restoring` is true, matching `write(_:restoring:)`.
    static func writeRich(rtf: Data, plainText: String, restoring: Bool) -> ClipboardRestore? {
        let board = NSPasteboard.general
        let saved: ClipboardSnapshot? = restoring
            ? ClipboardRestore.contentsToSave(currentChangeCount: board.changeCount, pending: pending) { snapshot(board) }
            : nil
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(plainText, forType: .string)
        if !rtf.isEmpty { item.setData(rtf, forType: .rtf) }
        item.setData(Data(), forType: ClipboardBoard.origin)
        board.writeObjects([item])
        guard let saved else {
            pending = nil
            return nil
        }
        let restore = ClipboardRestore(saved: saved, changeCount: board.changeCount)
        pending = restore
        return restore
    }

    /// The user's plain-text clipboard for `{clipboard}`. While an earlier
    /// temporary write is still on the pasteboard, that is the text it saved.
    static func userText() -> String? {
        let board = NSPasteboard.general
        if let pending, pending.changeCount == board.changeCount { return pending.saved.plainText }
        return board.string(forType: .string)
    }

    /// Put the saved contents back, marked as Jfred's own write. Does nothing
    /// when anything else wrote to the pasteboard after the temporary text.
    static func restore(_ restore: ClipboardRestore) {
        let board = NSPasteboard.general
        if pending?.changeCount == restore.changeCount { pending = nil }
        guard let items = restore.itemsToRestore(currentChangeCount: board.changeCount, marker: ClipboardBoard.origin.rawValue) else { return }
        board.clearContents()
        let objects = items.map { entries -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for entry in entries {
                item.setData(entry.data, forType: NSPasteboard.PasteboardType(entry.type))
            }
            return item
        }
        if !objects.isEmpty { board.writeObjects(objects) }
    }

    /// Every item on `board` with all of its types and their data.
    static func snapshot(_ board: NSPasteboard) -> ClipboardSnapshot {
        let items = (board.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                item.data(forType: type).map { ClipboardSnapshot.Entry(type: type.rawValue, data: $0) }
            }
        }
        return ClipboardSnapshot(items: items.filter { !$0.isEmpty })
    }
}
