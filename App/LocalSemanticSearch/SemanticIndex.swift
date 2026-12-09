import CryptoKit
import Foundation
import SQLite3

struct SemanticScope: Sendable {
    let server: URL
    let account: String
    let model: String

    var fileName: String {
        let fields = [server.absoluteString, account, model]
        let key = fields.map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".sqlite"
    }
}

actor SemanticIndex {
    struct Photo: Sendable {
        let id: String
        let revision: String
        let metadata: Data
    }

    private let sql: SQLiteConnection

    init(directory: URL, scope: SemanticScope) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var localDirectory = directory
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try localDirectory.setResourceValues(resourceValues)
        sql = try SQLiteConnection(url: directory.appendingPathComponent(scope.fileName))
        try sql.execute("PRAGMA journal_mode = WAL")
        try sql.execute("""
            CREATE TABLE IF NOT EXISTS embeddings (
                id TEXT PRIMARY KEY NOT NULL,
                bucket TEXT NOT NULL,
                revision TEXT NOT NULL,
                metadata BLOB NOT NULL,
                vector BLOB NOT NULL
            )
            """)
        try sql.execute("CREATE INDEX IF NOT EXISTS embeddings_bucket ON embeddings(bucket)")
    }

    func count() throws -> Int {
        try sql.prepare("SELECT COUNT(*) FROM embeddings") { query in
            guard try query.next() else { return 0 }
            return Int(sqlite3_column_int64(query.handle, 0))
        }
    }

    // Call only with a complete, freshly fetched inventory.
    func retainBuckets(_ buckets: Set<String>) throws {
        let obsolete = try sql.prepare("SELECT DISTINCT bucket FROM embeddings") { query in
            var result: [String] = []
            while try query.next() {
                let bucket = query.text(0)
                if !buckets.contains(bucket) { result.append(bucket) }
            }
            return result
        }
        try sql.transaction {
            for bucket in obsolete {
                try Task.checkCancellation()
                try sql.prepare("DELETE FROM embeddings WHERE bucket = ?") { query in
                    try query.bind(bucket, at: 1)
                    _ = try query.next()
                }
            }
        }
    }

    // Remove deleted and superseded embeddings before scheduling inference for the new revisions.
    func reconcile(bucket: String, revisions: [String: String], isComplete: Bool = true) throws -> Set<String> {
        let indexed = try sql.prepare("SELECT id, revision FROM embeddings WHERE bucket = ?") { query in
            try query.bind(bucket, at: 1)
            var entries: [(id: String, revision: String)] = []
            while try query.next() { entries.append((query.text(0), query.text(1))) }
            return entries
        }
        var current: Set<String> = []
        try sql.transaction {
            for entry in indexed {
                try Task.checkCancellation()
                let revision = revisions[entry.id]
                if revision == entry.revision {
                    current.insert(entry.id)
                } else if revision != nil || isComplete {
                    try sql.prepare("DELETE FROM embeddings WHERE id = ?") { query in
                        try query.bind(entry.id, at: 1)
                        _ = try query.next()
                    }
                }
            }
        }
        return current
    }

    func save(_ photo: Photo, bucket: String, vector: SemanticVector) throws {
        try Task.checkCancellation()
        guard vector.values.count == MobileCLIPS2.dimensions else { throw StorageError.invalidVector }
        let bits = vector.values.map { $0.bitPattern.littleEndian }
        let bytes = bits.withUnsafeBytes { Data($0) }
        try sql.prepare("""
            INSERT INTO embeddings(id, bucket, revision, metadata, vector) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET bucket = excluded.bucket, revision = excluded.revision,
                metadata = excluded.metadata, vector = excluded.vector
            """) { query in
                try query.bind(photo.id, at: 1)
                try query.bind(bucket, at: 2)
                try query.bind(photo.revision, at: 3)
                try query.bind(photo.metadata, at: 4)
                try query.bind(bytes, at: 5)
                _ = try query.next()
            }
    }

    func search(
        _ vector: SemanticVector, limit: Int,
        include: @Sendable (String, String) -> Bool = { _, _ in true }
    ) throws -> [Photo] {
        guard limit > 0 else { return [] }
        guard vector.values.count == MobileCLIPS2.dimensions else { throw StorageError.invalidVector }
        return try sql.prepare("SELECT id, revision, metadata, vector FROM embeddings ORDER BY id") { query in
            var ranking: [(score: Float, photo: Photo)] = []
            while try query.next() {
                try Task.checkCancellation()
                let id = query.text(0)
                let revision = query.text(1)
                guard include(id, revision), let embedding = Self.decode(query.blob(3)) else { continue }
                let score = vector.similarity(to: embedding)
                if ranking.count == limit, let worst = ranking.last, score <= worst.score { continue }
                let photo = Photo(id: id, revision: revision, metadata: query.blob(2))
                let position = ranking.firstIndex { score > $0.score } ?? ranking.endIndex
                ranking.insert((score, photo), at: position)
                if ranking.count > limit { ranking.removeLast() }
            }
            return ranking.map(\.photo)
        }
    }

    func clear() throws {
        try sql.execute("DELETE FROM embeddings")
        try sql.execute("VACUUM")
        try sql.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    func remove(_ id: String) throws {
        try sql.prepare("DELETE FROM embeddings WHERE id = ?") { query in
            try query.bind(id, at: 1)
            _ = try query.next()
        }
    }

    private static func decode(_ data: Data) -> SemanticVector? {
        guard data.count == MobileCLIPS2.dimensions * MemoryLayout<UInt32>.size else { return nil }
        let floats = data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: MemoryLayout<UInt32>.size).map { offset in
                let bits = bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                return Float(bitPattern: UInt32(littleEndian: bits))
            }
        }
        return try? SemanticVector(floats)
    }

    enum StorageError: Error {
        case invalidVector
        case sqlite(Int32)
    }
}

