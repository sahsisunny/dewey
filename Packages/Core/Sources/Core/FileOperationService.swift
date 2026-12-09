import Foundation

public enum FileOperationError: Error, LocalizedError, Sendable {
    case sourceMissing(String)
    case crossVolumeMoveNotSupported(source: String, destination: String)
    case nothingToUndo

    public var errorDescription: String? {
        switch self {
        case .sourceMissing(let path):
            return "Source file does not exist: \(path)"
        case .crossVolumeMoveNotSupported(let source, let destination):
            return "Cross-volume move is not supported in v1: \(source) -> \(destination)"
        case .nothingToUndo:
            return "There are no operations to undo."
        }
    }
}

public protocol FileSystemOperations: Sendable {
    func createDirectory(at url: URL) throws
    func moveItem(at srcURL: URL, to dstURL: URL) throws
}

public struct DefaultFileSystemOperations: FileSystemOperations {
    public init() {}

    public func createDirectory(at url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func moveItem(at srcURL: URL, to dstURL: URL) throws {
        try FileManager.default.moveItem(at: srcURL, to: dstURL)
    }
}

/// Safe file rename/move service.
/// Writes an intent record before acting and a completion record after, never deletes or overwrites,
/// resolves collisions with " (2)", " (3)", enforces same-volume moves, and reconciles unfinished intents on launch.
public actor FileOperationService {
    private let undoLogStore: UndoLogStore
    private let fileSystem: any FileSystemOperations

    public init(
        undoLogStore: UndoLogStore,
        fileSystem: any FileSystemOperations = DefaultFileSystemOperations()
    ) {
        self.undoLogStore = undoLogStore
        self.fileSystem = fileSystem
    }

    public func reconcileUnfinishedIntents() async throws -> ReconciliationReport {
        let intents = try await undoLogStore.unfinishedIntents()
        let fileManager = FileManager.default
        var recovered = 0
        var cleaned = 0

        for intent in intents {
            let srcExists = fileManager.fileExists(atPath: intent.sourcePath)
            let dstExists = fileManager.fileExists(atPath: intent.destinationPath)

            if !srcExists && dstExists {
                try await undoLogStore.markCompleted(id: intent.id)
                recovered += 1
            } else if srcExists && !dstExists {
                try await undoLogStore.deleteIntent(id: intent.id)
                cleaned += 1
            }
        }

        return ReconciliationReport(
            completedRecoveredCount: recovered,
            unstartedCleanedCount: cleaned
        )
    }

    public func plan(operations: [SuggestedOperation]) throws -> [SuggestedOperation] {
        let fileManager = FileManager.default
        var reservedPaths = Set<String>()
        var planned: [SuggestedOperation] = []

        for op in operations {
            let srcURL = op.sourceURL.standardizedFileURL
            let desiredDstURL = op.destinationURL.standardizedFileURL
            if srcURL == desiredDstURL {
                continue
            }

            guard fileManager.fileExists(atPath: srcURL.path) else {
                throw FileOperationError.sourceMissing(srcURL.path)
            }

            try verifySameVolume(sourceURL: srcURL, destinationURL: desiredDstURL, fileManager: fileManager)

            let resolvedDstURL = Self.resolveCollisionURL(
                for: desiredDstURL,
                reservedPaths: &reservedPaths,
                fileManager: fileManager
            )

            planned.append(
                SuggestedOperation(
                    id: op.id,
                    sourceURL: srcURL,
                    destinationURL: resolvedDstURL,
                    oldName: op.oldName,
                    newName: resolvedDstURL.lastPathComponent,
                    destinationFolderName: op.destinationFolderName
                )
            )
        }

        return planned
    }

    public func apply(
        operations: [SuggestedOperation],
        dryRun: Bool,
        onBeforeCompletion: (@Sendable (UUID) async throws -> Void)? = nil
    ) async throws -> OperationBatchResult {
        let planned = try plan(operations: operations)

        if dryRun {
            return OperationBatchResult(
                batchID: nil,
                isDryRun: true,
                plannedOperations: planned,
                appliedCount: 0
            )
        }

        guard !planned.isEmpty else {
            return OperationBatchResult(
                batchID: nil,
                isDryRun: false,
                plannedOperations: [],
                appliedCount: 0
            )
        }

        let batchID = UUID()
        var appliedCount = 0

        for (index, op) in planned.enumerated() {
            let opID = UUID()
            try await undoLogStore.recordIntent(
                id: opID,
                batchID: batchID,
                sequence: index,
                sourcePath: op.sourceURL.path,
                destinationPath: op.destinationURL.path,
                originalName: op.oldName
            )

            let dstDir = op.destinationURL.deletingLastPathComponent()
            do {
                try fileSystem.createDirectory(at: dstDir)
                try fileSystem.moveItem(at: op.sourceURL, to: op.destinationURL)
            } catch {
                try? await undoLogStore.deleteIntent(id: opID)
                throw error
            }

            if let onBeforeCompletion {
                try await onBeforeCompletion(opID)
            }

            try await undoLogStore.markCompleted(id: opID)
            appliedCount += 1
        }

        return OperationBatchResult(
            batchID: batchID,
            isDryRun: false,
            plannedOperations: planned,
            appliedCount: appliedCount
        )
    }

    public func undoLastBatch(
        resolutions: [UUID: UndoConflictResolution] = [:]
    ) async throws -> UndoBatchResult {
        guard let (_, records) = try await undoLogStore.peekLastCompletedBatch() else {
            throw FileOperationError.nothingToUndo
        }

        let fileManager = FileManager.default
        var undoneCount = 0
        var skippedCount = 0
        var conflicts: [UndoConflict] = []

        for record in records {
            let dstExists = fileManager.fileExists(atPath: record.destinationPath)
            guard dstExists else {
                conflicts.append(UndoConflict(record: record, reason: .movedFileMissing))
                continue
            }

            let srcOccupied = fileManager.fileExists(atPath: record.sourcePath)
            if srcOccupied {
                guard let resolution = resolutions[record.id] else {
                    conflicts.append(UndoConflict(record: record, reason: .destinationOccupied))
                    continue
                }

                switch resolution {
                case .skip:
                    try await undoLogStore.markUndone(id: record.id)
                    skippedCount += 1
                case .restoreWithNumberedName:
                    var reserved = Set<String>()
                    let targetURL = Self.resolveCollisionURL(
                        for: URL(fileURLWithPath: record.sourcePath),
                        reservedPaths: &reserved,
                        fileManager: fileManager
                    )
                    try moveBack(from: record.destinationPath, to: targetURL, fileManager: fileManager)
                    try await undoLogStore.markUndone(id: record.id)
                    undoneCount += 1
                case .chooseLocation(let customURL):
                    var reserved = Set<String>()
                    let targetURL = Self.resolveCollisionURL(
                        for: customURL.standardizedFileURL,
                        reservedPaths: &reserved,
                        fileManager: fileManager
                    )
                    try moveBack(from: record.destinationPath, to: targetURL, fileManager: fileManager)
                    try await undoLogStore.markUndone(id: record.id)
                    undoneCount += 1
                }
            } else {
                let targetURL = URL(fileURLWithPath: record.sourcePath)
                try moveBack(from: record.destinationPath, to: targetURL, fileManager: fileManager)
                try await undoLogStore.markUndone(id: record.id)
                undoneCount += 1
            }
        }

        return UndoBatchResult(
            undoneCount: undoneCount,
            skippedCount: skippedCount,
            conflicts: conflicts
        )
    }

    public func canUndo() async throws -> Bool {
        try await undoLogStore.canUndo()
    }

    private func moveBack(from destinationPath: String, to targetURL: URL, fileManager: FileManager) throws {
        let parent = targetURL.deletingLastPathComponent()
        try fileSystem.createDirectory(at: parent)
        try fileSystem.moveItem(at: URL(fileURLWithPath: destinationPath), to: targetURL)
    }

    private func verifySameVolume(sourceURL: URL, destinationURL: URL, fileManager: FileManager) throws {
        let srcValues = try sourceURL.resourceValues(forKeys: [.volumeIdentifierKey])
        let dstAnchor = nearestExistingAncestor(of: destinationURL, fileManager: fileManager)
        let dstValues = try dstAnchor.resourceValues(forKeys: [.volumeIdentifierKey])

        if let srcVol = srcValues.volumeIdentifier as? NSObject,
           let dstVol = dstValues.volumeIdentifier as? NSObject,
           !srcVol.isEqual(dstVol) {
            throw FileOperationError.crossVolumeMoveNotSupported(
                source: sourceURL.path,
                destination: destinationURL.path
            )
        }
    }

    private func nearestExistingAncestor(of url: URL, fileManager: FileManager) -> URL {
        var current = url.deletingLastPathComponent()
        while !fileManager.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
        return current
    }

    static func resolveCollisionURL(
        for desiredURL: URL,
        reservedPaths: inout Set<String>,
        fileManager: FileManager
    ) -> URL {
        let standardized = desiredURL.standardizedFileURL
        if !fileManager.fileExists(atPath: standardized.path) && !reservedPaths.contains(standardized.path) {
            reservedPaths.insert(standardized.path)
            return standardized
        }

        let directory = standardized.deletingLastPathComponent()
        let ext = standardized.pathExtension
        let stem = standardized.deletingPathExtension().lastPathComponent

        var counter = 2
        while true {
            let candidateName = ext.isEmpty ? "\(stem) (\(counter))" : "\(stem) (\(counter)).\(ext)"
            let candidateURL = directory.appendingPathComponent(candidateName, isDirectory: false).standardizedFileURL
            if !fileManager.fileExists(atPath: candidateURL.path) && !reservedPaths.contains(candidateURL.path) {
                reservedPaths.insert(candidateURL.path)
                return candidateURL
            }
            counter += 1
        }
    }
}
