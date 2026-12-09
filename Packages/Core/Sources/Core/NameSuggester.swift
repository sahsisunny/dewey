import Foundation

public protocol NameSuggester: Sendable {
    func suggest(for file: ScannedFile, rootURL: URL) async throws -> SuggestedOperation
}

/// Deterministic Milestone 1 stub that normalizes filenames and groups them by extension.
public struct StubNameSuggester: NameSuggester {
    public init() {}

    public func suggest(for file: ScannedFile, rootURL: URL) async throws -> SuggestedOperation {
        let stem = file.url.deletingPathExtension().lastPathComponent
        let cleanedStem = Self.normalizeStem(stem)
        let ext = file.fileExtension.lowercased()

        let newName: String
        if ext.isEmpty {
            newName = cleanedStem
        } else {
            newName = "\(cleanedStem).\(ext)"
        }

        let categoryFolder = ext.isEmpty ? "other" : ext
        let destinationFolderURL = rootURL
            .appendingPathComponent("Organized", isDirectory: true)
            .appendingPathComponent(categoryFolder, isDirectory: true)
        let destinationURL = destinationFolderURL.appendingPathComponent(newName, isDirectory: false)

        return SuggestedOperation(
            sourceURL: file.url,
            destinationURL: destinationURL,
            oldName: file.fileName,
            newName: newName,
            destinationFolderName: "Organized/\(categoryFolder)"
        )
    }

    private static func normalizeStem(_ stem: String) -> String {
        let components = stem
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return components.isEmpty ? "untitled" : components.joined(separator: "-")
    }
}

