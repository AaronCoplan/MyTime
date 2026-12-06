import Foundation

/// Reaching the folder the CSV copy goes to. The app is sandboxed, so the folder is remembered
/// as a security-scoped bookmark and every write happens inside security-scoped access.
protocol ExportFolderAccess: Sendable {
    /// Resolves `bookmark` and runs `body` with access to the folder. `refreshed` is a new
    /// bookmark to store when the old one was stale.
    func withFolder<T>(bookmark: Data, _ body: (URL) throws -> T) throws -> (value: T, refreshed: Data?)
}

/// The remembered folder can no longer be reached: it was moved or deleted, or the bookmark was
/// made by a differently signed build of the app.
struct ExportFolderUnavailable: Error, LocalizedError, Equatable {
    var errorDescription: String? { "Choose the folder again" }
}

struct BookmarkFolderAccess: ExportFolderAccess {
    /// Off only in tests, where security-scoped bookmarks behave the same but are not needed.
    var securityScoped = true

    private var creationOptions: URL.BookmarkCreationOptions { securityScoped ? [.withSecurityScope] : [] }
    private var resolutionOptions: URL.BookmarkResolutionOptions {
        securityScoped ? [.withSecurityScope, .withoutUI] : [.withoutUI]
    }

    func makeBookmark(for folder: URL) throws -> Data {
        try folder.bookmarkData(options: creationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func withFolder<T>(bookmark: Data, _ body: (URL) throws -> T) throws -> (value: T, refreshed: Data?) {
        var isStale = false
        let folder: URL
        do {
            folder = try URL(resolvingBookmarkData: bookmark, options: resolutionOptions, relativeTo: nil,
                             bookmarkDataIsStale: &isStale)
        } catch {
            throw ExportFolderUnavailable()
        }
        // A folder moved to the Trash still resolves, but nobody wants the copy kept up to date there.
        if folder.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) { throw ExportFolderUnavailable() }
        let accessing = securityScoped && folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        if securityScoped && !accessing { throw ExportFolderUnavailable() }
        // A stale bookmark still resolved this time; replacing it keeps the next launch working.
        let refreshed = isStale ? try? makeBookmark(for: folder) : nil
        return (try body(folder), refreshed)
    }
}
