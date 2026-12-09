import Foundation

public struct SecurityScopedBookmarkStore: Sendable {
    private let defaultsKey: String

    public init(defaultsKey: String = "dewey.selectedFolderBookmark") {
        self.defaultsKey = defaultsKey
    }

    public func saveBookmark(for url: URL) throws {
        let data = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }

    public func resolveBookmark() throws -> (url: URL, isStale: Bool)? {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey) else {
            return nil
        }
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return (url, isStale)
    }

    public func clearBookmark() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}

