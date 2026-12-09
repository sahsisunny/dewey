import Foundation
import SQLite3

public enum UndoLogError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open undo log database: \(msg)"
        case .prepareFailed(let msg): return "Failed to prepare SQL statement: \(msg)"
        case .stepFailed(let msg): return "Failed to execute SQL statement: \(msg)"
        }
    }
}

public actor UndoLogStore {
    private let databaseURL: URL
    nonisolated(unsafe) private var db: OpaquePointer?

    public init(databaseURL: URL) throws {
        self.databaseURL = databaseURL
        let parentDir = databaseURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(databaseURL.path, &handle, flags, nil) != SQLITE_OK {
            let message = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown error"
            if let handle { sqlite3_close(handle) }
            throw UndoLogError.openFailed(message)
        }
        self.db = handle
        try Self.createSchema(db: handle!)
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private static func createSchema(db: OpaquePointer) throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS file_operations (
            id TEXT PRIMARY KEY,
            batch_id TEXT NOT NULL,
            seq INTEGER NOT NULL,
            source_path TEXT NOT NULL,
            destination_path TEXT NOT NULL,
            original_name TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at REAL NOT NULL,
            completed_at REAL,
            undone_at REAL
        );
        CREATE INDEX IF NOT EXISTS idx_file_ops_status_created
            ON file_operations (status, created_at DESC, seq DESC);
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? "Unknown schema error"
            sqlite3_free(errMsg)
            throw UndoLogError.stepFailed(message)
        }
    }

    public func recordIntent(
        id: UUID,
        batchID: UUID,
        sequence: Int,
        sourcePath: String,
        destinationPath: String,
        originalName: String,
        createdAt: Date = Date()
    ) throws {
        guard let db else { return }
        let sql = """
        INSERT INTO file_operations (
            id, batch_id, seq, source_path, destination_path, original_name, status, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: id.uuidString)
        bindText(stmt, index: 2, value: batchID.uuidString)
        sqlite3_bind_int(stmt, 3, Int32(sequence))
        bindText(stmt, index: 4, value: sourcePath)
        bindText(stmt, index: 5, value: destinationPath)
        bindText(stmt, index: 6, value: originalName)
        bindText(stmt, index: 7, value: OperationStatus.intent.rawValue)
        sqlite3_bind_double(stmt, 8, createdAt.timeIntervalSince1970)

        if sqlite3_step(stmt) != SQLITE_DONE {
            throw UndoLogError.stepFailed(lastErrorMessage())
        }
    }

    public func markCompleted(id: UUID, completedAt: Date = Date()) throws {
        guard let db else { return }
        let sql = """
        UPDATE file_operations
        SET status = ?, completed_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: OperationStatus.completed.rawValue)
        sqlite3_bind_double(stmt, 2, completedAt.timeIntervalSince1970)
        bindText(stmt, index: 3, value: id.uuidString)

        if sqlite3_step(stmt) != SQLITE_DONE {
            throw UndoLogError.stepFailed(lastErrorMessage())
        }
    }

    public func markUndone(id: UUID, undoneAt: Date = Date()) throws {
        guard let db else { return }
        let sql = """
        UPDATE file_operations
        SET status = ?, undone_at = ?
        WHERE id = ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: OperationStatus.undone.rawValue)
        sqlite3_bind_double(stmt, 2, undoneAt.timeIntervalSince1970)
        bindText(stmt, index: 3, value: id.uuidString)

        if sqlite3_step(stmt) != SQLITE_DONE {
            throw UndoLogError.stepFailed(lastErrorMessage())
        }
    }

    public func deleteIntent(id: UUID) throws {
        guard let db else { return }
        let sql = "DELETE FROM file_operations WHERE id = ? AND status = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: id.uuidString)
        bindText(stmt, index: 2, value: OperationStatus.intent.rawValue)

        if sqlite3_step(stmt) != SQLITE_DONE {
            throw UndoLogError.stepFailed(lastErrorMessage())
        }
    }

    public func unfinishedIntents() throws -> [FileOperationRecord] {
        guard let db else { return [] }
        let sql = """
        SELECT id, batch_id, seq, source_path, destination_path, original_name, status, created_at, completed_at, undone_at
        FROM file_operations
        WHERE status = ?
        ORDER BY created_at ASC, seq ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: OperationStatus.intent.rawValue)

        var records: [FileOperationRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let record = Self.readRecord(from: stmt) {
                records.append(record)
            }
        }
        return records
    }

    public func peekLastCompletedBatch() throws -> (batchID: UUID, records: [FileOperationRecord])? {
        guard let db else { return nil }

        let latestBatchSQL = """
        SELECT batch_id FROM file_operations
        WHERE status = ?
        ORDER BY created_at DESC, rowid DESC
        LIMIT 1;
        """
        var batchStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, latestBatchSQL, -1, &batchStmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(batchStmt) }

        bindText(batchStmt, index: 1, value: OperationStatus.completed.rawValue)

        guard sqlite3_step(batchStmt) == SQLITE_ROW,
              let batchCString = sqlite3_column_text(batchStmt, 0),
              let batchID = UUID(uuidString: String(cString: batchCString)) else {
            return nil
        }

        let recordsSQL = """
        SELECT id, batch_id, seq, source_path, destination_path, original_name, status, created_at, completed_at, undone_at
        FROM file_operations
        WHERE batch_id = ? AND status = ?
        ORDER BY seq DESC;
        """
        var recStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, recordsSQL, -1, &recStmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(recStmt) }

        bindText(recStmt, index: 1, value: batchID.uuidString)
        bindText(recStmt, index: 2, value: OperationStatus.completed.rawValue)

        var records: [FileOperationRecord] = []
        while sqlite3_step(recStmt) == SQLITE_ROW {
            if let record = Self.readRecord(from: recStmt) {
                records.append(record)
            }
        }
        return (batchID, records)
    }

    public func canUndo() throws -> Bool {
        try peekLastCompletedBatch() != nil
    }

    public func allRecords() throws -> [FileOperationRecord] {
        guard let db else { return [] }
        let sql = """
        SELECT id, batch_id, seq, source_path, destination_path, original_name, status, created_at, completed_at, undone_at
        FROM file_operations
        ORDER BY created_at ASC, seq ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw UndoLogError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        var records: [FileOperationRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let record = Self.readRecord(from: stmt) {
                records.append(record)
            }
        }
        return records
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT)
    }

    private func lastErrorMessage() -> String {
        db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "Unknown SQLite error"
    }

    private static func readRecord(from stmt: OpaquePointer?) -> FileOperationRecord? {
        guard let idCStr = sqlite3_column_text(stmt, 0),
              let batchCStr = sqlite3_column_text(stmt, 1),
              let srcCStr = sqlite3_column_text(stmt, 3),
              let dstCStr = sqlite3_column_text(stmt, 4),
              let origCStr = sqlite3_column_text(stmt, 5),
              let statusCStr = sqlite3_column_text(stmt, 6),
              let id = UUID(uuidString: String(cString: idCStr)),
              let batchID = UUID(uuidString: String(cString: batchCStr)),
              let status = OperationStatus(rawValue: String(cString: statusCStr)) else {
            return nil
        }
        let seq = Int(sqlite3_column_int(stmt, 2))
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 7))
        let completedAt: Date? = sqlite3_column_type(stmt, 8) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        let undoneAt: Date? = sqlite3_column_type(stmt, 9) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))

        return FileOperationRecord(
            id: id,
            batchID: batchID,
            sequence: seq,
            sourcePath: String(cString: srcCStr),
            destinationPath: String(cString: dstCStr),
            originalName: String(cString: origCStr),
            status: status,
            createdAt: createdAt,
            completedAt: completedAt,
            undoneAt: undoneAt
        )
    }
}
