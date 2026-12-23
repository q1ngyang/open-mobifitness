import Foundation

private struct CSVBlocks {
    let writer:BackupWriter
    let table:Table
    let limit:Int
    private var data = Data()
    private var count = 0
    private var index = 0
    init(_ writer:BackupWriter,_ table:Table,limit:Int) {
        self.writer = writer
        self.table = table
        self.limit = limit
    }
    mutating func add(_ row:String) throws {
        if count == 0 { data.append(contentsOf:("\u{feff}"+table.header+"\r\n").utf8) }
        data.append(contentsOf:row.utf8)
        count += 1
        if count >= limit || data.count >= 2*1024*1024 { try flush() }
    }
    mutating func flush() throws {
        if count == 0 {
            if index != 0 { return }
            data = Data(("\u{feff}"+table.header+"\r\n").utf8)
        }
        try writer.append(table.rawValue+"/\(index).csv",data)
        data.removeAll(keepingCapacity:true)
        count = 0
        index += 1
    }
}

extension History {
    func fullBackup(_ url:URL,preferences:Bool,progress:@escaping (Int)->Void = { _ in }) throws {
        let out = try BackupWriter(url,onWrite:progress)
        do {
            try db.transaction {
                try requireIdle()
                let lib = try library()
                try out.append("manifest.txt",Data("OpenMOBI backup 8\n".utf8))
                var users = CSVBlocks(out,.users,limit:8)
                var written = Set<String>()
                for p in lib.profiles {
                    let name = try p.avatar.map(Profile.reference) ?? ""
                    if let avatar = p.avatar,written.insert(name).inserted { try out.append("avatars/"+name,avatar) }
                    try users.add(p.userRow(image:name))
                }
                try users.flush()
                if preferences {
                    try out.append("preferences.json",Data(try PortablePreferences.shared(lib).utf8))
                }
                var workouts = CSVBlocks(out,.workouts,limit:100)
                let header = "\u{feff}"+Exchange.workoutsHeader+"\r\n"
                for p in lib.plans.sorted(by:{ $0.id < $1.id }) {
                    try workouts.add(String(Exchange.workouts([p]).dropFirst(header.count)))
                }
                try workouts.flush()
                var sessions = CSVBlocks(out,.sessions,limit:32)
                var samples = CSVBlocks(out,.samples,limit:2000)
                let decoder = JSONDecoder()
                try db.execute("SELECT body FROM sessions ORDER BY id") { row in
                    try Task.checkCancellation()
                    let w = try decoder.decode(Workout.self,from:row.data())
                    try sessions.add(Exchange.sessionRow(w))
                    let key = w.exchangeID
                    try forEachPoint(w) { point in
                        try samples.add(Exchange.sampleRow(key,point))
                        try Task.checkCancellation()
                    }
                }
                try sessions.flush()
                try samples.flush()
                try out.finish()
            }
        } catch {
            try? FileManager.default.removeItem(at:url)
            throw error
        }
    }

    func writeSessions(_ records:[Workout],to url:URL,progress:@escaping (Int)->Void = { _ in }) throws {
        try writeRows(.sessions,to:url,progress:progress) { append in
            for record in records {
                try append(Exchange.sessionRow(record))
            }
        }
    }

    func writeSamples(_ w:Workout,to url:URL,progress:@escaping (Int)->Void = { _ in }) throws {
        try writeRows(.samples,to:url,progress:progress) { append in
            let key = w.exchangeID
            try forEachPoint(w) { p in try append(Exchange.sampleRow(key,p)) }
        }
    }

    private func writeRows(_ table:Table,to url:URL,progress:@escaping (Int)->Void,
                           rows:(_ append:(String) throws -> Void) throws -> Void) throws {
        try Task.checkCancellation()
        try Data(("\u{feff}"+table.header+"\r\n").utf8).write(to:url,options:.withoutOverwriting)
        do {
            let out = try FileHandle(forWritingTo:url)
            defer { try? out.close() }
            try out.seekToEnd()
            var buffer = Data()
            var count = 0
            try rows { row in
                try Task.checkCancellation()
                buffer.append(contentsOf:row.utf8)
                count += 1
                if buffer.count >= 128*1024 {
                    try out.write(contentsOf:buffer)
                    buffer.removeAll(keepingCapacity:true)
                    progress(count)
                }
            }
            try Task.checkCancellation()
            try out.write(contentsOf:buffer)
            try out.synchronize()
            progress(count)
        } catch {
            try? FileManager.default.removeItem(at:url)
            throw error
        }
    }
}
