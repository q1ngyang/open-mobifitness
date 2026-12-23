import Foundation
import SQLite3

// Keep SQL errors free of bound user data. Each worker owns its connection.
// An entire merge, or a sample plus its checkpoint, commits as one transaction.
final class Database {
    struct Failure: Error {
        let code: Int32
    }

    enum Value {
        case null, number(Int), text(String), bytes(Data)
    }

    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(_ path: URL) throws {
        var db: OpaquePointer?
        let status = sqlite3_open_v2(path.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard status == SQLITE_OK, let db else {
            sqlite3_close_v2(db)
            throw Failure(code: status)
        }
        handle = db
        sqlite3_busy_timeout(db, 2500)
        try execute("PRAGMA foreign_keys=ON")
        try execute("PRAGMA temp_store=FILE")
        try execute("PRAGMA synchronous=FULL")
    }

    deinit { sqlite3_close_v2(handle) }

    final class Statement {
        private let sql: OpaquePointer
        fileprivate init(_ db: OpaquePointer, _ query: String) throws {
            var pointer: OpaquePointer?
            let result = sqlite3_prepare_v2(db, query, -1, &pointer, nil)
            guard result == SQLITE_OK, let pointer else { throw Failure(code: result) }
            sql = pointer
        }
        deinit { sqlite3_finalize(sql) }

        func run(_ values: [Value] = [], row: (Statement) throws -> Void = { _ in }) throws {
            defer {
                sqlite3_reset(sql)
                sqlite3_clear_bindings(sql)
            }
            guard sqlite3_bind_parameter_count(sql) == values.count else { throw Failure(code: SQLITE_RANGE) }
            for (i, value) in values.enumerated() {
                let index = Int32(i + 1)
                let status: Int32
                switch value {
                case .null: status = sqlite3_bind_null(sql, index)
                case .number(let n): status = sqlite3_bind_int64(sql, index, Int64(n))
                case .text(let s):
                    status = s.withCString { sqlite3_bind_text(sql, index, $0, -1, Database.transient) }
                case .bytes(let data):
                    status = data.withUnsafeBytes {
                        sqlite3_bind_blob64(sql, index, $0.baseAddress, UInt64(data.count), Database.transient)
                    }
                }
                guard status == SQLITE_OK else { throw Failure(code: status) }
            }
            while true {
                let result = sqlite3_step(sql)
                switch result {
                case SQLITE_ROW: try row(self)
                case SQLITE_DONE: return
                default: throw Failure(code: result)
                }
            }
        }

        func isNull(_ column:Int32) -> Bool { sqlite3_column_type(sql,column) == SQLITE_NULL }
        func int(_ column: Int32 = 0) -> Int { Int(sqlite3_column_int64(sql, column)) }
        func text(_ column: Int32 = 0) -> String? { sqlite3_column_text(sql, column).map { String(cString: $0) } }
        func data(_ column: Int32 = 0) throws -> Data {
            guard let p = sqlite3_column_blob(sql, column) else { throw CocoaError(.fileReadCorruptFile) }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(sql, column)))
        }
    }

    func prepare(_ sql: String) throws -> Statement { try Statement(handle, sql) }
    func execute(_ sql: String, _ values: [Value] = [], row: (Statement) throws -> Void = { _ in }) throws {
        try prepare(sql).run(values, row: row)
    }

    func count(_ sql: String, _ values: [Value] = []) throws -> Int {
        var result = 0
        try execute(sql, values) { result = $0.int() }
        return result
    }

    func transaction<T>(_ action: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try action()
            try execute("COMMIT")
            return value
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
