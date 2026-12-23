import Foundation

enum TransferError:Error {
    case format, line(Int), conflict, space, active, changed, capacity, duplicate, reference
}

// CSV fields may contain a complete quoted workouts CSV, including CRLF pairs
// and UTF-8 characters split across file reads. Decode only complete fields.
struct RowReader {
    private var field = [UInt8]()
    private var fields = [String]()
    private var quoted = false
    private var closed = false
    private var first = true
    private var bytes = 0
    private(set) var line = 1

    mutating func consume(_ data:Data,final:Bool = false,_ row:([String],Int) throws -> Void) throws {
        for c in data {
            if quoted {
                if c == 34 { quoted = false; closed = true }
                else { field.append(c) }
            } else if c == 34 {
                if closed { field.append(34); closed = false }
                else if !field.isEmpty { throw TransferError.line(line) }
                quoted = true
            } else if c == 44 || c == 10 {
                try endField()
                if c == 10 { try endRow(row) }
            } else if c != 13 {
                if closed || c == 0 { throw TransferError.line(line) }
                field.append(c)
                if first && field == [239,187,191] { first = false; field.removeAll(keepingCapacity:true) }
            }
            if field.count > 4*1024*1024 { throw TransferError.line(line) }
        }
        if final {
            guard !quoted else { throw TransferError.line(line) }
            if closed || !field.isEmpty || !fields.isEmpty { try endField(); try endRow(row) }
        }
    }
    private mutating func endField() throws {
        first = false
        guard fields.count < 128, let value = String(bytes:field,encoding:.utf8),value.utf16.count <= 1_048_576,
              !value.utf8.contains(0) else { throw TransferError.line(line) }
        bytes += value.utf16.count
        guard bytes <= 3*1_048_576 else { throw TransferError.line(line) }
        fields.append(value)
        field.removeAll(keepingCapacity:true)
        closed = false
    }
    private mutating func endRow(_ row:([String],Int) throws -> Void) throws {
        if fields.contains(where:{ !$0.isEmpty }) { try row(fields,line); line += 1 }
        fields.removeAll(keepingCapacity:true)
        bytes = 0
    }

    static func read(_ url:URL,_ row:([String],Int) throws -> Void) throws {
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        var parser = RowReader()
        while let data = try input.read(upToCount:128*1024), !data.isEmpty {
            try Task.checkCancellation()
            try parser.consume(data,row)
        }
        try parser.consume(Data(),final:true,row)
    }
}

enum Table:String,CaseIterable {
    case users,sessions,samples,workouts
    var header:String {
        switch self {
        case .users: return Exchange.usersHeader
        case .sessions: return Exchange.sessionsHeader
        case .samples: return Exchange.samplesHeader
        case .workouts: return Exchange.workoutsHeader
        }
    }
    var versions:[Int:Int] {
        switch self {
        case .users: return [12:1]
        case .sessions: return [12:1,17:2,20:4,21:5,31:6,33:7]
        case .samples: return [10:1,17:2,18:3,26:6]
        case .workouts: return [7:1,29:2]
        }
    }
    static func identify(_ cells:[String]) throws -> (Table,Int) {
        for table in allCases {
            if let version = table.versions[cells.count],
               table.header.components(separatedBy:",").prefix(cells.count).elementsEqual(cells) { return (table,version) }
        }
        throw TransferError.line(1)
    }
}

