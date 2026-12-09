import Foundation

public struct DirectoryScanner: Sendable {
    private static let codeProjectMarkers: Set<String> = [
        ".git",
        "package.json",
        "Package.swift",
        "Cargo.toml",
        "go.mod"
    ]

    private static let codeProjectExtensions: Set<String> = [
        "xcodeproj",
        "xcworkspace"
    ]

    private static let partialDownloadExtensions: Set<String> = [
        "crdownload",
        "download",
        "part",
        "tmp"
    ]

    public let minimumFileAge: TimeInterval

    public init(minimumFileAge: TimeInterval = 0) {
        self.minimumFileAge = minimumFileAge
    }

    public func scan(rootURL: URL) throws -> [ScannedFile] {
        let fileManager = FileManager.default
        let standardizedRoot = rootURL.standardizedFileURL
        var results: [ScannedFile] = []
        try scanDirectory(
            standardizedRoot,
            rootURL: standardizedRoot,
            fileManager: fileManager,
            now: Date(),
            results: &results
        )
        return results.sorted { $0.relativePath < $1.relativePath }
    }

    private func scanDirectory(
        _ directoryURL: URL,
        rootURL: URL,
        fileManager: FileManager,
        now: Date,
        results: inout [ScannedFile]
    ) throws {
        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isPackageKey,
            .isApplicationKey,
            .isSymbolicLinkKey,
            .isAliasFileKey,
            .isHiddenKey,
            .isUserImmutableKey,
            .contentModificationDateKey,
            .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ]

        let contents = try fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]
        )

        if directoryURL != rootURL && isCodeProjectDirectory(contents: contents) {
            return
        }

        for itemURL in contents {
            let name = itemURL.lastPathComponent
            let ext = itemURL.pathExtension.lowercased()

            if isHiddenOrICloudName(name) || Self.codeProjectMarkers.contains(name) || Self.codeProjectExtensions.contains(ext) {
                continue
            }

            let resourceValues = try itemURL.resourceValues(forKeys: Set(keys))

            if resourceValues.isHidden == true ||
                resourceValues.isSymbolicLink == true ||
                resourceValues.isAliasFile == true ||
                resourceValues.isUserImmutable == true ||
                isBundle(ext: ext, resourceValues: resourceValues) ||
                isICloudPlaceholder(name: name, resourceValues: resourceValues) {
                continue
            }

            if resourceValues.isDirectory == true {
                try scanDirectory(itemURL, rootURL: rootURL, fileManager: fileManager, now: now, results: &results)
            } else {
                if Self.partialDownloadExtensions.contains(ext) {
                    continue
                }
                if isStillChanging(resourceValues: resourceValues, now: now) {
                    continue
                }

                let standardizedItem = itemURL.standardizedFileURL
                let relativePath = Self.relativePath(of: standardizedItem, from: rootURL)
                results.append(
                    ScannedFile(
                        url: standardizedItem,
                        relativePath: relativePath,
                        fileName: name,
                        fileExtension: itemURL.pathExtension
                    )
                )
            }
        }
    }

    private func isCodeProjectDirectory(contents: [URL]) -> Bool {
        for url in contents {
            let name = url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            if Self.codeProjectMarkers.contains(name) || Self.codeProjectExtensions.contains(ext) {
                return true
            }
        }
        return false
    }

    private func isHiddenOrICloudName(_ name: String) -> Bool {
        name.hasPrefix(".")
    }

    private func isBundle(ext: String, resourceValues: URLResourceValues) -> Bool {
        if ext == "app" {
            return true
        }
        if resourceValues.isApplication == true || resourceValues.isPackage == true {
            return true
        }
        return false
    }

    private func isICloudPlaceholder(name: String, resourceValues: URLResourceValues) -> Bool {
        if name.hasPrefix(".") && name.hasSuffix(".icloud") {
            return true
        }
        if resourceValues.isUbiquitousItem == true,
           resourceValues.ubiquitousItemDownloadingStatus == .notDownloaded {
            return true
        }
        return false
    }

    private func isStillChanging(resourceValues: URLResourceValues, now: Date) -> Bool {
        guard minimumFileAge > 0,
              let modifiedAt = resourceValues.contentModificationDate else {
            return false
        }
        return now.timeIntervalSince(modifiedAt) < minimumFileAge
    }

    private static func relativePath(of fileURL: URL, from rootURL: URL) -> String {
        let rootPath = rootURL.path
        let filePath = fileURL.path
        if filePath.hasPrefix(rootPath) {
            let trimmed = String(filePath.dropFirst(rootPath.count))
            return trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        }
        return fileURL.lastPathComponent
    }
}
