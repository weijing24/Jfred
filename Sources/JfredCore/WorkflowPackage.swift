import Foundation

/// Validation and extraction for `.alfredworkflow` zip archives.
/// Callers choose the destination directory (tests use a temp folder;
/// the app copies into Application Support/JfredLocal/ImportedWorkflows).
public enum WorkflowPackage: Sendable {
    public enum ImportError: Error, Equatable, Sendable {
        case missingFile
        case unreadableArchive
        case tooManyMembers
        case unsafePath
        case extractFailed
        case missingInfoPlist

        public var errorDescription: String {
            switch self {
            case .missingFile: "The file could not be found."
            case .unreadableArchive: "The file is not a readable .alfredworkflow archive."
            case .tooManyMembers: "The archive has too many entries to import safely."
            case .unsafePath: "The archive contains unsafe file paths and was not imported."
            case .extractFailed: "The archive could not be extracted."
            case .missingInfoPlist: "The archive does not contain an Alfred info.plist."
            }
        }
    }

    public enum ExportError: Error, Equatable, Sendable {
        case unreadableDirectory
        case archiveFailed

        public var errorDescription: String {
            switch self {
            case .unreadableDirectory: "The workflow directory could not be read."
            case .archiveFailed: "The workflow archive could not be created."
            }
        }
    }

    public struct ImportedPackage: Equatable, Sendable {
        public var destination: URL
        public var bundleID: String
        public var name: String
    }

