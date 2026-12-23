import Foundation
import zlib

private extension Data {
    mutating func put16(_ value:Int) {
        append(UInt8(truncatingIfNeeded:value)); append(UInt8(truncatingIfNeeded:value >> 8))
    }
    mutating func put32(_ value:Int) { put16(value); put16(value >> 16) }
    func word(_ i:Int) -> Int { Int(self[i]) | Int(self[i+1]) << 8 }
    func long(_ i:Int) -> Int { word(i) | word(i+2) << 16 }
    func checksum(_ seed:uLong = 0) -> uLong {
        withUnsafeBytes { crc32(seed,$0.bindMemory(to:Bytef.self).baseAddress,uInt(count)) }
    }
}

final class BackupWriter {
    static let maximum = 2*1024*1024*1024
    private let handle:FileHandle
    private var central = Data()
    private var count = 0
    private var offset = 0
    private var payload = 0
    private let onWrite:(Int)->Void

    init(_ url:URL,onWrite:@escaping (Int)->Void = { _ in }) throws {
        self.onWrite = onWrite
        try Data().write(to:url,options:.withoutOverwriting)
        handle = try FileHandle(forWritingTo:url)
    }

    // CSV blocks are independently bounded. STORED (method 0) permits streaming
    // a single block at a time, with no archive-sized allocation or temporary file.
    func append(_ name:String,_ data:Data) throws {
        try Task.checkCancellation()
        guard count < 20000, payload + data.count <= Self.maximum, name.utf8.count < 100 else { throw TransferError.capacity }
        let crc = Int(data.checksum())
        var common = Data()
        common.put16(20); common.put16(0x800); common.put16(0)
        common.put16(0); common.put16(33)
        common.put32(crc); common.put32(data.count); common.put32(data.count)
        common.put16(name.utf8.count); common.put16(0)
        var local = Data()
        local.put32(0x04034b50); local.append(common); local.append(contentsOf:name.utf8)
        central.put32(0x02014b50); central.put16(20); central.append(common)
        central.put16(0); central.put16(0); central.put16(0); central.put32(0); central.put32(offset)
        central.append(contentsOf:name.utf8)
        try handle.write(contentsOf:local)
        try handle.write(contentsOf:data)
        offset += local.count+data.count
        count += 1
        payload += data.count
        onWrite(offset)
    }
    func finish() throws {
        try Task.checkCancellation()
        var end = Data()
        end.put32(0x06054b50); end.put16(0); end.put16(0); end.put16(count); end.put16(count)
        end.put32(central.count); end.put32(offset); end.put16(0)
        try handle.write(contentsOf:central)
        try handle.write(contentsOf:end)
        try handle.synchronize()
        try handle.close()
        onWrite(offset+central.count+end.count)
        try Task.checkCancellation()
    }
}

struct BackupParts {
    let version:Int
    let files:[String:URL]
    private static let legacy:Set<String> = ["manifest.txt","sessions.csv","samples.csv","workouts.csv"]

    private static func allowed(_ name:String) -> Bool {
        if legacy.contains(name) || name == "preferences.json" { return true }
        let pieces = name.components(separatedBy:"/")
        guard pieces.count == 2 else { return false }
        if pieces[0] == "avatars" {
            return pieces[1].hasSuffix(".jpg") && pieces[1].utf8.count == 68 &&
                pieces[1].dropLast(4).allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
        }
        let n = pieces[1].dropLast(4)
        return Table(rawValue:pieces[0]) != nil && pieces[1].hasSuffix(".csv") &&
            (1...6).contains(n.count) && n.allSatisfy { $0.isASCII && $0.isNumber }
    }

