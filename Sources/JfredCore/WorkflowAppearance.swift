import CoreGraphics
import Foundation

/// Whether the Workflows editor should use the dark Alfred-style palette.
///
/// `"system"` and `"default"` follow the caller-supplied system appearance.
/// Preferences must not pass SwiftUI's `colorScheme` for that flag: the
/// preferences window forces its own scheme.
public enum WorkflowAppearance {
    public static let darkThemeIDs: Set<String> = [
        "system-dark", "system-flat-dark", "alfred-dark", "alfred-modern-dark",
        "alfred-macos-dark", "frosty-teal", "large-avenir",
        "jfred-dark", "modern-dark", "macos-dark", "frosty", "avenir",
    ]

    public static let lightThemeIDs: Set<String> = [
        "system-light", "system-flat-light", "alfred", "alfred-modern",
        "alfred-classic", "alfred-macos", "high-contrast",
        "jfred", "modern", "classic", "macos", "contrast",
    ]

    /// `appleInterfaceStyle` is `UserDefaults` `AppleInterfaceStyle` (`"Dark"` or absent).
    /// When that value is missing, `effectiveAppearanceIsDark` is the fallback from
    /// `NSApp.effectiveAppearance`.
    public static func systemIsDark(appleInterfaceStyle: String?, effectiveAppearanceIsDark: Bool) -> Bool {
        guard let raw = appleInterfaceStyle?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return effectiveAppearanceIsDark
        }
        return raw.caseInsensitiveCompare("Dark") == .orderedSame
    }

    /// Perceived luminance of `#RGB`, `#RRGGBB`, or `#RRGGBBAA` in 0...1.
    /// Alpha is ignored. Returns nil when the string is not hex.
    public static func perceivedLuminance(hex: String) -> Double? {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        if cleaned.lowercased().hasPrefix("0x") { cleaned.removeFirst(2) }
        guard cleaned.allSatisfy(\.isHexDigit) else { return nil }
        let rgb: String
        switch cleaned.count {
        case 3:
            rgb = cleaned.map { "\($0)\($0)" }.joined()
        case 6, 8:
            rgb = String(cleaned.prefix(6))
        default:
            return nil
        }
        guard let value = UInt32(rgb, radix: 16) else { return nil }
        let red = Double((value >> 16) & 0xFF) / 255
        let green = Double((value >> 8) & 0xFF) / 255
        let blue = Double(value & 0xFF) / 255
        return 0.299 * red + 0.587 * green + 0.114 * blue
    }

    public static func isDarkBackground(_ hex: String) -> Bool {
        guard let luminance = perceivedLuminance(hex: hex) else { return false }
        return luminance < 0.5
    }

    public static func isDark(themeID: String, customThemes: [CustomTheme], systemIsDark: Bool) -> Bool {
        if themeID == "system" || themeID == "default" {
            return systemIsDark
        }
        if let custom = customThemes.first(where: { $0.id == themeID }) {
            return isDarkBackground(custom.background)
        }
        if darkThemeIDs.contains(themeID) { return true }
        if lightThemeIDs.contains(themeID) { return false }
        return false
    }
}

public enum WorkflowNodeCornerRole: String, Equatable, Sendable {
    case triggerInput
    case output
    case middle
    case argument
}

public struct WorkflowNodeCornerRadii: Equatable, Sendable {
    public var topLeading: CGFloat
    public var bottomLeading: CGFloat
    public var topTrailing: CGFloat
    public var bottomTrailing: CGFloat

    public init(topLeading: CGFloat, bottomLeading: CGFloat, topTrailing: CGFloat, bottomTrailing: CGFloat) {
        self.topLeading = topLeading
        self.bottomLeading = bottomLeading
        self.topTrailing = topTrailing
        self.bottomTrailing = bottomTrailing
    }
}

public enum WorkflowNodeCorners {
    public static func role(for kind: WorkflowObjectKind) -> WorkflowNodeCornerRole {
        switch kind {
        case .keyword, .scriptFilter, .listFilter, .fileFilter, .hotkey, .universalAction, .externalTriggerInput:
            return .triggerInput
        case .clipboard, .largeType, .notification, .playSound, .speak, .writeFile, .externalTrigger, .dispatchKeyCombo:
            return .output
        case .argument:
            return .argument
        default:
            return .middle
        }
    }

    /// Alfred-style asymmetric corners. Triggers round the leading edge;
    /// outputs round the trailing edge. `scale` is the canvas zoom.
    public static func radii(for kind: WorkflowObjectKind, scale: CGFloat) -> WorkflowNodeCornerRadii {
        switch role(for: kind) {
        case .triggerInput:
            return WorkflowNodeCornerRadii(
                topLeading: 18 * scale,
                bottomLeading: 18 * scale,
                topTrailing: 7 * scale,
                bottomTrailing: 7 * scale
            )
        case .output:
            return WorkflowNodeCornerRadii(
                topLeading: 7 * scale,
                bottomLeading: 7 * scale,
                topTrailing: 18 * scale,
                bottomTrailing: 18 * scale
            )
        case .middle:
            return WorkflowNodeCornerRadii(
                topLeading: 10 * scale,
                bottomLeading: 10 * scale,
                topTrailing: 10 * scale,
                bottomTrailing: 10 * scale
            )
        case .argument:
            return WorkflowNodeCornerRadii(
                topLeading: 6 * scale,
                bottomLeading: 6 * scale,
                topTrailing: 6 * scale,
                bottomTrailing: 6 * scale
            )
        }
    }
}
