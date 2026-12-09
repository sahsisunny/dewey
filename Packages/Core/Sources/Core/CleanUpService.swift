import CryptoKit
import Foundation

/// A candidate file surfaced by `CleanUpService` for safe review or archiving.
public struct CleanUpCandidate: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case installerWithInstalledApp(installerURL: URL, appName: String, appURL: URL, fileSize: Int64)
        case oldScreenshot(url: URL, ageInDays: Int, fileSize: Int64)
        case largeOrUntouched(url: URL, fileSize: Int64, ageInDays: Int)
        case exactDuplicate(originalURL: URL, duplicateURL: URL, sha256: String, fileSize: Int64)
    }

    public let id: UUID
    public let kind: Kind

    public init(id: UUID = UUID(), kind: Kind) {
        self.id = id
        self.kind = kind
    }

    public var fileURL: URL {
        switch kind {
        case .installerWithInstalledApp(let installerURL, _, _, _):
            return installerURL
        case .oldScreenshot(let url, _, _):
            return url
        case .largeOrUntouched(let url, _, _):
            return url
        case .exactDuplicate(_, let duplicateURL, _, _):
            return duplicateURL
        }
    }

    public var fileSize: Int64 {
        switch kind {
        case .installerWithInstalledApp(_, _, _, let fileSize):
            return fileSize
        case .oldScreenshot(_, _, let fileSize):
            return fileSize
        case .largeOrUntouched(_, let fileSize, _):
            return fileSize
        case .exactDuplicate(_, _, _, let fileSize):
            return fileSize
        }
    }
}

