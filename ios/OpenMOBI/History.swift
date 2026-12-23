import Foundation

final class History {
    let root: URL
    let db: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let corrupt = CocoaError(.fileReadCorruptFile)

    init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        db = try Database(root.appendingPathComponent("history.sqlite"))
        if try db.count("PRAGMA user_version") == 0 {
            try db.transaction {
                // A second scene/process may have waited for us to finish migration.
                if try db.count("PRAGMA user_version") != 0 { return }
                try db.execute("""
                    CREATE TABLE sessions(
                        id TEXT PRIMARY KEY, started INTEGER NOT NULL, ended INTEGER,
                        machine TEXT NOT NULL, owner TEXT, body BLOB NOT NULL)
                    """)
                try db.execute("CREATE INDEX period ON sessions(started DESC)")
                try db.execute("CREATE INDEX personal ON sessions(owner, machine, started DESC)")
                try db.execute("CREATE UNIQUE INDEX single_active ON sessions((1)) WHERE ended IS NULL")
                try db.execute("""
                    CREATE TABLE samples(
                        session TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                        elapsed INTEGER NOT NULL CHECK(elapsed>=0), body BLOB NOT NULL,
                        PRIMARY KEY(session,elapsed)) WITHOUT ROWID
                    """)
                try importLegacy()
                var result: String?
                try db.execute("PRAGMA quick_check") { result = $0.text() }
                guard result == "ok", try db.count("SELECT count(*) FROM pragma_foreign_key_check") == 0 else { throw corrupt }
                // This marker is committed with the verified rows, never before them.
                try db.execute("PRAGMA user_version=1")
            }
        }
        if try db.count("PRAGMA user_version") == 1 {
            try db.transaction {
                try db.execute("CREATE TABLE IF NOT EXISTS library(id INTEGER PRIMARY KEY CHECK(id=1), body BLOB NOT NULL)")
                try db.execute("CREATE TABLE IF NOT EXISTS migrations(name TEXT PRIMARY KEY)")
                try db.execute("PRAGMA user_version=2")
            }
        }
        guard try db.count("PRAGMA user_version") == 2 else { throw corrupt }
    }

    private func importLegacy() throws {
        let files = FileManager.default
        let entries = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey])
        let headers = entries.filter { $0.pathExtension == "json" }
        let points = entries.filter { $0.pathExtension == "jsonl" }
        let insert = try db.prepare("INSERT INTO samples(session,elapsed,body) VALUES(?,?,?)")
        for url in headers {
            guard try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw corrupt }
            let bytes = try Data(contentsOf: url)
            let workout = try decoder.decode(Workout.self, from: bytes)
            let stem = url.deletingPathExtension().lastPathComponent
            guard UUID(uuidString: stem) == workout.id, workout.elapsed >= 0,
                  workout.end.map({ $0 >= workout.start }) ?? true else { throw corrupt }
            let key = Database.Value.text(workout.id.uuidString)
            try writeHeader(workout, body: bytes)
            var checked = false
            try db.execute("SELECT body FROM sessions WHERE id=?", [key]) { checked = try $0.data() == bytes }
            guard checked else { throw corrupt }
            let source = url.deletingPathExtension().appendingPathExtension("jsonl")
            guard files.fileExists(atPath: source.path) else { continue }
            guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw corrupt }
            // The legacy header is authoritative. A crash may leave a truncated final
            // line or an appended sample beyond elapsed. Never truncate the source.
            let file = try FileHandle(forReadingFrom: source)
            defer { try? file.close() }
            var previous = 0
            var count = 0
            var pending = Data()
            var uncommitted = false
            while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
                pending.append(chunk)
                var start = pending.startIndex
                while let newline = pending[start...].firstIndex(of: 10) {
                    guard newline - start <= 1_048_576, !uncommitted else { throw corrupt }
                    let line = pending[start..<newline]
                    let point = try decoder.decode(Point.self, from: line)
                    guard point.id > previous else { throw corrupt }
                    if point.id <= workout.elapsed {
                        try insert.run([key, .number(point.id), .bytes(line)])
                        previous = point.id
                        count += 1
                    } else { uncommitted = true }
                    start = newline + 1
                }
                pending = Data(pending[start...])
                guard pending.count <= 1_048_576 else { throw corrupt }
            }
            guard try db.count("SELECT count(*) FROM samples WHERE session=?", [key]) == count,
                  try db.count("SELECT max(elapsed) FROM samples WHERE session=?", [key]) == previous else { throw corrupt }
        }
        // An orphan may be residue from an interrupted removal. Never invent
        // metadata or discard it. Keep the original on disk for recovery.
        let ids = Set(headers.map { $0.deletingPathExtension().lastPathComponent })
        let orphans = points.filter { !ids.contains($0.deletingPathExtension().lastPathComponent) }
        try db.execute("CREATE TABLE legacy_orphans(name TEXT PRIMARY KEY)")
        for item in orphans { try db.execute("INSERT INTO legacy_orphans VALUES(?)", [.text(item.lastPathComponent)]) }
        guard try db.count("SELECT count(*) FROM sessions") == headers.count else { throw corrupt }
    }

    func list() throws -> [Workout] {
        var results = [Workout]()
        try db.execute("SELECT body FROM sessions ORDER BY started DESC,id") {
            results.append(try decoder.decode(Workout.self, from: $0.data()))
        }
        return results
    }

    func forEachPoint(_ workout: Workout, _ action: (Point) throws -> Void) throws {
        try db.execute("SELECT body FROM samples WHERE session=? ORDER BY elapsed", [.text(workout.id.uuidString)]) {
            try action(decoder.decode(Point.self, from: $0.data()))
        }
    }

    func points(_ workout: Workout) throws -> [Point] {
        var result = [Point]()
        try forEachPoint(workout) { result.append($0) }
        return result
    }

    func recover(_ workout: Workout) throws -> Recorder {
        var rows = [Point]()
        try db.execute("SELECT body FROM samples WHERE session=? ORDER BY elapsed DESC LIMIT 240", [.text(workout.id.uuidString)]) {
            rows.append(try decoder.decode(Point.self, from: $0.data()))
        }
        return Recorder(workout, tail: rows.reversed())
    }

    func writeHeader(_ workout: Workout, body: Data) throws {
        func millis(_ d: Date) -> Database.Value { .number(Int(d.timeIntervalSince1970 * 1000)) }
        try db.execute("""
            INSERT INTO sessions(id, started, ended, machine, owner, body) VALUES(?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET ended=excluded.ended,owner=excluded.owner,body=excluded.body
            """, [.text(workout.id.uuidString), millis(workout.start), workout.end.map(millis) ?? .null,
                  .text(workout.machine), workout.owner.map(Database.Value.text) ?? .null, .bytes(body)])
    }

    func commit(_ workout: Workout, point: Point? = nil) throws {
        try db.transaction {
            let key = Database.Value.text(workout.id.uuidString)
            let last = try db.count("SELECT max(elapsed) FROM samples WHERE session=?", [key])
            guard last <= workout.elapsed else { throw corrupt }
            try writeHeader(workout, body: encoder.encode(workout))
            if let point {
                guard point.id > last, point.id <= workout.elapsed else { throw corrupt }
                try db.execute("INSERT INTO samples(session,elapsed,body) VALUES(?,?,?)",
                               [key, .number(point.id), .bytes(try encoder.encode(point))])
            }
        }
    }

    func remove(_ workout: Workout) throws {
        try db.execute("DELETE FROM sessions WHERE id=?", [.text(workout.id.uuidString)])
    }

    func prune(before date: Date, confirmed: Set<UUID>? = nil) throws {
        try db.transaction {
            let cutoff = Database.Value.number(Int(date.timeIntervalSince1970 * 1000))
            if let confirmed {
                var actual = Set<UUID>()
                try db.execute("SELECT id FROM sessions WHERE ended < ?", [cutoff]) {
                    guard let id = UUID(uuidString: $0.text() ?? "") else { throw corrupt }
                    actual.insert(id)
                }
                guard actual == confirmed else { throw corrupt }
            }
            try db.execute("DELETE FROM sessions WHERE ended < ?", [cutoff])
        }
    }
}

