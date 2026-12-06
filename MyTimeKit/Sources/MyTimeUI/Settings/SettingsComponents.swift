import SwiftUI

extension Theme {
    /// The Settings window behind its grouped cards.
    static let settingsBackground = adaptive(light: "#F5F6F8", dark: "#1C1D20")
    static let settingsCardBorder = adaptive(light: "#E0E4EA", dark: "#393C43")
    static let settingsDivider = adaptive(light: "#E9ECF0", dark: "#32353B")
    static let keyCapBackground = adaptive(light: "#F5F6F8", dark: "#2E3035")
}

/// A titled group of rows on a white card, as in the mockup.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title)
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 {
                            Rectangle().fill(Theme.settingsDivider).frame(height: 1)
                        }
                        row
                    }
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.settingsCardBorder))
        }
    }
}

/// One row: a title, an optional line beneath it, and the controls on the right.
struct SettingsRow<Detail: View, Accessory: View>: View {
    let title: String
    @ViewBuilder let detail: Detail
    @ViewBuilder let accessory: Accessory

    init(_ title: String, @ViewBuilder detail: () -> Detail = { EmptyView() },
         @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.detail = detail()
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14))
                detail
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
    }
}

/// The keys of a shortcut drawn as caps: ⌃ ⌥ Space.
struct KeyCaps: View {
    let parts: [String]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part)
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .padding(.horizontal, part.count > 1 ? 8 : 6)
                    .padding(.vertical, 3)
                    .frame(minWidth: 22)
                    .background(Theme.keyCapBackground, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.controlBorder))
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.joined(separator: " "))
    }
}
