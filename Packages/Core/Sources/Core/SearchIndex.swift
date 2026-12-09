import Foundation
import NaturalLanguage
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SearchIndexError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message):
            return "Failed to open search index database: \(message)"
        case .prepareFailed(let message):
            return "Failed to prepare search SQL statement: \(message)"
        case .stepFailed(let message):
            return "Failed to execute search SQL statement: \(message)"
        }
    }
}

public struct SearchDocument: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let path: String
    public let fileName: String
    public let kind: String
    public let category: String
    public let sender: String
    public let snippet: String
    public let isSensitive: Bool

    public init(
        id: String = UUID().uuidString,
        path: String,
        fileName: String,
        kind: String,
        category: String,
        sender: String = "",
        snippet: String = "",
        isSensitive: Bool = false
    ) {
        self.id = id
        self.path = path
        self.fileName = fileName
        self.kind = kind
        self.category = category
        self.sender = sender
        self.snippet = snippet
        self.isSensitive = isSensitive
    }
}

public struct SearchResult: Identifiable, Hashable, Codable, Sendable {
    public var id: String { path }
    public let path: String
    public let fileName: String
    public let kind: String
    public let category: String
    public let snippet: String
    public let score: Double

    public init(
        path: String,
        fileName: String,
        kind: String,
        category: String,
        snippet: String,
        score: Double
    ) {
        self.path = path
        self.fileName = fileName
        self.kind = kind
        self.category = category
        self.snippet = snippet
        self.score = score
    }
}

/// SQLite3 FTS5-backed local search index with optional NaturalLanguage semantic boost.
/// Enforces the P0 privacy invariant: sensitive documents are never indexed or returned.
public actor SearchIndex {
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
            throw SearchIndexError.openFailed(message)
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
        CREATE VIRTUAL TABLE IF NOT EXISTS search_fts USING fts5(
            doc_id UNINDEXED,
            path,
            file_name,
            kind,
            category,
            sender,
            snippet,
            tokenize = 'unicode61'
        );
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let message = errMsg.map { String(cString: $0) } ?? "Unknown schema error"
            sqlite3_free(errMsg)
            throw SearchIndexError.stepFailed(message)
        }
    }

    /// Indexes a document unless `document.isSensitive` is true.
    /// Sensitive documents are always refused and removed if previously indexed.
    public func index(document: SearchDocument) throws {
        try deleteExisting(id: document.id, path: document.path)

        // CRITICAL P0: Sensitive/private documents must NEVER be indexed.
        guard !document.isSensitive else {
            return
        }

        guard let db else { return }
        let sql = """
        INSERT INTO search_fts (
            doc_id, path, file_name, kind, category, sender, snippet
        ) VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SearchIndexError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: document.id)
        bindText(stmt, index: 2, value: document.path)
        bindText(stmt, index: 3, value: document.fileName)
        bindText(stmt, index: 4, value: document.kind)
        bindText(stmt, index: 5, value: document.category)
        bindText(stmt, index: 6, value: document.sender)
        bindText(stmt, index: 7, value: document.snippet)

        if sqlite3_step(stmt) != SQLITE_DONE {
            throw SearchIndexError.stepFailed(lastErrorMessage())
        }
    }

    public func remove(path: String) throws {
        guard let db else { return }
        let sql = "DELETE FROM search_fts WHERE path = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SearchIndexError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: path)
        if sqlite3_step(stmt) != SQLITE_DONE {
            throw SearchIndexError.stepFailed(lastErrorMessage())
        }
    }

    public func indexedDocumentCount() throws -> Int {
        guard let db else { return 0 }
        let sql = "SELECT COUNT(*) FROM search_fts;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SearchIndexError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        if sqlite3_step(stmt) == SQLITE_ROW {
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return 0
    }

    public func search(query: String, limit: Int = 25) throws -> [SearchResult] {
        let queryTokens = Self.tokenize(query)
        guard !queryTokens.isEmpty, limit > 0, let db else {
            return []
        }

        let embedding = NLEmbedding.wordEmbedding(for: .english)
        var ftsTerms = queryTokens.map { "\"\($0)\"*" }
        if let embedding {
            for token in queryTokens {
                let neighbors = embedding.neighbors(for: token, maximumCount: 2)
                for (neighbor, _) in neighbors {
                    let cleanNeighbor = Self.tokenize(neighbor)
                    for part in cleanNeighbor {
                        ftsTerms.append("\"\(part)\"*")
                    }
                }
            }
        }

        // Deduplicate while preserving order
        var seenTerms = Set<String>()
        let uniqueTerms = ftsTerms.filter { seenTerms.insert($0).inserted }
        let matchExpression = uniqueTerms.joined(separator: " OR ")

        let sql = """
        SELECT path, file_name, kind, category, snippet, -bm25(search_fts) AS rank
        FROM search_fts
        WHERE search_fts MATCH ?
        ORDER BY rank DESC
        LIMIT ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SearchIndexError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: matchExpression)
        sqlite3_bind_int(stmt, 2, Int32(max(limit * 2, limit)))

        var results: [SearchResult] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let path = columnText(stmt, index: 0)
            let fileName = columnText(stmt, index: 1)
            let kind = columnText(stmt, index: 2)
            let category = columnText(stmt, index: 3)
            let snippet = columnText(stmt, index: 4)
            let bm25Score = sqlite3_column_double(stmt, 5)
            let semanticBoost = Self.computeSemanticBoost(
                queryTokens: queryTokens,
                candidateText: "\(fileName) \(category) \(snippet)",
                embedding: embedding
            )
            results.append(
                SearchResult(
                    path: path,
                    fileName: fileName,
                    kind: kind,
                    category: category,
                    snippet: snippet,
                    score: bm25Score + semanticBoost
                )
            )
        }

        return results
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }

    private func deleteExisting(id: String, path: String) throws {
        guard let db else { return }
        let sql = "DELETE FROM search_fts WHERE doc_id = ? OR path = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw SearchIndexError.prepareFailed(lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }

        bindText(stmt, index: 1, value: id)
        bindText(stmt, index: 2, value: path)

        if sqlite3_step(stmt) != SQLITE_DONE {
            throw SearchIndexError.stepFailed(lastErrorMessage())
        }
    }

    private static func tokenize(_ text: String) -> [String] {
        text
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func computeSemanticBoost(
        queryTokens: [String],
        candidateText: String,
        embedding: NLEmbedding?
    ) -> Double {
        guard let embedding else { return 0.0 }
        let candidateTokens = Array(Set(tokenize(candidateText)))
        guard !candidateTokens.isEmpty else { return 0.0 }

        var totalSimilarity = 0.0
        var comparisons = 0
        for q in queryTokens {
            var bestForToken = 0.0
            for c in candidateTokens {
                if q == c {
                    bestForToken = 1.0
                    break
                }
                let distance = embedding.distance(between: q, and: c)
                if distance.isFinite, distance < 2.0 {
                    let similarity = max(0.0, 1.0 - (distance / 2.0))
                    if similarity > bestForToken {
                        bestForToken = similarity
                    }
                }
            }
            totalSimilarity += bestForToken
            comparisons += 1
        }
        guard comparisons > 0 else { return 0.0 }
        return (totalSimilarity / Double(comparisons)) * 0.5
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        sqlite3_bind_text(stmt, index, value, -1, sqliteTransient)
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String {
        guard let cString = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cString)
    }

    private func lastErrorMessage() -> String {
        guard let db else { return "Database handle unavailable" }
        return String(cString: sqlite3_errmsg(db))
    }
}
