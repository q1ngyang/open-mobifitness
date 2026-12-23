import XCTest
import OpenProtocol
@testable import OpenMOBI

// Fixed synthetic oracles from the original Android binaries. Only the test
// bundle includes these TSVs. Exercise the Native bridge up to the Swift
// readings consumed by the UI, without a peripheral or transport.
final class OracleTests: XCTestCase {
    private func rows(_ table: String, count: Int) throws -> [[String]] {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:table,withExtension:"tsv"))
        let data = try String(contentsOf:url,encoding:.utf8)
            .split(whereSeparator:\.isNewline).filter { !$0.hasPrefix("#") }
        let width = try XCTUnwrap(data.first).components(separatedBy:"\t").count
        let result = data.dropFirst().map { String($0).components(separatedBy:"\t") }
        XCTAssertEqual(result.count,count,table)
        XCTAssertTrue(result.allSatisfy { $0.count == width },table)
        return result
    }

    private func buffer(_ hex: String) throws -> KotlinByteArray {
        let text = Array(hex.utf8)
        var packet = Data()
        guard text.count.isMultiple(of:2) else { throw TransferError.format }
        for i in stride(from:0,to:text.count,by:2) {
            let pair = String(decoding:text[i..<i+2],as:UTF8.self)
            packet.append(try XCTUnwrap(UInt8(pair,radix:16)))
        }
        return bytes(packet)
    }

    private func check(_ reading: Reading, field: String, expected: String, at row: Int) throws {
        let value: Double?
        switch field {
        case "Cadence": value = reading.cadence
        case "SpeedMps": value = reading.speed
        case "Resistance": value = reading.resistance
        case "HeartBpm": value = reading.heart.map(Double.init)
        case "PowerW": value = reading.watts
        case "DistanceM": value = reading.distance
        case "CaloriesKcal": value = reading.calories
        case "InclinePercent": value = reading.incline
        case "StepRate": value = reading.stepRate
        case "StrideM": value = reading.stride
        case "Strokes": value = reading.strokes.map(Double.init)
        case "JumpCount": value = reading.jumps.map(Double.init)
        case "DeviceDurationSec": value = reading.deviceSeconds.map(Double.init)
        case "ContinuousJumps": value = reading.continuousJumps.map(Double.init)
        case "JumpInterruptions": value = reading.interruptions.map(Double.init)
        case "Repetitions": value = reading.repetitions.map(Double.init)
        case "DumbbellFewActions": value = reading.dumbbellFew.map(Double.init)
        case "DumbbellActionNumber": value = reading.dumbbellNumber.map(Double.init)
        case "LoadKg": value = reading.load
        default: return XCTFail("Unrecognized oracle column \(field)")
        }
        let context = "\(field) line \(row+3)"
        if expected.isEmpty { XCTAssertNil(value,context) }
        else {
            let actual = try XCTUnwrap(value,context)
            XCTAssertEqual(actual,try XCTUnwrap(Double(expected)),accuracy:1e-9,context)
        }
    }

    private func checkOrderedPackets(_ name: String, expected: [String:Int], packets:[String:Int]) throws {
        let table = try rows(name+"-intl-2.1.14",count:expected.values.reduce(0,+))
        var scenario = "", index = ""
        var decoder: AppleDecoder?
        var totals = [String:Int]()
        var inputs = [String:Int]()
        var last = Reading()
        for (i,r) in table.enumerated() {
            if r[0] != scenario {
                scenario = r[0]
                index = ""
                let service = try XCTUnwrap(["V1":"ffe0","V2":"8800","HUANTONG":"fff0"][r[1]])
                let next = AppleDecoder(name:r[2] == "11" ? "MOBI-E" : "MOBI-B",discovered:service)
                if r[1] == "V2" {
                    func send(_ key:String,_ columns:[Int]) throws {
                        let values = try columns.map { try XCTUnwrap(UInt8(r[$0])) }
                        _ = next.input(key:key,bytes:bytes(Data(values)),now:0)
                    }
                    try send("8802",[2,3])
                    try send("8801",[6])
                    try send("8805",[4])
                    if !r[5].isEmpty { _ = try next.input(key:"8803",bytes:buffer(r[5]),now:0) }
                }
                decoder = next
            }
            let d = try XCTUnwrap(decoder)
            if r[7] != index {
                index = r[7]
                inputs[r[9],default:0] += 1
                let time = Int64(i+1)
                let accepted = try d.input(key:r[9],bytes:buffer(r[8]),now:time)
                if r[4] != "0" || r[9] != "8811" { XCTAssertTrue(accepted,"packet \(i+3)") }
                last = Reading.decode(d.reading(now:time))
                XCTAssertFalse(d.mechanicalWriteAllowed)
                if ["12","16"].contains(r[2]) {
                    XCTAssertFalse(d.allowsLevel)
                    XCTAssertNil(d.target(level:1))
                    XCTAssertNil(d.statusCommand(status:1))
                }
            }
            // Keep the vendor's substituted value in the file. A pulse with
            // zero magnets must invalidate cadence instead of inventing it.
            let invalid = r[9] == "8811" && r[4] == "0" && r[10] == "Cadence"
            try check(last,field:r[10],expected:invalid ? "" : r[11],at:i)
            totals[r[9],default:0] += 1
        }
        XCTAssertEqual(totals,expected)
        XCTAssertEqual(inputs,packets)
        print("ORACLE",name,"packets",inputs,"fields",totals)
    }

    func testV1V2PulseAggregateAndHuanTong() throws {
        try checkOrderedPackets("packets",expected:["ffe4":1132,"8811":220,"8813":4200,"fff1":12],
                                packets:["ffe4":368,"8811":220,"8813":720,"fff1":12])
    }

    func testJumpRopeAndDumbbellReadings() throws {
        // The fixed Android vectors include 22 separate dumbbell load
        // notifications, each with one LoadKg field on 8812.
        try checkOrderedPackets("equipment",expected:["8812":22,"8813":1640],
                                packets:["8812":22,"8813":328])
    }

    func testVendorFTMSHandlerConversions() throws {
        // Handler fields, not the raw FTMS packet decoder. "MOBI" picks the
        // vendor handler with the default (two-byte first) header preference.
        let table = try rows("ftms-handler-intl-2.1.14",count:1088)
        var counts = [String:Int]()
        for (i,r) in table.enumerated() {
            let d = AppleDecoder(name:"MOBI",discovered:"1826")
            XCTAssertTrue(try d.input(key:r[1],bytes:buffer(r[2]),now:0))
            XCTAssertTrue(d.vendorControl)
            XCTAssertFalse(d.allowsLevel)
            try check(.decode(d.reading(now:0)),field:r[3],expected:r[4],at:i)
            counts[r[1],default:0] += 1
        }
        XCTAssertEqual(counts,["2acd":256,"2ace":288,"2ad1":288,"2ad2":256])
        print("ORACLE FTMS",counts)
    }

    func testStandardFTMSAndIndependentHeartExpiry() throws {
        let bike = AppleDecoder(name:"Bike",discovered:"1826,180d")
        let band = AppleDecoder(name:"Pulse",discovered:"180d")
        XCTAssertFalse(bike.vendorControl)
        XCTAssertTrue(try bike.input(key:"2ad2",bytes:buffer("4400000078000000"),now:2000))
        XCTAssertTrue(try bike.input(key:"2a37",bytes:buffer("017d00"),now:2500))
        XCTAssertTrue(try band.input(key:"2a37",bytes:buffer("005e"),now:50))
        XCTAssertFalse(try band.input(key:"2a37",bytes:buffer("0000"),now:300))
        XCTAssertFalse(try band.input(key:"2a37",bytes:buffer("017d"),now:500))
        let reading = Reading.decode(bike.reading(now:2500))
        XCTAssertEqual(reading.cadence,60)
        XCTAssertEqual(reading.watts,0)
        XCTAssertEqual(reading.heart,125)
        XCTAssertNil(bike.target(level:2))
        func pulse(_ t:Int64) -> Int? { (band.pulse(now:t) ?? bike.pulse(now:t))?.intValue }
        XCTAssertEqual(pulse(10049),94)
        XCTAssertEqual(pulse(10050),125)
        XCTAssertNil(pulse(12500))
        XCTAssertTrue(try band.input(key:"2a37",bytes:buffer("016800"),now:12600))
        band.clearUser()
        bike.clearUser()
        XCTAssertNil(pulse(12601))
        XCTAssertNil(Reading.decode(bike.reading(now:12601)).cadence)
    }

    func testAndroidV011Baseline() throws {
        let table = try rows("v011-baseline",count:576)
        for (i,r) in table.enumerated() {
            let decoder = AppleDecoder(name:"MB-EP",discovered:"ffe0")
            let packet = try buffer(r[0])
            XCTAssertTrue(decoder.input(key:"ffe4",bytes:packet,now:100))
            let first = Reading.decode(decoder.reading(now:100))
            try check(first,field:"Cadence",expected:r[1],at:i)
            try check(first,field:"Resistance",expected:r[2],at:i)
            try check(first,field:"HeartBpm",expected:r[3],at:i)
            if first.resistance != nil {
                decoder.activeSecond()
                XCTAssertTrue(decoder.input(key:"ffe4",bytes:packet,now:1100))
                try check(.decode(decoder.reading(now:1100)),field:"PowerW",expected:r[4],at:i)
                XCTAssertEqual(try XCTUnwrap(decoder.energyPower?.doubleValue),try XCTUnwrap(Double(r[6])),accuracy:1e-9)
            }
            XCTAssertNil(decoder.target(level:0))
            XCTAssertNil(decoder.target(level:25))
            XCTAssertNil(Reading.decode(decoder.reading(now:11101)).heart)
        }
    }
}
