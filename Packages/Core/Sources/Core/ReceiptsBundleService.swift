import Foundation
import PDFKit

public enum ReceiptsBundleError: Error, LocalizedError, Sendable {
    case noMatchingFiles(periodLabel: String)
    case zipFailed(exitCode: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .noMatchingFiles(let periodLabel):
            return "No receipt or invoice files found for \(periodLabel)."
        case .zipFailed(let exitCode, let message):
            return "Creating zip archive failed (exit \(exitCode)): \(message)"
        }
    }
}

/// Time period for bundling receipts and invoices.
public enum BundlePeriod: Hashable, Sendable {
    case month(year: Int, month: Int)
    case indianFinancialYear(startYear: Int)

    public var label: String {
        switch self {
        case .month(let year, let month):
            return String(format: "%04d-%02d", year, month)
        case .indianFinancialYear(let startYear):
            let endShort = (startYear + 1) % 100
            return String(format: "FY %04d-%02d", startYear, endShort)
        }
    }

    public func dateInterval(calendar: Calendar = .current) -> DateInterval? {
        switch self {
        case .month(let year, let month):
            var startComponents = DateComponents()
            startComponents.year = year
            startComponents.month = month
            startComponents.day = 1
            startComponents.hour = 0
            startComponents.minute = 0
            startComponents.second = 0
            guard let start = calendar.date(from: startComponents),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) else {
                return nil
            }
            return DateInterval(start: start, end: end)

        case .indianFinancialYear(let startYear):
            var startComponents = DateComponents()
            startComponents.year = startYear
            startComponents.month = 4
            startComponents.day = 1
            startComponents.hour = 0
            startComponents.minute = 0
            startComponents.second = 0
            guard let start = calendar.date(from: startComponents),
                  let end = calendar.date(byAdding: .year, value: 1, to: start) else {
                return nil
            }
            return DateInterval(start: start, end: end)
        }
    }
}

public struct ReceiptsBundleResult: Equatable, Sendable {
    public let archiveURL: URL
    public let includedFiles: [URL]
    public let periodLabel: String

    public init(archiveURL: URL, includedFiles: [URL], periodLabel: String) {
        self.archiveURL = archiveURL
        self.includedFiles = includedFiles
        self.periodLabel = periodLabel
    }
}

/// Collects receipt and invoice files for a given month or Indian financial year
/// and packages them into a `.zip` archive without modifying or deleting the originals.
public struct ReceiptsBundleService: Sendable {
    private static let defaultKeywords: [String] = [
        "receipt",
        "invoice",
        "bill",
        "tax"
    ]

    public init() {}

    /// Collects matching receipt/invoice files within `period`.
    public func collectFiles(
        in sourceDirectoryURL: URL,
        period: BundlePeriod,
        calendar: Calendar = .current
    ) throws -> [URL] {
        guard let interval = period.dateInterval(calendar: calendar) else {
            return []
        }

        let scanned = try DirectoryScanner().scan(rootURL: sourceDirectoryURL)
        var matched: [URL] = []

        let detector = SensitiveDetector()
        for file in scanned {
            guard Self.isReceiptOrInvoice(file) else { continue }
            if Self.isSensitiveDocument(file, detector: detector) {
                continue
            }
            guard let date = Self.effectiveDate(for: file.url) else { continue }
            // DateInterval.contains(date) is inclusive of start and exclusive of end when using DateInterval?
            // Note: DateInterval.contains checks start <= date && date <= end; use half-open [start, end)
            if date >= interval.start && date < interval.end {
                matched.append(file.url)
            }
        }

        return matched
    }

    /// Collects receipt/invoice files for `period` and creates a `.zip` archive in `destinationDirectoryURL`.
    /// Originals are never modified or deleted.
    public func createBundle(
        from sourceDirectoryURL: URL,
        period: BundlePeriod,
        destinationDirectoryURL: URL,
        archiveName: String? = nil,
        calendar: Calendar = .current
    ) throws -> ReceiptsBundleResult {
        let files = try collectFiles(in: sourceDirectoryURL, period: period, calendar: calendar)
        guard !files.isEmpty else {
            throw ReceiptsBundleError.noMatchingFiles(periodLabel: period.label)
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destinationDirectoryURL, withIntermediateDirectories: true)

        let baseName = archiveName ?? "Receipts-\(period.label)"
        let cleanBaseName = baseName.hasSuffix(".zip") ? String(baseName.dropLast(4)) : baseName
        let desiredZipURL = destinationDirectoryURL
            .appendingPathComponent("\(cleanBaseName).zip", isDirectory: false)
        let archiveURL = Self.uniqueZipURL(for: desiredZipURL, fileManager: fileManager)

        // Stage copies in a temporary directory so `/usr/bin/zip` stores clean relative paths
        // and never touches the original files.
        let stagingDir = fileManager.temporaryDirectory
            .appendingPathComponent("dewey-bundle-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            try? fileManager.removeItem(at: stagingDir)
        }

        let standardizedSource = sourceDirectoryURL.standardizedFileURL.path
        for fileURL in files {
            let standardizedFile = fileURL.standardizedFileURL.path
            let relativePath: String
            if standardizedFile.hasPrefix(standardizedSource + "/") {
                relativePath = String(standardizedFile.dropFirst(standardizedSource.count + 1))
            } else {
                relativePath = fileURL.lastPathComponent
            }

            let stagedFileURL = stagingDir.appendingPathComponent(relativePath, isDirectory: false)
            try fileManager.createDirectory(
                at: stagedFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileManager.copyItem(at: fileURL, to: stagedFileURL)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = stagingDir
        process.arguments = ["-r", "-q", archiveURL.path, "."]

        let errorPipe = Pipe()
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errMessage = String(data: errData, encoding: .utf8) ?? ""
            throw ReceiptsBundleError.zipFailed(exitCode: process.terminationStatus, message: errMessage)
        }

        return ReceiptsBundleResult(
            archiveURL: archiveURL,
            includedFiles: files,
            periodLabel: period.label
        )
    }

    private static func isSensitiveDocument(_ file: ScannedFile, detector: SensitiveDetector) -> Bool {
        var text = ""
        if file.fileExtension.lowercased() == "pdf", let doc = PDFDocument(url: file.url) {
            let pageLimit = min(doc.pageCount, 3)
            for idx in 0..<pageLimit {
                if let pageText = doc.page(at: idx)?.string {
                    text += pageText + "\n"
                }
            }
        } else if let data = try? Data(contentsOf: file.url, options: .mappedIfSafe) {
            let prefix = data.prefix(8_000)
            text = String(data: prefix, encoding: .utf8) ?? ""
        }
        return detector.detect(in: text, fileName: file.fileName).isSensitive
    }

    private static func isReceiptOrInvoice(_ file: ScannedFile) -> Bool {
        let loweredPath = file.relativePath.lowercased()
        let loweredName = file.fileName.lowercased()
        return defaultKeywords.contains { keyword in
            loweredName.contains(keyword) || loweredPath.contains(keyword)
        }
    }

    private static func effectiveDate(for url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        return values?.contentModificationDate ?? values?.creationDate
    }

    private static func uniqueZipURL(for desiredURL: URL, fileManager: FileManager) -> URL {
        if !fileManager.fileExists(atPath: desiredURL.path) {
            return desiredURL
        }
        let parent = desiredURL.deletingLastPathComponent()
        let stem = desiredURL.deletingPathExtension().lastPathComponent
        var index = 2
        while true {
            let candidate = parent.appendingPathComponent("\(stem) (\(index)).zip", isDirectory: false)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }
}
