import AppIntents
import Foundation

public enum DeweyIntentError: Error, LocalizedError, Sendable {
    case invalidFolderPath(String)
    case downloadsDirectoryUnavailable

    public var errorDescription: String? {
        switch self {
        case .invalidFolderPath(let path):
            return "Folder does not exist or is not a directory: \(path)"
        case .downloadsDirectoryUnavailable:
            return "Could not locate the Downloads directory."
        }
    }
}

private enum DeweyIntentPaths {
    static var appSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Dewey", isDirectory: true)
    }

    static var undoDatabaseURL: URL {
        appSupportDirectory.appendingPathComponent("undo.sqlite")
    }

    static var searchDatabaseURL: URL {
        appSupportDirectory.appendingPathComponent("search.sqlite")
    }
}

public struct SortFolderIntent: AppIntent {
    public static let title: LocalizedStringResource = "Sort Folder"
    public static let description = IntentDescription("Scans and organizes files in the specified folder.")

    @Parameter(title: "Folder Path")
    public var folderPath: String

    @Parameter(title: "Dry Run", default: true)
    public var dryRun: Bool

    public init() {}

    public init(folderPath: String, dryRun: Bool = true) {
        self.folderPath = folderPath
        self.dryRun = dryRun
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let rootURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw DeweyIntentError.invalidFolderPath(folderPath)
        }

        let scanned = try DirectoryScanner().scan(rootURL: rootURL)
        let suggester = StubNameSuggester()
        var operations: [SuggestedOperation] = []
        for file in scanned {
            operations.append(try await suggester.suggest(for: file, rootURL: rootURL))
        }

        let undoStore = try UndoLogStore(databaseURL: DeweyIntentPaths.undoDatabaseURL)
        let service = FileOperationService(undoLogStore: undoStore)
        let result = try await service.apply(operations: operations, dryRun: dryRun)

        let summary = dryRun
            ? "Planned \(result.plannedOperations.count) file operations (dry run)."
            : "Organized \(result.appliedCount) files."
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

public struct SortDownloadsIntent: AppIntent {
    public static let title: LocalizedStringResource = "Sort Downloads"
    public static let description = IntentDescription("Scans and organizes files in your Downloads folder.")

    @Parameter(title: "Dry Run", default: true)
    public var dryRun: Bool

    public init() {}

    public init(dryRun: Bool = true) {
        self.dryRun = dryRun
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let downloadsURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw DeweyIntentError.downloadsDirectoryUnavailable
        }

        let scanned = try DirectoryScanner().scan(rootURL: downloadsURL)
        let suggester = StubNameSuggester()
        var operations: [SuggestedOperation] = []
        for file in scanned {
            operations.append(try await suggester.suggest(for: file, rootURL: downloadsURL))
        }

        let undoStore = try UndoLogStore(databaseURL: DeweyIntentPaths.undoDatabaseURL)
        let service = FileOperationService(undoLogStore: undoStore)
        let result = try await service.apply(operations: operations, dryRun: dryRun)

        let summary = dryRun
            ? "Planned \(result.plannedOperations.count) Downloads operations (dry run)."
            : "Organized \(result.appliedCount) files in Downloads."
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

public struct FindFilesIntent: AppIntent {
    public static let title: LocalizedStringResource = "Find Files"
    public static let description = IntentDescription("Searches Dewey's local file index.")

    @Parameter(title: "Query")
    public var query: String

    @Parameter(title: "Limit", default: 10)
    public var limit: Int

    public init() {}

    public init(query: String, limit: Int = 10) {
        self.query = query
        self.limit = limit
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<[String]> & ProvidesDialog {
        let index = try SearchIndex(databaseURL: DeweyIntentPaths.searchDatabaseURL)
        let results = try await index.search(query: query, limit: max(1, limit))
        let paths = results.map(\.path)
        let summary = paths.isEmpty
            ? "No matching files found for \"\(query)\"."
            : "Found \(paths.count) matching files."
        return .result(value: paths, dialog: IntentDialog(stringLiteral: summary))
    }
}

public struct UndoLastBatchIntent: AppIntent {
    public static let title: LocalizedStringResource = "Undo Last Batch"
    public static let description = IntentDescription("Reverts the most recent batch of file moves and renames.")

    @Parameter(title: "Confirm Undo", default: true)
    public var confirm: Bool

    public init() {}

    public init(confirm: Bool = true) {
        self.confirm = confirm
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard confirm else {
            let cancelled = "Undo cancelled."
            return .result(value: cancelled, dialog: IntentDialog(stringLiteral: cancelled))
        }

        let undoStore = try UndoLogStore(databaseURL: DeweyIntentPaths.undoDatabaseURL)
        let service = FileOperationService(undoLogStore: undoStore)
        let undoResult = try await service.undoLastBatch()
        let summary = "Undid \(undoResult.undoneCount) file operations (\(undoResult.conflicts.count) conflicts)."
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}