struct InputRow {
    let values:[String]
    let line:Int
    let version:Int
    init(_ cells:[String],line:Int,count:Int,version:Int) throws {
        guard cells.count == count, cells.first == String(version) else { throw TransferError.line(line) }
        self.values = cells
        self.line = line
        self.version = version
    }
    subscript(_ i:Int) -> String { values.indices.contains(i) ? values[i] : "" }
    var invalid:TransferError { .line(line) }
    func string(_ index:Int) -> String {
        let raw = self[index]
        return raw.hasPrefix("'") ? String(raw.dropFirst()) : raw
    }
    func numeric(_ i:Int,_ high:Double,_ low:Double=0) throws -> Double? {
        if self[i].isEmpty { return nil }
        guard let value = Double(self[i]), value.isFinite, (low...high).contains(value) else { throw invalid }
        return value
    }
    func integer(_ i:Int,_ max:Int = 10_000_000) throws -> Int? {
        if self[i].isEmpty { return nil }
        guard let value = Int(self[i]), (0...max).contains(value) else { throw invalid }
        return value
    }
    func ms(_ i:Int) throws -> Int {
        guard let n = try integer(i,604800000) else { throw invalid }
        return n
    }
    func bool(_ i:Int) throws -> Bool {
        guard values.indices.contains(i) else { return false }
        guard let b = Bool(self[i]) else { throw invalid }
        return b
    }
    func uid(_ i:Int) throws -> String? {
        if self[i].isEmpty { return nil }
        guard UUID(uuidString:self[i]) != nil else { throw invalid }
        return self[i]
    }
    func point() throws -> (UUID,Point) {
        guard let id = UUID(uuidString:self[1]) else { throw invalid }
        let estimated = try bool(17)
        var r = Reading()
        r.cadence = try numeric(3,1000)
        r.resistance = try numeric(4,3276.7)
        r.speed = try numeric(5,100)
        r.distance = try numeric(6,10_000_000)
        r.heart = try integer(7,255)
        r.watts = try numeric(8,estimated ? 50000 : 32767,estimated ? 0 : -32768)
        r.estimated = estimated
        r.strokes = try integer(9)
        r.calories = try numeric(10,100000)
        r.incline = try numeric(11,100,-100)
        r.stride = try numeric(12,10)
        r.force = try numeric(13,32767,-32768)
        r.stepRate = try numeric(14,1000)
        r.steps = try integer(15)
        r.targetCadence = try numeric(16,300)
        r.jumps = try integer(18)
        r.continuousJumps = try integer(19,65535)
        r.interruptions = try integer(20)
        r.repetitions = try integer(21)
        r.load = try numeric(22,6553.5)
        r.deviceSeconds = try integer(23,65535)
        r.dumbbellFew = try integer(24,255)
        r.dumbbellNumber = try integer(25,255)
        return (id,try Point(id:ms(2),value:r))
    }
}

struct ProgramIndex {
    private var table = [String:Program]()
    private var ids = [String]()