#if DEBUG
extension History {
    // Existing Debug installs kept two independent directories. Only copy verified
    // rows. A second unfinished session waits until the first has been resolved.
    func importDemoIfNeeded() throws {
        let path = root.deletingLastPathComponent().appendingPathComponent("Demo")
        guard FileManager.default.fileExists(atPath: path.path),
              try db.count("SELECT count(*) FROM migrations WHERE name='Demo'") == 0 else { return }
        let legacy = try History(root: path)
        let sessions = try legacy.list()
        try db.transaction {
            var waiting = false
            for workout in sessions {
                let key = Database.Value.text(workout.id.uuidString)
                guard workout.demo else { throw CocoaError(.fileReadCorruptFile) }
                if try db.count("SELECT count(*) FROM migrations WHERE name=?", [key]) != 0 { continue }
                guard try db.count("SELECT count(*) FROM sessions WHERE id=?", [key]) == 0 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                if workout.end == nil, try db.count("SELECT count(*) FROM sessions WHERE ended IS NULL") > 0 {
                    waiting = true
                    continue
                }
                try writeHeader(workout, body: encoder.encode(workout))
                let write = try db.prepare("INSERT INTO samples VALUES(?,?,?)")
                var count = 0
                try legacy.forEachPoint(workout) { point in
                    try write.run([key, .number(point.id), .bytes(try encoder.encode(point))])
                    count += 1
                }
                guard try db.count("SELECT count(*) FROM samples WHERE session=?", [key]) == count else { throw corrupt }
                try db.execute("INSERT INTO migrations VALUES(?)", [key])
            }
            if !waiting { try db.execute("INSERT INTO migrations VALUES('Demo')") }
        }
    }
}
#endif
