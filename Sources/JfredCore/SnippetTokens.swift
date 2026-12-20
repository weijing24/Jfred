import Foundation

/// A snippet ready to paste: the text with its placeholders filled in, and how
/// far the caret has to move back from the end of that text afterwards.
public struct SnippetExpansion: Equatable, Sendable {
    public var text: String
    /// Characters (grapheme clusters) between the first `{cursor}` token and the
    /// end of `text`. Zero when the snippet has no `{cursor}` or it comes last.
    public var cursorOffset: Int

    public init(text: String, cursorOffset: Int = 0) {
        self.text = text
        self.cursorOffset = cursorOffset
    }
}

/// Fill in a snippet's placeholders.
///
/// - `{date}`, `{time}`, `{datetime}`: medium date, short time, or both.
/// - `{date:STYLE}`, `{time:STYLE}`, `{datetime:STYLE}`: `short`, `medium`,
///   `long` or `full`; any other argument is a Unicode date pattern such as
///   `yyyy-MM-dd` or `HH:mm`.
/// - `{iso}`: ISO 8601 in UTC.
/// - `{clipboard}`: `clipboard`, the plain-text clipboard read before Jfred
///   writes anything for the paste. Empty when there is none.
/// - `{clipboard:N}`: `clipboardHistory[N]` when that index exists. `{clipboard:0}`
///   uses `clipboard` when the history is empty. Any other missing index is empty.
/// - `{random:UUID}`: a new UUID.
/// - `{cursor}`: removed; the first one sets `cursorOffset`. Later ones are dropped.
///
/// Unknown tokens stay as typed. Inserted values are never expanded again, so a
/// clipboard holding `{date}` pastes those characters.
public struct ResolvedSnippetToken: Equatable, Sendable {
    public var range: Range<String.Index>
    public var replacement: String
    public var isCursor: Bool

    public init(range: Range<String.Index>, replacement: String, isCursor: Bool) {
        self.range = range
        self.replacement = replacement
        self.isCursor = isCursor
    }
}

/// Token spans in `template`, using the same recognition rules as `expandSnippet`.
/// Unknown braces stay out of the list so the caller can keep them as typed.
public func resolveSnippetTokens(
    in template: String,
    now: Date = Date(),
    clipboard: String? = nil,
    clipboardHistory: [String] = [],
    locale: Locale = .current,
    timeZone: TimeZone = .current
) -> [ResolvedSnippetToken] {
    let resolver = SnippetTokenResolver(
        now: now,
        clipboard: clipboard,
        clipboardHistory: clipboardHistory,
        locale: locale,
        timeZone: timeZone
    )
    var tokens: [ResolvedSnippetToken] = []
    var rest = template[...]
    while let open = rest.firstIndex(of: "{") {
        let bodyStart = template.index(after: open)
        guard bodyStart <= template.endIndex, let close = template[bodyStart...].firstIndex(of: "}") else { break }
        let body = template[bodyStart..<close]
        let tokenEnd = template.index(after: close)
        if body == "cursor" {
            tokens.append(ResolvedSnippetToken(range: open..<tokenEnd, replacement: "", isCursor: true))
            rest = template[tokenEnd...]
        } else if let value = resolver.value(for: body) {
            tokens.append(ResolvedSnippetToken(range: open..<tokenEnd, replacement: value, isCursor: false))
            rest = template[tokenEnd...]
        } else {
            rest = template[bodyStart...]
        }
    }
    return tokens
}

public func expandSnippet(
    _ template: String,
    now: Date = Date(),
    clipboard: String? = nil,
    clipboardHistory: [String] = [],
    locale: Locale = .current,
    timeZone: TimeZone = .current
) -> SnippetExpansion {
    let tokens = resolveSnippetTokens(
        in: template,
        now: now,
        clipboard: clipboard,
        clipboardHistory: clipboardHistory,
        locale: locale,
        timeZone: timeZone
    )
    var text = ""
    var cursorAt: String.Index?
    var index = template.startIndex
    for token in tokens {
        text.append(contentsOf: template[index..<token.range.lowerBound])
        if token.isCursor {
            if cursorAt == nil { cursorAt = text.endIndex }
        } else {
            text.append(token.replacement)
        }
        index = token.range.upperBound
    }
    text.append(contentsOf: template[index...])
    let offset = cursorAt.map { text[$0...].count } ?? 0
    return SnippetExpansion(text: text, cursorOffset: offset)
}

/// Snippet text for display: placeholders stay readable, the caret marker goes.
public func snippetPreviewText(_ template: String) -> String {
    template.replacingOccurrences(of: "{cursor}", with: "")
}

private struct SnippetTokenResolver {
    let now: Date
    let clipboard: String?
    let clipboardHistory: [String]
    let locale: Locale
    let timeZone: TimeZone

    func value(for token: Substring) -> String? {
        switch token {
        case "date": return format(date: .medium, time: .none)
        case "time": return format(date: .none, time: .short)
        case "datetime": return format(date: .medium, time: .short)
        case "iso": return ISO8601DateFormatter().string(from: now)
        case "clipboard": return clipboard ?? ""
        default: break
        }
        guard let colon = token.firstIndex(of: ":") else { return nil }
        let name = token[..<colon]
        let argument = String(token[token.index(after: colon)...])
        switch name {
        case "date", "time", "datetime":
            guard !argument.isEmpty else { return nil }
            if let style = Self.style(named: argument) {
                return format(date: name == "time" ? .none : style, time: name == "date" ? .none : style)
            }
            let formatter = makeFormatter()
            formatter.dateFormat = argument
            return formatter.string(from: now)
        case "random":
            return argument.caseInsensitiveCompare("UUID") == .orderedSame ? UUID().uuidString : nil
        case "clipboard":
            guard let index = Self.clipboardIndex(argument) else { return nil }
            if index < clipboardHistory.count { return clipboardHistory[index] }
            if index == 0 && clipboardHistory.isEmpty { return clipboard ?? "" }
            return ""
        default:
            return nil
        }
    }

    /// `{clipboard:N}` accepts a canonical non-negative integer, so `{clipboard:01}`
    /// and `{clipboard:-1}` stay as typed.
    private static func clipboardIndex(_ argument: String) -> Int? {
        guard let index = Int(argument), index >= 0, String(index) == argument else { return nil }
        return index
    }

    private static func style(named name: String) -> DateFormatter.Style? {
        switch name {
        case "short": return .short
        case "medium": return .medium
        case "long": return .long
        case "full": return .full
        default: return nil
        }
    }

    private func format(date: DateFormatter.Style, time: DateFormatter.Style) -> String {
        let formatter = makeFormatter()
        formatter.dateStyle = date
        formatter.timeStyle = time
        return formatter.string(from: now)
    }

    private func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        return formatter
    }
}
