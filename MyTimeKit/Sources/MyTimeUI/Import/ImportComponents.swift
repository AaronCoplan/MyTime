import SwiftUI

extension Theme {
    /// The number tiles in the import sheet.
    static let importTile = adaptive(light: "#F5F6F8", dark: "#2A2C31")
}

/// The chosen file's name and size, with a way to pick a different one.
struct ImportFileRow: View {
    let name: String
    let lineCount: Int?
    let chooseAnother: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(name)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let lineCount {
                Text(lineCount == 1 ? "1 line" : "\(lineCount.formatted()) lines")
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondaryText)
            }
            Button("Choose another file…", action: chooseAnother)
        }
        .font(.system(size: 13))
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }
}

/// A big number with a caption under it, and optionally a second caption.
struct ImportTile: View {
    let value: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(caption)
                .font(.system(size: 12))
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.importTile, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

struct ImportTiles: View {
    let tiles: [(value: String, caption: String)]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { _, tile in
                ImportTile(value: tile.value, caption: tile.caption)
            }
        }
    }
}

/// Rows separated by hairlines; past `visibleRows` they scroll.
struct ImportList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var rowHeight: CGFloat = 40
    var visibleRows = 7
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        if items.count > visibleRows {
            ScrollView {
                rows
            }
            .frame(height: rowHeight * CGFloat(visibleRows) + rowHeight / 2)
        } else {
            rows
        }
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item)
                    .frame(minHeight: rowHeight)
                    .overlay(alignment: .bottom) {
                        if index < items.count - 1 {
                            Rectangle().fill(Theme.hairline).frame(height: 1)
                        }
                    }
            }
        }
    }
}

/// Problems found in a file, one per line, scrolling when there are many.
struct ImportProblemList: View {
    let lines: [String]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .frame(height: min(240, CGFloat(lines.count) * 23 + 26))
        .background(Theme.importTile, in: RoundedRectangle(cornerRadius: 10))
    }
}
