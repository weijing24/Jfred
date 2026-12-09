import Foundation
import SQLite3

/// Clipboard history, knowledge and selection stats that stay on this Mac.
/// Synced `state.json` does not store these rows.
public final class LocalSQLiteStore: @unchecked Sendable {
    public static let fileName = "jfred-local.sqlite"
    public static let currentSchemaVersion: Int32 = 1

    public enum StoreError: Error, Equatable {
        case open(String)
        case sqlite(String)
    }

    public let directory: URL
    private var db: OpaquePointer?
    private let lock = NSLock()
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(directory: URL) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent(Self.fileName).path
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unable to open sqlite"
            if let handle { sqlite3_close(handle) }
            throw StoreError.open(message)
        }
        db = handle
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA busy_timeout=5000")
        try createSchema()
    }

    deinit {
        sqlite3_close(db)
    }

    public func schemaVersion() -> Int32 {
        lock.lock()
        defer { lock.unlock() }
        return readUserVersion()
    }

    public func loadClips(limit: Int? = nil) -> [ClipItem] {
        lock.lock()
        defer { lock.unlock() }
        var sql = "SELECT \(Self.clipColumns) FROM clips ORDER BY date DESC"
        if let limit, limit >= 0 {
            sql += " LIMIT \(limit)"
        }
        return queryClips(sql)
    }

    public func replaceClips(_ clips: [ClipItem]) {
        lock.lock()
        defer { lock.unlock() }
        guard begin() else { return }
        if !execUnlocked("DELETE FROM clips") {
            _ = execUnlocked("ROLLBACK")
            return
        }
        for clip in clips where !insertClip(clip, replace: true) {
            _ = execUnlocked("ROLLBACK")
            return
        }
        _ = execUnlocked("COMMIT")
    }

    public func upsertClip(_ clip: ClipItem) {
        lock.lock()
        defer { lock.unlock() }
        _ = insertClip(clip, replace: true)
    }

    public func updateClipOCR(id: UUID, ocrText: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let statement = prepare("UPDATE clips SET ocr_text = ? WHERE id = ?") else { return }
        defer { sqlite3_finalize(statement) }
        _ = bindText(statement, 1, ocrText)
        _ = bindText(statement, 2, id.uuidString)
        _ = sqlite3_step(statement)
    }

    public func deleteClip(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard let statement = prepare("DELETE FROM clips WHERE id = ?") else { return }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, id.uuidString)
        _ = sqlite3_step(statement)
    }

    public func clearClips() {
        lock.lock()
        defer { lock.unlock() }
        _ = execUnlocked("DELETE FROM clips")
    }

    /// Case-insensitive match across text, OCR, source name and file paths.
    public func searchClips(query: String, kind: ClipKind? = nil, limit: Int = 200) -> [ClipItem] {
        lock.lock()
        defer { lock.unlock() }
        let pattern = "%" + Self.likeEscape(query) + "%"
        let sql = """
        SELECT \(Self.clipColumns) FROM clips
        WHERE (
            ? = '%%' OR
            lower(text) LIKE ? ESCAPE '\\' OR
            lower(ocr_text) LIKE ? ESCAPE '\\' OR
            lower(source_name) LIKE ? ESCAPE '\\' OR
            lower(file_paths_json) LIKE ? ESCAPE '\\'
        )
        AND (? = '' OR kind = ?)
        ORDER BY date DESC
        LIMIT ?
        """
        guard let statement = prepare(sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        let lowered = pattern.lowercased()
        bindText(statement, 1, lowered)
        bindText(statement, 2, lowered)
        bindText(statement, 3, lowered)
        bindText(statement, 4, lowered)
        bindText(statement, 5, lowered)
        let kindFilter = kind?.rawValue ?? ""
        bindText(statement, 6, kindFilter)
        bindText(statement, 7, kindFilter)
        sqlite3_bind_int(statement, 8, Int32(max(0, limit)))
        return rows(statement)
    }

    /// Deletes expired clips and clips past `maxCount`. Returns image file names
    /// the caller can remove from the local ClipImages folder.
    public func pruneClips(now: Date = Date(), textDays: Int, imageDays: Int, fileDays: Int, maxCount: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        guard begin() else { return [] }
        var images: [String] = []
        let nowSeconds = now.timeIntervalSinceReferenceDate
        let rules: [(String, Int)] = [("text", textDays), ("image", imageDays), ("file", fileDays)]
        for (kind, days) in rules where days > 0 {
            let cutoff = nowSeconds - Double(days) * 86_400
            let select = """
            SELECT image_file FROM clips
            WHERE (CASE WHEN kind IN ('image', 'file') THEN kind ELSE 'text' END) = ?
            AND date < ?
            """
            images.append(contentsOf: column(select, text: kind, real: cutoff))
            guard let statement = prepare("""
            DELETE FROM clips
            WHERE (CASE WHEN kind IN ('image', 'file') THEN kind ELSE 'text' END) = ?
            AND date < ?
            """) else {
                _ = execUnlocked("ROLLBACK")
                return []
            }
            bindText(statement, 1, kind)
            sqlite3_bind_double(statement, 2, cutoff)
            let status = sqlite3_step(statement)
            sqlite3_finalize(statement)
            if status != SQLITE_DONE {
                _ = execUnlocked("ROLLBACK")
                return []
            }
        }
        if maxCount >= 0 {
            let select = """
            SELECT image_file FROM clips
            ORDER BY date DESC
            LIMIT -1 OFFSET \(maxCount)
            """
            images.append(contentsOf: column(select))
            if !execUnlocked("""
            DELETE FROM clips WHERE id IN (
                SELECT id FROM clips ORDER BY date DESC LIMIT -1 OFFSET \(maxCount)
            )
            """) {
                _ = execUnlocked("ROLLBACK")
                return []
            }
        }
        _ = execUnlocked("COMMIT")
        return images.filter { !$0.isEmpty }
    }

    public func loadKnowledge() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        guard let statement = prepare("SELECT key, value FROM knowledge") else { return [:] }
        defer { sqlite3_finalize(statement) }
        var map: [String: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            map[columnText(statement, 0)] = columnText(statement, 1)
        }
        return map
    }

    public func replaceKnowledge(_ map: [String: String]) {
        lock.lock()
        defer { lock.unlock() }
        guard begin() else { return }
        if !execUnlocked("DELETE FROM knowledge") {
            _ = execUnlocked("ROLLBACK")
            return
        }
        for (key, value) in map where !insertKnowledge(key, value, replace: true) {
            _ = execUnlocked("ROLLBACK")
            return
        }
        _ = execUnlocked("COMMIT")
    }

    public func setKnowledge(key: String, value: String) {
        lock.lock()
        defer { lock.unlock() }
        _ = insertKnowledge(key, value, replace: true)
    }

    public func loadSelections() -> [String: SelectionStat] {
        lock.lock()
        defer { lock.unlock() }
        guard let statement = prepare("SELECT item_id, count, last_selected FROM selections") else { return [:] }
        defer { sqlite3_finalize(statement) }
        var map: [String: SelectionStat] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            let id = columnText(statement, 0)
            let count = Int(sqlite3_column_int64(statement, 1))
            let date = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 2))
            map[id] = SelectionStat(count: count, lastSelected: date)
        }
        return map
    }

    public func replaceSelections(_ map: [String: SelectionStat]) {
        lock.lock()
        defer { lock.unlock() }
        guard begin() else { return }
        if !execUnlocked("DELETE FROM selections") {
            _ = execUnlocked("ROLLBACK")
            return
        }
        for (id, stat) in map where !insertSelection(id, stat, replace: true) {
            _ = execUnlocked("ROLLBACK")
            return
        }
        _ = execUnlocked("COMMIT")
    }

    public func recordSelection(itemID: String, stat: SelectionStat) {
        lock.lock()
        defer { lock.unlock() }
        _ = insertSelection(itemID, stat, replace: true)
    }

    /// Per-query selection counts. The outer key is the stored query text.
    public func loadQueryWeights() -> [String: [String: SelectionStat]] {
        lock.lock()
        defer { lock.unlock() }
        guard let statement = prepare("SELECT query, item_id, count, last_selected FROM query_weights") else { return [:] }
        defer { sqlite3_finalize(statement) }
        var map: [String: [String: SelectionStat]] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            let query = columnText(statement, 0)
            let id = columnText(statement, 1)
            let count = Int(sqlite3_column_int64(statement, 2))
            let date = Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 3))
            var bucket = map[query] ?? [:]
            bucket[id] = SelectionStat(count: count, lastSelected: date)
            map[query] = bucket
        }
        return map
    }

    public func recordQueryWeight(query: String, itemID: String, stat: SelectionStat) {
        lock.lock()
        defer { lock.unlock() }
        _ = insertQueryWeight(query, itemID, stat, replace: true)
    }

    public func replaceQueryWeights(_ map: [String: [String: SelectionStat]]) {
        lock.lock()
        defer { lock.unlock() }
        guard begin() else { return }
        if !execUnlocked("DELETE FROM query_weights") {
            _ = execUnlocked("ROLLBACK")
            return
        }
        for (query, items) in map {
            for (id, stat) in items where !insertQueryWeight(query, id, stat, replace: true) {
                _ = execUnlocked("ROLLBACK")
                return
            }
        }
        _ = execUnlocked("COMMIT")
    }

    public func clearQueryWeights() {
        lock.lock()
        defer { lock.unlock() }
        _ = execUnlocked("DELETE FROM query_weights")
    }

    /// Imports legacy `clips.json` files and embedded state. Existing rows win.
    /// Repeated calls insert nothing new and never delete the legacy files.
    @discardableResult
    public func migrateLegacyIfNeeded(legacyDirectories: [URL], stateSnapshot: DiskState?) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var inserted = false
        var seen = Set<String>()
        for directory in legacyDirectories {
            let key = directory.standardizedFileURL.path
            guard seen.insert(key).inserted else { continue }
            let clipsURL = directory.appendingPathComponent(StateFileName.clips)
            let clipsMarker = "migrated:clips:\(clipsURL.standardizedFileURL.path)"
            if readMeta(clipsMarker) == nil, let file = readClipsFile(clipsURL) {
                if importClips(file.clips) { inserted = true }
                setMeta(clipsMarker, value: "1")
            }
            let stateURL = directory.appendingPathComponent(StateFileName.state)
            let stateMarker = "migrated:state:\(stateURL.standardizedFileURL.path)"
            if readMeta(stateMarker) == nil, let legacy = StateStore.readState(stateURL) {
                if importSnapshot(legacy) { inserted = true }
                setMeta(stateMarker, value: "1")
            }
        }
        if let stateSnapshot,
           (!stateSnapshot.clips.isEmpty || !stateSnapshot.knowledge.isEmpty || !stateSnapshot.selections.isEmpty),
           importSnapshot(stateSnapshot) {
            inserted = true
        }
        return inserted
    }

    // MARK: - Schema

    private static let clipColumns = "id, text, date, kind, image_file, file_paths_json, html, rtf, image_type, source_path, source_name, ocr_text"

    private func createSchema() throws {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY,
                text TEXT NOT NULL,
                date REAL NOT NULL,
                kind TEXT NOT NULL,
                image_file TEXT NOT NULL,
                file_paths_json TEXT NOT NULL,
                html TEXT NOT NULL,
                rtf BLOB,
                image_type TEXT NOT NULL,
                source_path TEXT NOT NULL,
                source_name TEXT NOT NULL,
                ocr_text TEXT NOT NULL
            )
            """,
            "CREATE INDEX IF NOT EXISTS clips_kind_date ON clips(kind, date DESC)",
            "CREATE INDEX IF NOT EXISTS clips_date ON clips(date DESC)",
            """
            CREATE TABLE IF NOT EXISTS knowledge (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS selections (
                item_id TEXT PRIMARY KEY,
                count INTEGER NOT NULL,
                last_selected REAL NOT NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS query_weights (
                query TEXT NOT NULL,
                item_id TEXT NOT NULL,
                count INTEGER NOT NULL,
                last_selected REAL NOT NULL,
                PRIMARY KEY (query, item_id)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
            """,
        ]
        for sql in statements {
            try exec(sql)
        }
        if readUserVersion() < Self.currentSchemaVersion {
            try exec("PRAGMA user_version = \(Self.currentSchemaVersion)")
        }
    }

    // MARK: - Import

    private func importSnapshot(_ state: DiskState) -> Bool {
        var inserted = importClips(state.clips)
        for (key, value) in state.knowledge where insertKnowledge(key, value, replace: false) {
            inserted = true
        }
        for (id, stat) in state.selections where insertSelection(id, stat, replace: false) {
            inserted = true
        }
        return inserted
    }

    private func importClips(_ clips: [ClipItem]) -> Bool {
        var inserted = false
        for clip in clips where insertClip(clip, replace: false) {
            inserted = true
        }
        return inserted
    }

    private func readClipsFile(_ url: URL) -> ClipHistoryFile? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ClipHistoryFile.self, from: data)
    }

    // MARK: - Rows

    @discardableResult
    private func insertClip(_ clip: ClipItem, replace: Bool) -> Bool {
        let verb = replace ? "INSERT OR REPLACE" : "INSERT OR IGNORE"
        let sql = """
        \(verb) INTO clips (\(Self.clipColumns))
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        guard let statement = prepare(sql) else { return false }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, clip.id.uuidString)
        bindText(statement, 2, clip.text)
        sqlite3_bind_double(statement, 3, clip.date.timeIntervalSinceReferenceDate)
        bindText(statement, 4, clip.kind ?? "")
        bindText(statement, 5, clip.imageFile ?? "")
        bindText(statement, 6, Self.encodePaths(clip.filePaths))
        bindText(statement, 7, clip.html?.base64EncodedString() ?? "")
        if let rtf = clip.rtf {
            rtf.withUnsafeBytes { buffer in
                _ = sqlite3_bind_blob(statement, 8, buffer.baseAddress, Int32(buffer.count), transient)
            }
        } else {
            sqlite3_bind_null(statement, 8)
        }
        bindText(statement, 9, clip.imageType ?? "")
        bindText(statement, 10, clip.sourcePath ?? "")
        bindText(statement, 11, clip.sourceName ?? "")
        bindText(statement, 12, clip.ocrText)
        guard sqlite3_step(statement) == SQLITE_DONE else { return false }
        return sqlite3_changes(db) > 0
    }

    @discardableResult
    private func insertKnowledge(_ key: String, _ value: String, replace: Bool) -> Bool {
        let verb = replace ? "INSERT OR REPLACE" : "INSERT OR IGNORE"
        guard let statement = prepare("\(verb) INTO knowledge (key, value) VALUES (?, ?)") else { return false }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        bindText(statement, 2, value)
        guard sqlite3_step(statement) == SQLITE_DONE else { return false }
        return sqlite3_changes(db) > 0
    }

    @discardableResult
    private func insertSelection(_ id: String, _ stat: SelectionStat, replace: Bool) -> Bool {
        let verb = replace ? "INSERT OR REPLACE" : "INSERT OR IGNORE"
        guard let statement = prepare("\(verb) INTO selections (item_id, count, last_selected) VALUES (?, ?, ?)") else { return false }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, id)
        sqlite3_bind_int64(statement, 2, Int64(stat.count))
        sqlite3_bind_double(statement, 3, stat.lastSelected.timeIntervalSinceReferenceDate)
        guard sqlite3_step(statement) == SQLITE_DONE else { return false }
        return sqlite3_changes(db) > 0
    }

    @discardableResult
    private func insertQueryWeight(_ query: String, _ id: String, _ stat: SelectionStat, replace: Bool) -> Bool {
        let verb = replace ? "INSERT OR REPLACE" : "INSERT OR IGNORE"
        guard let statement = prepare("\(verb) INTO query_weights (query, item_id, count, last_selected) VALUES (?, ?, ?, ?)") else { return false }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, query)
        bindText(statement, 2, id)
        sqlite3_bind_int64(statement, 3, Int64(stat.count))
        sqlite3_bind_double(statement, 4, stat.lastSelected.timeIntervalSinceReferenceDate)
        guard sqlite3_step(statement) == SQLITE_DONE else { return false }
        return sqlite3_changes(db) > 0
    }

    private func queryClips(_ sql: String) -> [ClipItem] {
        guard let statement = prepare(sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        return rows(statement)
    }

    private func rows(_ statement: OpaquePointer) -> [ClipItem] {
        var clips: [ClipItem] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            clips.append(clip(from: statement))
        }
        return clips
    }

    private func clip(from statement: OpaquePointer) -> ClipItem {
        let kind = columnText(statement, 3)
        let imageFile = columnText(statement, 4)
        let paths = Self.decodePaths(columnText(statement, 5))
        let htmlText = columnText(statement, 6)
        let imageType = columnText(statement, 8)
        let sourcePath = columnText(statement, 9)
        let sourceName = columnText(statement, 10)
        var rtf: Data?
        if sqlite3_column_type(statement, 7) != SQLITE_NULL, let bytes = sqlite3_column_blob(statement, 7) {
            let count = Int(sqlite3_column_bytes(statement, 7))
            rtf = Data(bytes: bytes, count: count)
        }
        return ClipItem(
            id: UUID(uuidString: columnText(statement, 0)) ?? UUID(),
            text: columnText(statement, 1),
            date: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 2)),
            kind: kind.isEmpty ? nil : kind,
            imageFile: imageFile.isEmpty ? nil : imageFile,
            filePaths: paths,
            html: htmlText.isEmpty ? nil : Data(base64Encoded: htmlText),
            rtf: rtf,
            imageType: imageType.isEmpty ? nil : imageType,
            sourcePath: sourcePath.isEmpty ? nil : sourcePath,
            sourceName: sourceName.isEmpty ? nil : sourceName,
            ocrText: columnText(statement, 11)
        )
    }

    private func column(_ sql: String, text: String? = nil, real: Double? = nil) -> [String] {
        guard let statement = prepare(sql) else { return [] }
        defer { sqlite3_finalize(statement) }
        if let text { bindText(statement, 1, text) }
        if let real { sqlite3_bind_double(statement, 2, real) }
        var values: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            values.append(columnText(statement, 0))
        }
        return values
    }

    // MARK: - SQLite

    private func begin() -> Bool {
        execUnlocked("BEGIN IMMEDIATE")
    }

    @discardableResult
    private func exec(_ sql: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if execUnlocked(sql) { return true }
        throw StoreError.sqlite(errorMessage())
    }

    private func execUnlocked(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        return statement
    }

    @discardableResult
    private func bindText(_ statement: OpaquePointer, _ index: Int32, _ value: String) -> Int32 {
        sqlite3_bind_text(statement, index, value, -1, transient)
    }

    private func columnText(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: cString)
    }

    private func readUserVersion() -> Int32 {
        guard let statement = prepare("PRAGMA user_version") else { return 0 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return 0 }
        return sqlite3_column_int(statement, 0)
    }

    private func readMeta(_ key: String) -> String? {
        guard let statement = prepare("SELECT value FROM meta WHERE key = ?") else { return nil }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return columnText(statement, 0)
    }

    private func setMeta(_ key: String, value: String) {
        guard let statement = prepare("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)") else { return }
        defer { sqlite3_finalize(statement) }
        bindText(statement, 1, key)
        bindText(statement, 2, value)
        _ = sqlite3_step(statement)
    }

    private func errorMessage() -> String {
        String(cString: sqlite3_errmsg(db))
    }

    private static func encodePaths(_ paths: [String]?) -> String {
        guard let paths, !paths.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: paths),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    private static func decodePaths(_ text: String) -> [String]? {
        guard let data = text.data(using: .utf8),
              let paths = try? JSONSerialization.jsonObject(with: data) as? [String],
              !paths.isEmpty else { return nil }
        return paths
    }

    private static func likeEscape(_ query: String) -> String {
        query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
