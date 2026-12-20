import Foundation

public enum SnippetPackageError: Error, Equatable, Sendable, LocalizedError {
    case missingFile
    case unreadableArchive
    case tooManyEntries
    case unsafePath
    case symlink
    case extractFailed
    case archiveFailed

    public var errorDescription: String? {
        switch self {
        case .missingFile: "The snippet archive could not be found."
        case .unreadableArchive: "The file is not a readable .alfredsnippets archive."
        case .tooManyEntries: "The archive has too many entries to import safely."
        case .unsafePath: "The archive contains unsafe file paths and was not imported."
        case .symlink: "The archive contains a symbolic link and was not imported."
        case .extractFailed: "The snippet archive could not be extracted."
        case .archiveFailed: "The snippet archive could not be created."
        }
    }
}

/// Import and export of Alfred `.alfredsnippets` zip archives.
///
/// An archive holds an optional `info.plist` (`snippetkeywordprefix` /
/// `snippetkeywordsuffix`) and one `<name> [<uid>].json` file per snippet:
/// `{ "alfredsnippet": { "snippet", "uid", "name", "keyword", "dontautoexpand" } }`.
/// Rich text is an optional base64 `rtf` string next to those keys. Alfred ignores it.
public enum SnippetPackage: Sendable {
    public static let maxEntries = 20_000

    /// Reads snippets from `url`. `collectionName` defaults to the file name
    /// without its extension. Prefix and suffix from `info.plist` are applied
    /// to each non-empty keyword.
    public static func importArchive(at url: URL, collectionName: String? = nil) throws -> [Snippet] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { throw SnippetPackageError.missingFile }
        let members = try archiveMembers(url)
        guard members.count <= maxEntries else { throw SnippetPackageError.tooManyEntries }
        for member in members {
            if isUnsafeZipPath(member) { throw SnippetPackageError.unsafePath }
        }
        if try archiveContainsSymlink(url) { throw SnippetPackageError.symlink }

        let staging = fm.temporaryDirectory.appendingPathComponent("jfred-snippet-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", url.path, staging.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw SnippetPackageError.extractFailed }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SnippetPackageError.extractFailed }
        if try treeContainsSymlink(staging) { throw SnippetPackageError.symlink }

        let info = plist(at: staging.appendingPathComponent("info.plist")) ?? [:]
        let prefix = string(info["snippetkeywordprefix"]) ?? ""
        let suffix = string(info["snippetkeywordsuffix"]) ?? ""
        let collection = collectionName ?? url.deletingPathExtension().lastPathComponent

        var snippets: [Snippet] = []
        guard let enumerator = fm.enumerator(at: staging, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        while let file = enumerator.nextObject() as? URL {
            if file.lastPathComponent == "__MACOSX" {
                enumerator.skipDescendants()
                continue
            }
            guard file.pathExtension.lowercased() == "json" else { continue }
            guard let snippet = snippet(at: file, prefix: prefix, suffix: suffix, collection: collection) else { continue }
            snippets.append(snippet)
        }
        return snippets.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Writes `snippets` as an `.alfredsnippets` archive. `info.plist` is included
    /// only when `prefix` or `suffix` is non-empty. An existing `destination` is replaced.
    public static func exportArchive(snippets: [Snippet], collectionName: String, prefix: String = "", suffix: String = "", to destination: URL) throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("jfred-snippet-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var info: [String: Any] = [:]
        if !collectionName.isEmpty {
            info["name"] = collectionName
        }
        if !prefix.isEmpty || !suffix.isEmpty {
            info["snippetkeywordprefix"] = prefix
            info["snippetkeywordsuffix"] = suffix
        }
        if !info.isEmpty {
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: staging.appendingPathComponent("info.plist"), options: .atomic)
        }

        var usedNames = Set<String>()
        for snippet in snippets {
            var fileName = jsonFileName(for: snippet)
            if usedNames.contains(fileName) {
                fileName = "\(snippet.id.uuidString).json"
            }
            usedNames.insert(fileName)
            var alfred: [String: Any] = [
                "snippet": snippet.text,
                "uid": snippet.id.uuidString,
                "name": snippet.name,
                "keyword": snippet.keyword,
                "dontautoexpand": !snippet.autoExpand,
            ]
            if let rtf = snippet.rtf, !rtf.isEmpty {
                alfred["rtf"] = rtf.base64EncodedString()
            }
            let body: [String: Any] = ["alfredsnippet": alfred]
            let data = try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: staging.appendingPathComponent(fileName), options: .atomic)
        }

        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        let parent = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", staging.path, destination.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw SnippetPackageError.archiveFailed }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? fm.removeItem(at: destination)
            throw SnippetPackageError.archiveFailed
        }
    }

    private static func snippet(at file: URL, prefix: String, suffix: String, collection: String) -> Snippet? {
        guard let data = try? Data(contentsOf: file),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = object["alfredsnippet"] as? [String: Any],
              let name = string(body["name"]),
              let text = string(body["snippet"]) else { return nil }
        let storedKeyword = string(body["keyword"]) ?? ""
        let keyword = storedKeyword.isEmpty ? "" : prefix + storedKeyword + suffix
        let uid = string(body["uid"]) ?? uuidText(in: file.lastPathComponent)
        let id = uid.flatMap(UUID.init(uuidString:)) ?? UUID()
        let dontAutoExpand = bool(body["dontautoexpand"])
        let rtf = string(body["rtf"]).flatMap { Data(base64Encoded: $0) }
        return Snippet(
            id: id,
            name: name,
            keyword: keyword,
            text: text,
            autoExpand: !dontAutoExpand,
            collection: collection,
            rtf: rtf
        )
    }

    private static func jsonFileName(for snippet: Snippet) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\[]")
        let cleaned = snippet.name.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) }
        let trimmed = String(cleaned).trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "Snippet" : trimmed
        return "\(title) [\(snippet.id.uuidString)].json"
    }

    private static func uuidText(in name: String) -> String? {
        guard let open = name.lastIndex(of: "["), let close = name.lastIndex(of: "]"), open < close else { return nil }
        return String(name[name.index(after: open)..<close])
    }

    private static func archiveMembers(_ url: URL) throws -> [String] {
        let text = try commandOutput("/usr/bin/unzip", ["-Z1", url.path])
        return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }

    static func archiveModeIsSymlink<S: StringProtocol>(_ mode: S) -> Bool {
        guard mode.count >= 10, mode.first == "l" else { return false }
        let flags = mode.dropFirst().prefix(9)
        return flags.count == 9 && flags.allSatisfy { "rwx-stST".contains($0) }
    }

    private static func archiveContainsSymlink(_ url: URL) throws -> Bool {
        let text = try commandOutput("/usr/bin/unzip", ["-Z", url.path])
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            let mode = trimmed.prefix { !$0.isWhitespace }
            if Self.archiveModeIsSymlink(mode) { return true }
        }
        return false
    }

    private static func commandOutput(_ launchPath: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { throw SnippetPackageError.unreadableArchive }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else {
            throw SnippetPackageError.unreadableArchive
        }
        return text
    }

    private static func isUnsafeZipPath(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix("/") || name.hasPrefix("\\") { return true }
        if name.contains("\\") { return true }
        return name.split(separator: "/").contains("..")
    }

    private static func treeContainsSymlink(_ root: URL) throws -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else {
            return false
        }
        while let item = enumerator.nextObject() as? URL {
            let values = try item.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                return true
            }
        }
        return false
    }

    private static func plist(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        return object as? [String: Any]
    }

    private static func string(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }
}
