import Foundation

// File sizes and row counts come from separate passes. A conflict check
// may visit only a subset of samples, even for a large archive.
enum TransferProgress:Equatable {
    case bytes(Int), rows(Int), comparing(Int), samples(Int), finalizing
}

struct TransferSummary:Equatable {
    var sessions = 0, samples = 0, programs = 0, profiles = 0, removed = 0
    var added = 0, duplicates = 0, conflicts = 0
}

// Own only files created inside this scratch directory. Abandoning a preview
// cannot discard a picked document, modify a profile or replace a live record.
final class TransferDirectory {
    let path:URL
    init() throws {
        path = FileManager.default.temporaryDirectory.appendingPathComponent("transfer-"+freshID(),isDirectory:true)
        try FileManager.default.createDirectory(at:path,withIntermediateDirectories:false)
    }
    deinit { try? FileManager.default.removeItem(at:path) }
}

final class BackupTransfer:Identifiable {
    let id = UUID()
    let directory:TransferDirectory
    private(set) var summary = TransferSummary()
    private(set) var groups = [PreferenceGroup]()
    private(set) var sharedSettingsOnly = false
    private var preferences:String?
    private var baseline = UserLibrary()
    private var library = UserLibrary()
    private var samples = 0
    private var stagedURL:URL { directory.path.appendingPathComponent("history.sqlite") }

    static func stage(_ url:URL,base:History,progress:(TransferProgress)->Void = { _ in }) throws -> BackupTransfer {
        let transfer = try BackupTransfer()
        try base.requireIdle()
        transfer.baseline = try base.library()
        var last = 0
        let parts = try BackupParts.unpack(url,directory:transfer.directory.path) { bytes in
            if last == 0 || bytes-last >= 256*1024 {
                progress(.bytes(bytes))
                last = bytes
            }
        }
        try Task.checkCancellation()
        if let file = parts.files["preferences.json"] {
            let raw = try String(contentsOf:file,encoding:.utf8)
            _ = try PortablePreferences.validate(raw)
            transfer.preferences = raw
            let root = try PortablePreferences.object(raw)
            let available = (root["groups"] as? [String] ?? []).compactMap(PreferenceGroup.init(rawValue:))
            // In v2 personal settings, including quick levels, travel with
            // profiles. The optional file contains shared device settings.
            transfer.sharedSettingsOnly = root["version"] as? Int == 2
            transfer.groups = PreferenceGroup.allCases.filter {
                available.contains($0) && (!transfer.sharedSettingsOnly || $0 == .devices)
            }
        }
        try transfer.read(parts,base:base,progress:progress)
        transfer.summary = try transfer.attached(base) { try transfer.inspect(base,progress:progress) }
        try Task.checkCancellation()
        return transfer
    }
    private init() throws { directory = try TransferDirectory() }