    public static func isImportableFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        if name.hasSuffix(".alfredworkflow") { return true }
        if name.hasSuffix(".alfredworkflow.zip") { return true }
        return false
    }

    /// Validates zip-slip / size rules, extracts `url` into `destination`, and
    /// flattens a single top-level folder so `info.plist` sits at the root.
    public static func extract(from url: URL, to destination: URL) -> Result<ImportedPackage, ImportError> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return .failure(.missingFile) }
        guard let members = archiveMembers(url) else { return .failure(.unreadableArchive) }
        guard members.count <= 20_000 else { return .failure(.tooManyMembers) }
        for member in members {
            let name = String(member)
            if name.isEmpty || name.hasPrefix("/") || name.hasPrefix("\\") || name.contains("\\") || name.split(separator: "/").contains("..") {
                return .failure(.unsafePath)
            }
        }
        guard let hasSymlink = archiveContainsSymlink(url) else { return .failure(.unreadableArchive) }
        if hasSymlink { return .failure(.unsafePath) }

        try? fm.removeItem(at: destination)
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            return .failure(.extractFailed)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", url.path, destination.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return .failure(.extractFailed) }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? fm.removeItem(at: destination)
            return .failure(.extractFailed)
        }
        if treeContainsSymlink(destination) {
            try? fm.removeItem(at: destination)
            return .failure(.unsafePath)
        }

        guard let infoURL = locateInfoPlist(in: destination) else {
            try? fm.removeItem(at: destination)
            return .failure(.missingInfoPlist)
        }
        let packageRoot = infoURL.deletingLastPathComponent()
        if packageRoot.standardizedFileURL != destination.standardizedFileURL {
            if !flattenExtractedPackage(from: packageRoot, to: destination) {
                try? fm.removeItem(at: destination)
                return .failure(.extractFailed)
            }
        }

        let info = plist(at: destination.appendingPathComponent("info.plist"))
        let name = string(info?["name"]).flatMap { $0.isEmpty ? nil : $0 }
        let bundleID = string(info?["bundleid"]).flatMap { $0.isEmpty ? nil : $0 }
            ?? name
            ?? destination.lastPathComponent
        let displayName = name ?? bundleID
        return .success(ImportedPackage(destination: destination, bundleID: bundleID, name: displayName))
    }

    /// Writes an Alfred `.alfredworkflow` archive that `extract` and
    /// `WorkflowImporter` read back: metadata, objects, connections, uidata,
    /// variables, and any bundled files from `directory`.
    public static func export(workflow: Workflow, directory: URL?, to destination: URL) throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("jfred-workflow-export-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        if let directory {
            try copyAssets(from: directory, to: staging)
        }
        let plist = infoPlist(for: workflow)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: staging.appendingPathComponent("info.plist"), options: .atomic)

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
        do {
            try process.run()
        } catch {
            throw ExportError.archiveFailed
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ExportError.archiveFailed }
    }

    private static func copyAssets(from directory: URL, to staging: URL) throws {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ExportError.unreadableDirectory
        }
        guard let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []) else {
            throw ExportError.unreadableDirectory
        }
        while let item = enumerator.nextObject() as? URL {
            guard let relative = relativePath(item, under: directory) else { continue }
            let parts = relative.split(separator: "/")
            if relative == "info.plist" || parts.contains(".DS_Store") { continue }
            let dest = staging.appendingPathComponent(relative)
            let values = try item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            if values.isDirectory == true {
                try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: item, to: dest)
        }
    }

    private static func relativePath(_ item: URL, under directory: URL) -> String? {
        // Temp directories live under /var, which is a symlink to /private/var.
        // Resolve both sides or the prefix check skips every bundled file.
        let base = directory.resolvingSymlinksInPath().standardizedFileURL.path
        let full = item.resolvingSymlinksInPath().standardizedFileURL.path
        if full == base { return nil }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard full.hasPrefix(prefix) else { return nil }
        return String(full.dropFirst(prefix.count))
    }

    /// Alfred `info.plist` shape consumed by `WorkflowImporter.workflow(from:)`.
    private static func infoPlist(for workflow: Workflow) -> [String: Any] {
        var uidByObject: [UUID: String] = [:]
        var objects: [[String: Any]] = []
        var uiData: [String: [String: Any]] = [:]
        for object in workflow.objects {
            let uid = object.alfredUID.isEmpty ? object.id.uuidString : object.alfredUID
            uidByObject[object.id] = uid
            var config: [String: Any] = [:]
            for (key, value) in object.config {
                if let plist = plistValue(value) {
                    config[key] = plist
                }
            }
            objects.append([
                "uid": uid,
                "type": object.type,
                "version": object.version,
                "config": config,
            ])
            uiData[uid] = [
                "xpos": object.position.x,
                "ypos": object.position.y,
                "note": object.note,
                "colorindex": object.colorIndex,
            ]
        }

        var connections: [String: [[String: Any]]] = [:]
        for connection in workflow.connections {
            guard let source = uidByObject[connection.source], let destination = uidByObject[connection.destination] else { continue }
            var link: [String: Any] = [
                "destinationuid": destination,
                "modifiers": connection.modifiers,
                "modifiersubtext": connection.subtext,
                "vitoclose": connection.closeVitor,
            ]
            if let output = connection.sourceOutputUID, !output.isEmpty {
                link["sourceoutputuid"] = output
            }
            connections[source, default: []].append(link)
        }

        return [
            "bundleid": workflow.bundleID,
            "name": workflow.name,
            "description": workflow.details,
            "createdby": workflow.author,
            "webaddress": workflow.website,
            "version": workflow.version,
            "readme": workflow.readme,
            "category": workflow.category,
            "disabled": !workflow.enabled,
            "objects": objects,
            "connections": connections,
            "uidata": uiData,
            "variables": workflow.variables,
            "variablesdontexport": [String](),
            "userconfigurationconfig": workflow.userConfiguration.compactMap { plistValue($0) },
        ]
    }

    private static func plistValue(_ value: WorkflowValue) -> Any? {
        switch value {
        case .string(let text):
            return text
        case .integer(let number):
            return number
        case .number(let number):
            return number
        case .boolean(let flag):
            return flag
        case .array(let values):
            return values.compactMap { plistValue($0) }
        case .object(let values):
            var object: [String: Any] = [:]
            for (key, item) in values {
                if let plist = plistValue(item) {
                    object[key] = plist
                }
            }
            return object
        case .null:
            return nil
        }
    }

    private static func archiveMembers(_ url: URL) -> [Substring]? {
        guard let text = unzipOutput(["-Z1", url.path]) else { return nil }
        return text.split(separator: "\n", omittingEmptySubsequences: true)
    }

    static func archiveModeIsSymlink<S: StringProtocol>(_ mode: S) -> Bool {
        guard mode.count >= 10, mode.first == "l" else { return false }
        let flags = mode.dropFirst().prefix(9)
        return flags.count == 9 && flags.allSatisfy { "rwx-stST".contains($0) }
    }

    private static func archiveContainsSymlink(_ url: URL) -> Bool? {
        guard let text = unzipOutput(["-Z", url.path]) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            let mode = trimmed.prefix { !$0.isWhitespace }
            if Self.archiveModeIsSymlink(mode) { return true }
        }
        return false
    }

    private static func unzipOutput(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private static func treeContainsSymlink(_ root: URL) -> Bool {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: []) else {
            return true
        }
        while let item = enumerator.nextObject() as? URL {
            guard let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
                return true
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                return true
            }
        }
        return false
    }

    private static func locateInfoPlist(in destination: URL) -> URL? {
        let fm = FileManager.default
        let direct = destination.appendingPathComponent("info.plist")
        if fm.fileExists(atPath: direct.path) { return direct }

        let entries = (try? fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        let visible = entries.filter { $0.lastPathComponent != "__MACOSX" }
        if visible.count == 1 {
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: visible[0].path, isDirectory: &isDirectory), isDirectory.boolValue {
                let nested = visible[0].appendingPathComponent("info.plist")
                if fm.fileExists(atPath: nested.path) { return nested }
            }
        }
        return nil
    }

    private static func flattenExtractedPackage(from nested: URL, to destination: URL) -> Bool {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.moveItem(at: nested, to: staging)
            try fm.removeItem(at: destination)
            try fm.moveItem(at: staging, to: destination)
            return true
        } catch {
            try? fm.removeItem(at: staging)
            return false
        }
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
}
