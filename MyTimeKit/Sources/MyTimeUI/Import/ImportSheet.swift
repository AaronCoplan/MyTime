import SwiftUI

/// The import sheet for a chosen file. Placeholder until the screen is built.
public struct ImportSheet: View {
    private let file: Navigation.ImportFile

    public init(file: Navigation.ImportFile) {
        self.file = file
    }

    public var body: some View {
        Text(file.url.lastPathComponent).padding(40)
    }
}
