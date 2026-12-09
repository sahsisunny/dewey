import Foundation

public struct ScannedFile: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let relativePath: String
    public let fileName: String
    public let fileExtension: String

    public init(
        id: UUID = UUID(),
        url: URL,
        relativePath: String,
        fileName: String,
        fileExtension: String
    ) {
        self.id = id
        self.url = url
        self.relativePath = relativePath
        self.fileName = fileName
        self.fileExtension = fileExtension
    }
}

public struct SuggestedOperation: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let destinationURL: URL
    public let oldName: String
    public let newName: String
    public let destinationFolderName: String

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        destinationURL: URL,
        oldName: String,
        newName: String,
        destinationFolderName: String
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.destinationURL = destinationURL
        self.oldName = oldName
        self.newName = newName
        self.destinationFolderName = destinationFolderName
    }
}

public enum OperationStatus: String, Codable, Hashable, Sendable {
    case intent
    case completed
    case undone
}

public struct FileOperationRecord: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let batchID: UUID
    public let sequence: Int
    public let sourcePath: String
    public let destinationPath: String
    public let originalName: String
    public let status: OperationStatus
    public let createdAt: Date
    public let completedAt: Date?
    public let undoneAt: Date?

    public init(
        id: UUID = UUID(),
        batchID: UUID,
        sequence: Int,
        sourcePath: String,
        destinationPath: String,
        originalName: String,
        status: OperationStatus,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        undoneAt: Date? = nil
    ) {
        self.id = id
        self.batchID = batchID
        self.sequence = sequence
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.originalName = originalName
        self.status = status
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.undoneAt = undoneAt
    }
}

public struct OperationBatchResult: Equatable, Sendable {
    public let batchID: UUID?
    public let isDryRun: Bool
    public let plannedOperations: [SuggestedOperation]
    public let appliedCount: Int

    public init(
        batchID: UUID?,
        isDryRun: Bool,
        plannedOperations: [SuggestedOperation],
        appliedCount: Int
    ) {
        self.batchID = batchID
        self.isDryRun = isDryRun
        self.plannedOperations = plannedOperations
        self.appliedCount = appliedCount
    }
}

public enum UndoConflictReason: String, Equatable, Sendable {
    case destinationOccupied
    case movedFileMissing
}

public struct UndoConflict: Identifiable, Equatable, Sendable {
    public var id: UUID { record.id }
    public let record: FileOperationRecord
    public let reason: UndoConflictReason

    public init(record: FileOperationRecord, reason: UndoConflictReason) {
        self.record = record
        self.reason = reason
    }
}

public enum UndoConflictResolution: Equatable, Sendable {
    case restoreWithNumberedName
    case chooseLocation(URL)
    case skip
}

public struct UndoBatchResult: Equatable, Sendable {
    public let undoneCount: Int
    public let skippedCount: Int
    public let conflicts: [UndoConflict]

    public init(undoneCount: Int, skippedCount: Int, conflicts: [UndoConflict]) {
        self.undoneCount = undoneCount
        self.skippedCount = skippedCount
        self.conflicts = conflicts
    }
}

public struct ReconciliationReport: Equatable, Sendable {
    public let completedRecoveredCount: Int
    public let unstartedCleanedCount: Int

    public init(completedRecoveredCount: Int, unstartedCleanedCount: Int) {
        self.completedRecoveredCount = completedRecoveredCount
        self.unstartedCleanedCount = unstartedCleanedCount
    }
}