/// Access is confined to the actor that owns this connection.
private final class SQLiteConnection: @unchecked Sendable {
    private let handle: OpaquePointer

    init(url: URL) throws {
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK, let opened else {
            sqlite3_close(opened)
            throw SemanticIndex.StorageError.sqlite(code)
        }
        handle = opened
        sqlite3_busy_timeout(handle, 3_000)
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw SemanticIndex.StorageError.sqlite(code) }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try Task.checkCancellation()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func prepare<T>(_ sql: String, body: (SQLiteQuery) throws -> T) throws -> T {
        var prepared: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &prepared, nil)
        guard code == SQLITE_OK, let prepared else { throw SemanticIndex.StorageError.sqlite(code) }
        defer { sqlite3_finalize(prepared) }
        return try body(SQLiteQuery(handle: prepared))
    }
}

private struct SQLiteQuery {
    let handle: OpaquePointer

    func bind(_ text: String, at index: Int32) throws {
        let code = sqlite3_bind_text(handle, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard code == SQLITE_OK else { throw SemanticIndex.StorageError.sqlite(code) }
    }

    func bind(_ data: Data, at index: Int32) throws {
        let code = data.withUnsafeBytes {
            sqlite3_bind_blob(handle, index, $0.baseAddress, Int32($0.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        guard code == SQLITE_OK else { throw SemanticIndex.StorageError.sqlite(code) }
    }

    func next() throws -> Bool {
        let code = sqlite3_step(handle)
        guard code == SQLITE_ROW || code == SQLITE_DONE else { throw SemanticIndex.StorageError.sqlite(code) }
        return code == SQLITE_ROW
    }

    func text(_ index: Int32) -> String {
        sqlite3_column_text(handle, index).map { String(cString: $0) } ?? ""
    }

    func blob(_ index: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(handle, index) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(handle, index)))
    }
}