    static func unpack(_ url:URL,directory:URL,progress:(Int)->Void) throws -> Self {
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        let size = Int(try input.seekToEnd())
        let invalid = TransferError.format
        func read(_ start:Int,_ length:Int) throws -> Data {
            guard start >= 0, length >= 0, start+length <= size else { throw invalid }
            if length == 0 { return Data() }
            try input.seek(toOffset:UInt64(start))
            guard let result = try input.read(upToCount:length), result.count == length else { throw invalid }
            return result
        }
        guard try read(0,2) == Data([80,75]) else {
            guard size <= BackupWriter.maximum else { throw TransferError.capacity }
            return Self(version:0,files:["input.csv":url])
        }
        let tailSize = min(size,65557)
        let tail = try read(size-tailSize,tailSize)
        guard tailSize >= 22, let end = stride(from:tailSize-22,through:0,by:-1).first(where:{
            tail.long($0) == 0x06054b50 && $0+22+tail.word($0+20) == tailSize
        }), tail.long(end+4) == 0, tail.word(end+8) == tail.word(end+10) else { throw invalid }
        let count = tail.word(end+10)
        let central = tail.long(end+16)
        let limit = central+tail.long(end+12)
        guard limit == size-tailSize+end,count <= 20000 else { throw invalid }
        var cursor = central, bytes = 0
        var parts = [String:URL]()
        var ranges = [Range<Int>]()
        for i in 0..<count {
            try Task.checkCancellation()
            let h = try read(cursor,46)
            let nameSize = h.word(28), packed = h.long(20), length = h.long(24), mode = h.word(10)
            let flags = h.word(8), start = h.long(42)
            guard h.long(0) == 0x02014b50, nameSize < 100, flags & 0xf7f1 == 0,
                  mode == 0 || mode == 8, h.word(34) == 0, bytes+length <= BackupWriter.maximum,
                  let name = String(data:try read(cursor+46,nameSize),encoding:.utf8), Self.allowed(name),parts[name] == nil
                  else { throw invalid }
            cursor += 46+nameSize+h.word(30)+h.word(32)
            let local = try read(start,30)
            let dataStart = start+30+nameSize+local.word(28)
            guard local.long(0) == 0x04034b50,local.word(26) == nameSize,local.word(8) == mode,
                  local.word(6) == flags,try read(start+30,nameSize) == Data(name.utf8),
                  dataStart+packed <= central, mode != 0 || packed == length else { throw invalid }
            if flags & 8 == 0 {
                guard local.long(14) == h.long(16),local.long(18) == packed,local.long(22) == length else { throw invalid }
            }
            if name.hasPrefix("avatars/") && length > 2*1024*1024 { throw invalid }
            if name == "preferences.json" && length > 1024*1024 { throw invalid }
            if name == "manifest.txt" && length >= 128 { throw invalid }
            ranges.append(start..<(dataStart+packed))
            // Never resolve archive names as local paths.
            let target = directory.appendingPathComponent("part-\(i)")
            try Data().write(to:target,options:.withoutOverwriting)
            let output = try FileHandle(forWritingTo:target)
            defer { try? output.close() }
            try input.seek(toOffset:UInt64(dataStart))
            var remaining = packed, produced = 0, crc:uLong = 0
            var stream = z_stream()
            if mode == 8 {
                guard inflateInit2_(&stream,-MAX_WBITS,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw invalid }
            }
            defer { if mode == 8 { inflateEnd(&stream) } }
            var done = mode == 0
            func emit(_ data:Data) throws {
                guard produced+data.count <= length else { throw invalid }
                if !data.isEmpty {
                    produced += data.count
                    crc = data.checksum(crc)
                    try output.write(contentsOf:data)
                    progress(bytes+produced)
                }
            }
            var buffer = [UInt8](repeating:0,count:64*1024)
            while remaining > 0 {
                try Task.checkCancellation()
                guard var block = try input.read(upToCount:min(65536,remaining)),!block.isEmpty else { throw invalid }
                remaining -= block.count
                if mode == 0 { try emit(block); continue }
                guard !done else { throw invalid }
                try block.withUnsafeMutableBytes { (src:UnsafeMutableRawBufferPointer) in
                    stream.next_in = src.bindMemory(to:Bytef.self).baseAddress
                    stream.avail_in = uInt(src.count)
                    repeat {
                        try Task.checkCancellation()
                        let status = buffer.withUnsafeMutableBytes { (dst:UnsafeMutableRawBufferPointer) -> Int32 in
                            stream.next_out = dst.bindMemory(to:Bytef.self).baseAddress
                            stream.avail_out = uInt(dst.count)
                            return inflate(&stream,Z_NO_FLUSH)
                        }
                        let n = buffer.count-Int(stream.avail_out)
                        if n > 0 { try emit(Data(buffer.prefix(n))) }
                        if status == Z_STREAM_END {
                            guard stream.avail_in == 0,remaining == 0 else { throw invalid }
                            done = true
                            break
                        }
                        if status == Z_BUF_ERROR && stream.avail_in == 0 { break }
                        guard status == Z_OK else { throw invalid }
                    } while stream.avail_in > 0 || stream.avail_out == 0
                }
            }
            guard done,produced == length,Int(crc) == h.long(16) else { throw invalid }
            bytes += length
            parts[name] = target
        }
        guard cursor == limit,let manifest = parts["manifest.txt"] else { throw invalid }
        var prior = 0
        for r in ranges.sorted(by:{ $0.lowerBound < $1.lowerBound }) {
            guard r.lowerBound >= prior else { throw invalid }
            prior = r.upperBound
        }
        let text = try String(contentsOf:manifest,encoding:.utf8)
        guard let version = (1...8).first(where:{ text == ($0 < 3 ? "OpenMobi" : "OpenMOBI")+" backup \($0)\n" }) else { throw invalid }
        if version <= 6 {
            guard Set(parts.keys) == legacy else { throw invalid }
        } else {
            guard Set(parts.keys).intersection(legacy) == ["manifest.txt"] else { throw invalid }
            if version == 7 && parts.keys.contains(where:{ $0.hasPrefix("users/") || $0.hasPrefix("avatars/") }) { throw invalid }
            for table in Table.allCases where version == 8 || table != .users {
                let ids = parts.keys.filter { $0.hasPrefix(table.rawValue+"/") }.compactMap { Int($0.dropFirst(table.rawValue.count+1).dropLast(4)) }.sorted()
                guard !ids.isEmpty,ids.elementsEqual(ids.indices) else { throw invalid }
            }
        }
        return Self(version:version,files:parts)
    }
}
