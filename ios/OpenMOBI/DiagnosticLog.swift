import Foundation

// Storage is confined to one writer. Back pressure can discard a new trace,
// never a clear or export request. Neither file is part of a workout backup.
final class DiagnosticLog:@unchecked Sendable {
    enum Stream:String,CaseIterable {
        case events,packets
        var capacity:Int { self == .events ? 65536 : 32768 }
        var lifetime:Int { self == .events ? 48*3600 : 1800 }
        var exportAge:Int { min(86400,lifetime) }
    }
    private let root:URL
    // Inherit the caller's priority for explicit snapshots and clears. The
    // producer never waits for an earlier packet's file I/O.
    private let queue = DispatchQueue(label:"OpenMOBI.diagnostics")
    private var queued = 0
    private var sizes = [Stream:Int]()
    private var expires = [Stream:Int]()
    private var failed = false
    private let lock = NSLock()
    private var dropped = 0

    init(root:URL,now:Int = Int(Date().timeIntervalSince1970)) throws {
        var directory = root.appendingPathComponent("Diagnostics",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        self.root = directory
        for stream in Stream.allCases { _ = try compact(stream,now:now) }
    }
    private func file(_ stream:Stream) -> URL { root.appendingPathComponent(stream.rawValue+".txt") }
    private func compact(_ stream:Stream,now:Int,reserve:Int = 0) throws -> String {
        let url = file(stream)
        let exists = FileManager.default.fileExists(atPath:url.path)
        let original = exists ? try String(contentsOf:url,encoding:.utf8) : ""
        var rows = [(Int,String)](), size = 0
        // Leave room for subsequent packets instead of rewriting every line.
        let limit = reserve == 0 ? stream.capacity : min(stream.capacity-reserve,stream.capacity*7/8)
        for line in original.split(separator:"\n").reversed() {
            guard let time = Int(line.prefix(while:{ $0 != " " })),time <= now, time > now-stream.lifetime else { continue }
            let bytes = line.utf8.count+1
            if size+bytes > limit { break }
            rows.append((time,String(line)+"\n"))
            size += bytes
        }
        let retained = rows.reversed().map(\.1).joined()
        if !exists || retained != original {
            try Data(retained.utf8).write(to:url,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        }
        sizes[stream] = size
        expires[stream] = (rows.map(\.0).min() ?? now)+stream.lifetime
        return rows.reversed().filter { $0.0 > now-stream.exportAge }.map(\.1).joined()
    }
    func append(_ stream:Stream,_ text:String,now:Int = Int(Date().timeIntervalSince1970)) {
        lock.lock()
        guard queued < 256 else {
            dropped += 1
            lock.unlock()
            return
        }
        queued += 1
        lock.unlock()
        let bytes = Data(("\(now) "+text.prefix(512).replacingOccurrences(of:"\n",with:" ")+"\n").utf8)
        queue.async { [self] in
            defer { lock.lock(); queued -= 1; lock.unlock() }
            do {
                let overflow = (sizes[stream] ?? 0) + bytes.count > stream.capacity
                if overflow || now >= (expires[stream] ?? 0) {
                    _ = try compact(stream,now:now,reserve:overflow ? bytes.count : 0)
                }
                let handle = try FileHandle(forWritingTo:file(stream))
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf:bytes)
                sizes[stream,default:0] += bytes.count
                expires[stream] = min(expires[stream] ?? .max,now+stream.lifetime)
            } catch { failed = true;expires[stream] = 0 }
        }
    }
    func snapshot(now:Int = Int(Date().timeIntervalSince1970)) throws -> String {
        try queue.sync {
            lock.lock();let lost = dropped;lock.unlock()
            let header = "queueDropped=\(lost) writeError=\(failed)\n"
            return try header+compact(.events,now:now)+compact(.packets,now:now)
        }
    }
    func clear() throws {
        try queue.sync {
            for stream in Stream.allCases {
                try Data().write(to:file(stream),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                sizes[stream] = 0
                expires[stream] = 0
            }
            lock.lock();dropped = 0;lock.unlock()
            failed = false
        }
    }

    // Only published exercise endpoints. Do not dump serial, identity,
    // manufacturer strings, pairing metadata or the weight setup packet.
    static func bytes(_ data:Data,endpoint:String,redact:Bool = false) -> String {
        let known:Set<String> = ["ffe4","ffe3","8811","8812","8813","880f","2a37","2ad2","2ace","2ad1","2acd",
                                 "2ad9","2ada","2ad6","2acc","fff1","fff2","8902","8806","8801","8802"]
        guard !redact,known.contains(endpoint) else { return "[redacted]" }
        return data.prefix(64).map { String(format:"%02x",$0) }.joined()+(data.count > 64 ? " truncated" : "")
    }
}