    static func validID(_ value:String) -> Bool {
        (1...80).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
    mutating func add(_ row:InputRow) throws {
        let key = row[1]
        guard Self.validID(key),let i = try row.integer(3,199),i == (table[key]?.stages.count ?? 0),
              let target = try row.numeric(5,86400), target > 0 else { throw row.invalid }
        var plan = Program(id:key,title:row.string(2),machine:nil,owner:nil,stages:[])
        var stage = Stage(id:"legacy-\(i)",condition:row[4],target:target,percent:try row.integer(6,100))
        if row.version == 1 || row[9].isEmpty { stage.importedWithoutID = true }
        if row.version == 2 {
            plan.owner = try row.uid(7)
            plan.machine = row[8].isEmpty ? nil : row[8]
            if !row[9].isEmpty { stage.id = row[9] }
            stage.kind = row[10]
            func bounds(_ i:Int,defaults:Bool) throws -> Bounds {
                let mode = try defaults ? (row.bool(i) ? "CUSTOM" : "OFF") : row[i]
                return try Bounds(mode:mode,lower:row.numeric(i+1,.greatestFiniteMagnitude),
                                  upper:row.numeric(i+2,.greatestFiniteMagnitude))
            }
            stage.frequency = try bounds(11,defaults:false)
            stage.heart = try bounds(14,defaults:false)
            plan.frequency = try bounds(17,defaults:true)
            plan.heart = try bounds(20,defaults:true)
            plan.sound = try row.bool(23)
            plan.vibration = try row.bool(24)
            stage.speed = try row.numeric(25,100)
            stage.incline = try row.numeric(26,100,-100)
            if try row.bool(27), plan.machine != nil { throw row.invalid }
            plan.clonedFrom = row.string(28).isEmpty ? nil : row.string(28)
        }
        if var prior = table[key] {
            plan.stages = prior.stages
            guard prior == plan else { throw row.invalid }
            prior.stages.append(stage)
            table[key] = prior
        } else {
            plan.stages = [stage]
            table[key] = plan
            ids.append(key)
        }
    }
    func programs() throws -> [Program] {
        try ids.map {
            guard var p = table[$0] else { throw TransferError.format }
            // A supplied ID may coincide with an internal placeholder. Leave
            // every supplied ID intact and move only the generated placeholder.
            var used = Set(p.stages.map(\.archiveID))
            var spare = p.stages.count
            for i in p.stages.indices where p.stages[i].archiveID.isEmpty {
                if used.insert(p.stages[i].id).inserted { continue }
                while !used.insert("legacy-\(spare)").inserted { spare += 1 }
                p.stages[i].id = "legacy-\(spare)"
                spare += 1
            }
            guard p.valid else { throw TransferError.format }
            return p
        }
    }
    static func snapshot(_ text:String) throws -> Program {
        var index = ProgramIndex()
        var reader = RowReader()
        var width = 0,version = 0
        try reader.consume(Data(text.utf8),final:true) { fields,line in
            if line == 1 {
                let spec = try Table.identify(fields)
                guard spec.0 == .workouts else { throw TransferError.format }
                width = fields.count
                version = spec.1
            } else { try index.add(InputRow(fields,line:line,count:width,version:version)) }
        }
        let list = try index.programs()
        guard list.count == 1 else { throw TransferError.format }
        return list[0]
    }
}

struct UTCReader {
    private let exact = ISO8601DateFormatter()
    private let simple = ISO8601DateFormatter()
    init() { exact.formatOptions = [.withInternetDateTime,.withFractionalSeconds] }
    func date(_ text:String) throws -> Date {
        guard text.utf8.count <= 48, text.last == "Z", text.contains("T"),
              let d = exact.date(from:text) ?? simple.date(from:text) else { throw TransferError.format }
        return d
    }
}

extension InputRow {
    func session(_ utc:UTCReader) throws -> (Workout,Set<String>) {
        guard let id = UUID(uuidString:self[1]),TimeZone(identifier:self[4]) != nil,
              (machines+["UNKNOWN","HEART"]).contains(self[6]),
              ["UNKNOWN","DEMO","V1","V2","FTMS","HUANTONG"].contains(self[7]),
              ["active","completed","stopped","interrupted"].contains(self[11]),
              string(5).utf16.count <= 120, string(17).utf16.count <= 80,string(18).utf16.count <= 120,
              string(23).utf16.count <= 96, string(26).utf16.count <= 524288, string(27).utf16.count <= 4096,
              string(29).utf16.count <= 262144, string(30).utf16.count <= 16200,
              ["","device","legacy-v1","legacy-mobi","legacy-rowing","met","mixed"].contains(self[20]),
              ["","user","default","legacy"].contains(self[24]),["","user","default","legacy"].contains(self[25])
              else { throw invalid }
        let start = try utc.date(self[2])
        let snapshot = string(26)
        var w = Workout(device:string(5),machine:self[6],family:self[7],staged:!snapshot.isEmpty,id:id,start:start,zone:self[4])
        w.importedID = self[1]
        w.originalStart = self[2]
        w.originalEnd = self[3]
        // Interrupted imports with no wall end must not occupy the active slot.
        w.elapsed = try ms(8)
        w.end = try self[3].isEmpty ? start.addingTimeInterval(Double(w.elapsed)/1000) : utc.date(self[3])
        w.distance = try numeric(9,10_000_000)
        w.importedDemo = try bool(10)
        w.status = self[11] == "active" ? "interrupted" : self[11]
        w.calories = try numeric(12,100000)
        w.estimatedCalories = try bool(13)
        w.estimatedDistance = try bool(14)
        w.weight = try numeric(15,300,20)
        w.met = try numeric(16,20,1)
        w.importedPlanID = string(17)
        w.workoutName = string(18)
        w.archived = try bool(19)
        w.energyModel = self[20]
        w.owner = try uid(21)
        w.startedUser = try uid(22)
        w.startedName = string(23)
        w.weightSource = self[24]
        w.metSource = self[25]
        w.snapshot = snapshot
        w.capabilities = string(27)
        _ = try CapabilitySnapshot.parse(w)
        if version >= 6 {
            guard let identity = try integer(28,1), identity == 0 || (w.owner != nil && w.startedUser != nil) else { throw invalid }
            w.identityVersion = identity
        } else { w.identityVersion = 0 }
        var references = Set([w.owner,w.startedUser].compactMap { $0 })
        w.ownerHistory = string(29)
        if let text = w.ownerHistory, !text.isEmpty {
            guard let events = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? [[String:Any]], events.count <= 1000 else { throw invalid }
            var seen = Set<UUID>()
            for event in events {
                guard let id = event["id"] as? String, let uuid = UUID(uuidString:id), seen.insert(uuid).inserted,
                      let at = event["at"] as? String else { throw invalid }
                _ = try utc.date(at)
                for key in ["from","to"] {
                    if let v = event[key], !(v is NSNull) {
                        guard let owner = v as? String,UUID(uuidString:owner) != nil else { throw invalid }
                        references.insert(owner)
                    }
                }
            }
        }
        let prefix = string(30)
        w.importedEnteredStages = prefix
        if !snapshot.isEmpty {
            let p = try ProgramIndex.snapshot(snapshot)
            guard p.machine == w.machine,p.id == w.importedPlanID,p.owner == nil || p.owner == w.startedUser else { throw invalid }
            if !prefix.isEmpty {
                let count = prefix.components(separatedBy:";").count
                guard p.stages.prefix(count).map(\.id).joined(separator:";") == prefix else { throw invalid }
            }
            w.program = p
        } else if !prefix.isEmpty { throw invalid }
        w.importedCompletedMs = try integer(31,w.elapsed)
        if try bool(32) {
            guard self[11] == "active",self[3].isEmpty,w.importedCompletedMs != nil,!snapshot.isEmpty else { throw invalid }
        }
        return (w,references)
    }
}
