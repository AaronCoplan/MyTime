import AppKit
import SwiftUI

extension View {
    /// For a field that holds the app's own words, such as a type's name or a comment. Left to
    /// guess, macOS takes a field labeled "Name" for a person's name and opens its contact
    /// AutoFill list beside it (empty, since the app has no access to Contacts). An empty
    /// content type tells it there is nothing to fill in.
    func withoutAutoFill() -> some View {
        textContentType(NSTextContentType(rawValue: ""))
    }
}
