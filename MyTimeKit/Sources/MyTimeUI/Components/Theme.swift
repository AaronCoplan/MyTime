import AppKit
import SwiftUI

/// Colors and small shared pieces. Every color adapts to light and dark appearance; the light
/// values are the ones in the design mockups.
public enum Theme {
    public static let accent = adaptive(light: "#1D4FB8", dark: "#7FA8FF")
    public static let destructive = adaptive(light: "#A3261B", dark: "#FF7B6E")

    public static let text = Color(nsColor: .labelColor)
    public static let secondaryText = adaptive(light: "#5C6370", dark: "#A3A9B5")
    public static let bodyText = adaptive(light: "#3A3F47", dark: "#C9CED6")

    public static let hairline = adaptive(light: "#E3E6EB", dark: "#3A3D44")
    public static let controlBorder = adaptive(light: "#B9C0CB", dark: "#5A5F69")

    /// Background of a row whose timer is running, or a selected row.
    public static let highlight = adaptive(light: "#EEF3FC", dark: "#24324F")
    /// The empty track behind timeline bars and share bars.
    public static let track = adaptive(light: "#EEF0F3", dark: "#34373E")
    public static let tableHeader = adaptive(light: "#F5F6F8", dark: "#2A2C31")
    public static let card = adaptive(light: "#FFFFFF", dark: "#232529")
    public static let cardTint = adaptive(light: "#FAFBFC", dark: "#26282D")
    public static let sidebar = adaptive(light: "#ECEEF2", dark: "#1E2024")
    public static let sidebarSelection = adaptive(light: "#D5DEF3", dark: "#2F4170")
    public static let windowBackground = adaptive(light: "#FFFFFF", dark: "#1A1B1E")
    public static let editorBackground = adaptive(light: "#F3F6FD", dark: "#222A3D")

    public static let noticeBorder = adaptive(light: "#8A6A1F", dark: "#C9A24A")
    public static let noticeText = adaptive(light: "#6B4E0F", dark: "#E3C277")

    /// A type's color. Stored colors were picked for a light background, so on a dark one they
    /// are lightened enough to stay readable.
    public static func typeColor(_ hex: String) -> Color {
        Color(nsColor: typeNSColor(hex))
    }

    public static func typeNSColor(_ hex: String) -> NSColor {
        let base = NSColor(hex: hex) ?? .systemGray
        return NSColor(name: nil) { appearance in
            appearance.isDark ? (base.blended(withFraction: 0.28, of: .white) ?? base) : base
        }
    }

    public static func adaptive(light: String, dark: String) -> Color {
        let lightColor = NSColor(hex: light) ?? .labelColor
        let darkColor = NSColor(hex: dark) ?? .labelColor
        return Color(nsColor: NSColor(name: nil) { $0.isDark ? darkColor : lightColor })
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

public extension NSColor {
    /// "#RRGGBB" or "RRGGBB".
    convenience init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                  blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}

/// The colored dot that identifies a type.
public struct TypeDot: View {
    private let hex: String
    private let size: CGFloat

    public init(_ hex: String, size: CGFloat = 10) {
        self.hex = hex
        self.size = size
    }

    public var body: some View {
        Circle().fill(Theme.typeColor(hex)).frame(width: size, height: size)
    }
}

/// Small upper-case label used above groups of content.
public struct SectionLabel: View {
    private let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .kerning(0.6)
            .foregroundStyle(Theme.secondaryText)
    }
}