    private func read(_ parts:BackupParts,base:History,progress:(TransferProgress)->Void) throws {
        let stage = try History(root:directory.path)
        let utc = UTCReader(), encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var programs = ProgramIndex(), ids = Set<String>(), references = Set<String>()
        var images = [String:Data]()
        var parent:(UUID,Int)?
        var count = 0
        var imageKeys = Set(parts.files.keys.filter { $0.hasPrefix("avatars/") })
        func image(_ name:String) throws -> Data {
            if let data = images[name] { return data }
            let key = "avatars/"+name
            if let file = parts.files[key] {
                let data = try Data(contentsOf:file)
                guard try Profile.reference(data) == name else { throw TransferError.reference }
                images[name] = data
                imageKeys.remove(key)
                return data
            }
            for p in baseline.profiles {
                if let data = p.avatar,try Profile.reference(data) == name { return data }
            }
            throw TransferError.reference
        }
        let files = parts.files.keys.filter { $0.hasSuffix(".csv") }.sorted {
            // Parsed in dependency order, independent of ZIP entry order.
            let order = ["users","sessions","workouts","samples"]
            func rank(_ file:String) -> Int { order.firstIndex { file.hasPrefix($0) } ?? 0 }
            return rank($0) == rank($1) ? $0.localizedStandardCompare($1) == .orderedAscending : rank($0) < rank($1)
        }
        let add = try stage.db.prepare("INSERT INTO samples VALUES(?,?,?)")
        let local = try base.db.prepare("SELECT body FROM sessions WHERE id=? AND ended IS NOT NULL")
        let incoming = try stage.db.prepare("SELECT body FROM sessions WHERE id=?")
        let decoder = JSONDecoder()
        func lookup(_ id:UUID) throws -> Int {
            if let pair = parent,pair.0 == id { return pair.1 }
            let key = Database.Value.text(id.uuidString)
            var w:Workout?
            try incoming.run([key]) { w = try decoder.decode(Workout.self,from:$0.data()) }
            if w == nil {
                try local.run([key]) { row in
                    let bytes = try row.data()
                    w = try decoder.decode(Workout.self,from:bytes)
                    if let w { try stage.writeHeader(w,body:bytes) }
                }
            }
            guard let w else { throw TransferError.reference }
            parent = (id,w.elapsed)
            return w.elapsed
        }
        progress(.rows(0))
        try stage.db.transaction {
            for name in files {
                guard let url = parts.files[name] else { throw TransferError.format }
                var header:(Table,Int)?, width = 0
                try RowReader.read(url) { cells,line in
                    guard let (type,version) = header else {
                        let shape = try Table.identify(cells)
                        guard name == "input.csv" || name.hasPrefix(shape.0.rawValue) else { throw TransferError.format }
                        header = shape
                        width = cells.count
                        return
                    }
                    let row = try InputRow(cells,line:line,count:width,version:version)
                    switch type {
                    case .users:
                        let p = try row.profile(image:image)
                        guard ids.insert(p.id).inserted else { throw TransferError.duplicate }
                        library.profiles.append(p)
                    case .sessions:
                        let (w,users) = try row.session(utc)
                        guard try stage.db.count("SELECT count(*) FROM sessions WHERE id=?",[.text(w.id.uuidString)]) == 0 else { throw TransferError.duplicate }
                        references.formUnion(users)
                        try stage.writeHeader(w,body:encoder.encode(w))
                    case .workouts: try programs.add(row)
                    case .samples:
                        let (id,p) = try row.point()
                        guard try p.id <= lookup(id) else { throw TransferError.reference }
                        do { try add.run([.text(id.uuidString),.number(p.id),.bytes(try encoder.encode(p))]) }
                        catch let error as Database.Failure where error.code == 19 { throw TransferError.duplicate }
                        samples += 1
                    }
                    count += 1
                    if count % 1000 == 0 { try Task.checkCancellation(); progress(.rows(count)) }
                }
                guard header != nil else { throw TransferError.format }
            }
        }
        if count % 1000 != 0 { progress(.rows(count)) }
        try Task.checkCancellation()
        guard imageKeys.isEmpty else { throw TransferError.reference }
        for var p in try programs.programs() {
            if let owner = p.owner { references.insert(owner) }
            else {
                p.owner = Profile.legacy
                p.machine = p.stages.contains { $0.condition == "STROKES" } ? "ROWER" : nil
                if ids.insert(Profile.legacy).inserted {
                    library.profiles.append(baseline.profiles.first { $0.id == Profile.legacy } ??
                        Profile(id:Profile.legacy,name:"Legacy user",legacyHints:#"{"version":1}"#))
                }
            }
            library.plans.append(p)
        }
        if parts.version != 8 { ids.formUnion(baseline.profiles.map(\.id)) }
        guard references.isSubset(of:ids) else { throw TransferError.reference }
    }

    private func attached<T>(_ base:History,_ body:() throws -> T) throws -> T {
        guard FileManager.default.fileExists(atPath:stagedURL.path) else { throw TransferError.changed }
        try base.db.execute("ATTACH DATABASE ? AS incoming",[.text(stagedURL.path)])
        defer { try? base.db.execute("DETACH DATABASE incoming") }
        return try base.db.transaction {
            try base.requireIdle()
            guard try base.library() == baseline else { throw TransferError.changed }
            return try body()
        }
    }
    private func inspect(_ base:History,progress:(TransferProgress)->Void) throws -> TransferSummary {
        progress(.comparing(0))
        try Task.checkCancellation()
        var result = TransferSummary()
        result.profiles = library.profiles.count
        result.removed = library.profiles.filter { !$0.available }.count
        result.samples = samples
        result.programs = library.plans.count
        func check(_ same:Bool?) {
            if let same { if same { result.duplicates += 1 } else { result.conflicts += 1 } }
            else { result.added += 1 }
        }
        let decoder = JSONDecoder()
        try base.db.execute("SELECT i.body,b.body FROM incoming.sessions i LEFT JOIN main.sessions b ON i.id=b.id") { row in
            try Task.checkCancellation()
            let incoming = try decoder.decode(Workout.self,from:row.data())
            result.sessions += 1
            if row.isNull(1) { check(nil) }
            else {
                let old = try decoder.decode(Workout.self,from:row.data(1))
                check(Self.compatible(old,incoming))
            }
        }
        for p in library.plans {
            check(baseline.plans.first { $0.id == p.id }?.matchesImport(p))
        }
        var n = 0
        try base.db.execute("""
            SELECT i.body,b.body FROM incoming.samples i JOIN main.samples b
            ON b.session=i.session AND b.elapsed=i.elapsed WHERE i.body<>b.body
            """) { row in
            n += 1
            if n % 1000 == 0 { try Task.checkCancellation();progress(.comparing(n)) }
            let incoming = try decoder.decode(Point.self,from:row.data())
            var current = try decoder.decode(Point.self,from:row.data(1)).value
            current.distanceEstimated = nil
            current.motionMs = nil
            current.moduli = nil
            if incoming.value != current { result.conflicts += 1 }
        }
        return result
    }

    static func compatible(_ old:Workout,_ imported:Workout) -> Bool {
        guard old.end != nil else { return false }
        var a = old,b = imported
        a.archived = false
        b.archived = false
        if b.identityVersion == 0,b.owner == nil,b.startedUser == nil,
           [b.startedName,b.ownerHistory,b.weightSource,b.metSource,b.snapshot,b.capabilities,b.importedEnteredStages].allSatisfy({ ($0 ?? "").isEmpty }) {
            a.owner = nil; a.startedUser = nil; a.startedName = nil
            a.identityVersion = 0; a.weightSource = nil; a.metSource = nil
            a.ownerHistory = nil; a.snapshot = ""; a.capabilities = nil; a.importedEnteredStages = ""
        }
        if a.status == "interrupted" { b.status = "interrupted" }
        return Exchange.sessionRow(a) == Exchange.sessionRow(b)
    }

    @discardableResult
    func restore(into base:History,selected:Set<PreferenceGroup> = [],overwrite:Bool = false,
                 progress:(TransferProgress)->Void = { _ in },finalizing:() throws -> Void = {}) throws -> Int {
        guard selected.isSubset(of:groups),summary.conflicts == 0 else { throw TransferError.conflict }
        return try attached(base) {
            guard try inspect(base,progress:progress) == summary else { throw TransferError.changed }
            try Task.checkCancellation()
            var target = baseline
            let before = try base.db.count("SELECT total_changes()")
            var added = 0
            for var p in library.profiles {
                if let i = target.profiles.firstIndex(where:{ $0.id == p.id }) {
                    guard overwrite,!target.profiles[i].deleted else { continue }
                    p.removedAt = target.profiles[i].removedAt
                    p.deleted = target.profiles[i].deleted
                    if p.preferences.displays.isEmpty { p.preferences.displays = target.profiles[i].preferences.displays }
                    target.profiles[i] = p
                } else { target.profiles.append(p); added += 1 }
            }
            let known = Set(target.plans.map(\.id))
            for plan in library.plans where !known.contains(plan.id) {
                target.plans.append(plan); added += 1
            }
            try base.db.execute("INSERT OR IGNORE INTO main.sessions SELECT * FROM incoming.sessions")
            var after = "", tick = -1, restored = 0
            let page = try base.db.prepare("""
                INSERT OR IGNORE INTO main.samples SELECT * FROM incoming.samples
                WHERE (session,elapsed)>(?,?) ORDER BY session,elapsed LIMIT 2000
                """)
            let cursor = try base.db.prepare("""
                SELECT session,elapsed FROM incoming.samples WHERE (session,elapsed)>(?,?)
                ORDER BY session,elapsed LIMIT 1 OFFSET 1999
                """)
            while restored < samples {
                try Task.checkCancellation()
                let args:[Database.Value] = [.text(after),.number(tick)]
                try page.run(args)
                restored += min(2000,samples-restored)
                if restored < samples {
                    let prev = (after,tick)
                    try cursor.run(args) { after = $0.text() ?? "";tick = $0.int(1) }
                    guard (after,tick) > prev else { throw TransferError.changed }
                }
                progress(.samples(restored))
            }
            added += try base.db.count("SELECT total_changes()")-before
            if let preferences,!selected.isEmpty {
                try PortablePreferences.restore(preferences,groups:selected,library:&target)
            }
            try base.writeLibrary(target)
            try Task.checkCancellation()
            progress(.finalizing)
            try finalizing()
            try Task.checkCancellation()
            return added
        }
    }
}

extension History {
    func requireIdle() throws {
        guard try db.count("SELECT count(*) FROM sessions WHERE ended IS NULL") == 0 else { throw TransferError.active }
    }
}
