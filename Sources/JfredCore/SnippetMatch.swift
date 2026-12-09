import Foundation

public struct SnippetMatch: Equatable, Sendable {
    public var keyword: String
    public var replacement: String
    /// Keystrokes to delete before pasting. Immediate expansion deletes the keyword only.
    public var deletes: Int

    public init(keyword: String, replacement: String, deletes: Int) {
        self.keyword = keyword
        self.replacement = replacement
        self.deletes = deletes
    }
}

public enum SnippetMatching {
    /// Case-insensitive match of a frontmost app against bundle identifiers or app names.
    public static func appExcluded(bundleIdentifier: String?, localizedName: String?, rules: [String]) -> Bool {
        let bundle = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let name = localizedName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        for rule in rules {
            let needle = rule.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if needle.isEmpty { continue }
            if !bundle.isEmpty, needle == bundle { return true }
            if !name.isEmpty, needle == name { return true }
        }
        return false
    }

    /// Match an auto-expand keyword in the typing buffer.
    /// Immediate mode expands when the buffer ends with the keyword. Delimiter mode waits for a trailing space or tab and deletes that delimiter too.
    public static func expansion(buffer: String, table: [String: String], wordBased: Bool, expandImmediately: Bool) -> SnippetMatch? {
        if expandImmediately {
            guard let hit = match(stem: buffer, table: table, wordBased: wordBased) else { return nil }
            return SnippetMatch(keyword: hit.keyword, replacement: hit.replacement, deletes: hit.keyword.count)
        }
        guard let last = buffer.last, last == " " || last == "\t" else { return nil }
        let stem = String(buffer.dropLast())
        guard let hit = match(stem: stem, table: table, wordBased: wordBased) else { return nil }
        return SnippetMatch(keyword: hit.keyword, replacement: hit.replacement, deletes: hit.keyword.count + 1)
    }

    private static func match(stem: String, table: [String: String], wordBased: Bool) -> (keyword: String, replacement: String)? {
        for key in table.keys.sorted(by: { $0.count > $1.count }) where key.count >= 2 {
            guard let value = table[key] else { continue }
            if stem == key { return (key, value) }
            if stem.hasSuffix(key) {
                if !wordBased { return (key, value) }
                let prefix = stem.dropLast(key.count)
                if prefix.last?.isWhitespace == true { return (key, value) }
            }
        }
        return nil
    }
}