/// Scans a directory for clean-up opportunities without ever deleting user files.
/// Duplicates are planned as `SuggestedOperation` moves into a `Duplicates` folder via `FileOperationService`.
public actor CleanUpService {
    private static let installerExtensions: Set<String> = ["dmg", "pkg"]
    private static let screenshotImageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp"]
    private static let screenshotPrefixes: [String] = [
        "screenshot",
        "screen shot",
        "cleanshot",
        "screen_shot"
    ]

    public init() {}

    /// Finds `.dmg` / `.pkg` installers matching `.app` bundles in `applicationsDirectoryURL` (defaults to `/Applications`).
    public func scanInstallers(
        in directoryURL: URL,
        applicationsDirectoryURL: URL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    ) throws -> [CleanUpCandidate] {
        let installedApps = Self.installedApps(in: applicationsDirectoryURL)
        guard !installedApps.isEmpty else { return [] }

        let scanned = try DirectoryScanner().scan(rootURL: directoryURL)
        var candidates: [CleanUpCandidate] = []

        for file in scanned {
            let ext = file.fileExtension.lowercased()
            guard Self.installerExtensions.contains(ext) else { continue }

            let stem = file.url.deletingPathExtension().lastPathComponent
            let normalizedInstaller = Self.normalizeAppToken(stem)
            guard !normalizedInstaller.isEmpty else { continue }

            if let matchedApp = installedApps.first(where: { app in
                normalizedInstaller == app.normalizedName
                    || normalizedInstaller.hasPrefix(app.normalizedName)
            }) {
                let size = Self.fileSize(for: file.url)
                candidates.append(
                    CleanUpCandidate(
                        kind: .installerWithInstalledApp(
                            installerURL: file.url,
                            appName: matchedApp.displayName,
                            appURL: matchedApp.url,
                            fileSize: size
                        )
                    )
                )
            }
        }

        return candidates
    }

    /// Finds screenshot image files older than `olderThanDays` (default 90 days).
    public func scanOldScreenshots(
        in directoryURL: URL,
        olderThanDays: Int = 90,
        referenceDate: Date = Date()
    ) throws -> [CleanUpCandidate] {
        let scanned = try DirectoryScanner().scan(rootURL: directoryURL)
        var candidates: [CleanUpCandidate] = []

        for file in scanned {
            let ext = file.fileExtension.lowercased()
            guard Self.screenshotImageExtensions.contains(ext) else { continue }

            let loweredName = file.fileName.lowercased()
            guard Self.screenshotPrefixes.contains(where: { loweredName.hasPrefix($0) }) else { continue }

            let ageDays = Self.ageInDays(for: file.url, referenceDate: referenceDate)
            if ageDays >= olderThanDays {
                let size = Self.fileSize(for: file.url)
                candidates.append(
                    CleanUpCandidate(
                        kind: .oldScreenshot(
                            url: file.url,
                            ageInDays: ageDays,
                            fileSize: size
                        )
                    )
                )
            }
        }

        return candidates
    }

    /// Finds files that are at least `minimumSizeBytes` (default 100 MB) or untouched for `untouchedDays` (default 180 days).
    public func scanLargeOrUntouched(
        in directoryURL: URL,
        minimumSizeBytes: Int64 = 100 * 1024 * 1024,
        untouchedDays: Int = 180,
        referenceDate: Date = Date()
    ) throws -> [CleanUpCandidate] {
        let scanned = try DirectoryScanner().scan(rootURL: directoryURL)
        var candidates: [CleanUpCandidate] = []

        for file in scanned {
            let size = Self.fileSize(for: file.url)
            let ageDays = Self.untouchedAgeInDays(for: file.url, referenceDate: referenceDate)

            if size >= minimumSizeBytes || ageDays >= untouchedDays {
                candidates.append(
                    CleanUpCandidate(
                        kind: .largeOrUntouched(
                            url: file.url,
                            fileSize: size,
                            ageInDays: ageDays
                        )
                    )
                )
            }
        }

        return candidates
    }

    /// Finds exact duplicate files by grouping on size first and then comparing SHA-256 digests (`CryptoKit`).
    public func findExactDuplicates(in directoryURL: URL) throws -> [CleanUpCandidate] {
        let scanned = try DirectoryScanner().scan(rootURL: directoryURL)
            .filter { !$0.relativePath.hasPrefix("Duplicates/") && $0.relativePath != "Duplicates" }

        var bySize: [Int64: [ScannedFile]] = [:]
        for file in scanned {
            let size = Self.fileSize(for: file.url)
            bySize[size, default: []].append(file)
        }

        var candidates: [CleanUpCandidate] = []
        for (size, filesWithSameSize) in bySize where filesWithSameSize.count >= 2 {
            var byHash: [String: [ScannedFile]] = [:]
            for file in filesWithSameSize {
                let hash = try Self.sha256Hex(for: file.url)
                byHash[hash, default: []].append(file)
            }

            for (hash, duplicates) in byHash where duplicates.count >= 2 {
                let sorted = duplicates.sorted { lhs, rhs in
                    let lhsDate = Self.modificationDate(for: lhs.url) ?? .distantFuture
                    let rhsDate = Self.modificationDate(for: rhs.url) ?? .distantFuture
                    if lhsDate != rhsDate {
                        return lhsDate < rhsDate
                    }
                    return lhs.relativePath < rhs.relativePath
                }

                guard let original = sorted.first else { continue }
                for duplicate in sorted.dropFirst() {
                    candidates.append(
                        CleanUpCandidate(
                            kind: .exactDuplicate(
                                originalURL: original.url,
                                duplicateURL: duplicate.url,
                                sha256: hash,
                                fileSize: size
                            )
                        )
                    )
                }
            }
        }

        return candidates.sorted { $0.fileURL.path < $1.fileURL.path }
    }

    /// Plans `SuggestedOperation`s that move exact duplicate copies into `<rootURL>/Duplicates/`
    /// so `FileOperationService` can move them safely with full undo logging (never deleting).
    public func planDuplicateMoves(in directoryURL: URL, rootURL: URL) throws -> [SuggestedOperation] {
        let duplicates = try findExactDuplicates(in: directoryURL)
        return planDuplicateMoves(from: duplicates, rootURL: rootURL)
    }

    /// Converts `.exactDuplicate` candidates into `SuggestedOperation`s targeting `<rootURL>/Duplicates/`.
    public nonisolated func planDuplicateMoves(
        from candidates: [CleanUpCandidate],
        rootURL: URL
    ) -> [SuggestedOperation] {
        let duplicatesFolder = rootURL
            .standardizedFileURL
            .appendingPathComponent("Duplicates", isDirectory: true)

        var operations: [SuggestedOperation] = []
        for candidate in candidates {
            guard case .exactDuplicate(_, let duplicateURL, _, _) = candidate.kind else {
                continue
            }
            let fileName = duplicateURL.lastPathComponent
            let destinationURL = duplicatesFolder.appendingPathComponent(fileName, isDirectory: false)
            operations.append(
                SuggestedOperation(
                    sourceURL: duplicateURL,
                    destinationURL: destinationURL,
                    oldName: fileName,
                    newName: fileName,
                    destinationFolderName: "Duplicates"
                )
            )
        }
        return operations
    }

    // MARK: - Helpers

    private struct InstalledApp {
        let displayName: String
        let normalizedName: String
        let url: URL
    }

    private static func installedApps(in applicationsDirectoryURL: URL) -> [InstalledApp] {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(
            at: applicationsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries.compactMap { url in
            guard url.pathExtension.lowercased() == "app" else { return nil }
            let displayName = url.deletingPathExtension().lastPathComponent
            let normalized = normalizeAppToken(displayName)
            guard !normalized.isEmpty else { return nil }
            return InstalledApp(displayName: displayName, normalizedName: normalized, url: url)
        }
    }

    private static func normalizeAppToken(_ raw: String) -> String {
        let stripped = raw
            .lowercased()
            .replacingOccurrences(of: #"\b\d+(?:\.\d+)+\b"#, with: "", options: .regularExpression)
        let scalars = stripped.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func fileSize(for url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private static func modificationDate(for url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate
    }

    private static func ageInDays(for url: URL, referenceDate: Date) -> Int {
        let date = modificationDate(for: url) ?? referenceDate
        let interval = max(0, referenceDate.timeIntervalSince(date))
        return Int(interval / 86_400)
    }

    private static func untouchedAgeInDays(for url: URL, referenceDate: Date) -> Int {
        let values = try? url.resourceValues(forKeys: [.contentAccessDateKey, .contentModificationDateKey])
        let accessDate = values?.contentAccessDate
        let modDate = values?.contentModificationDate
        let latest = [accessDate, modDate].compactMap { $0 }.max() ?? referenceDate
        let interval = max(0, referenceDate.timeIntervalSince(latest))
        return Int(interval / 86_400)
    }

    private static func sha256Hex(for url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 64 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
