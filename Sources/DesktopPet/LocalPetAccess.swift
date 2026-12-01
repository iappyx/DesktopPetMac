import Foundation

/// Lets the sandboxed app reopen a local animations.xml at the next launch. The sandbox only grants access to a
/// file while the app that the user picked it in runs, so a security-scoped bookmark is kept next to its path.
struct LocalPetAccess {
    static let key = "petBookmark"
    let defaults: UserDefaults

    /// Call while the file is accessible, i.e. right after the user picked it.
    func remember(_ url: URL) {
        let options: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
        do {
            defaults.set(try url.bookmarkData(options: options), forKey: Self.key)
        } catch {
            forget()            // never leave a bookmark to another file
            NSLog("DesktopPet: cannot remember access to \(url.path): \(error)")
        }
    }

    func forget() { defaults.removeObject(forKey: Self.key) }

    /// Runs `body` with the remembered file, or with `path` itself if there is no usable bookmark.
    func withFile<T>(_ path: String, _ body: (URL) throws -> T) rethrows -> T {
        var stale = false
        guard let data = defaults.data(forKey: Self.key),
              let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return try body(URL(fileURLWithPath: path))
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if stale { remember(url) }
        return try body(url)
    }
}
