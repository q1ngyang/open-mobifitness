import XCTest
@testable import OpenMOBI

final class DiagnosticsTests:XCTestCase {
    func testDiagnosticsLifetimeBoundsAndRestart() throws {
        let scratch = try TransferDirectory(),stamp = 250000
        let log = try DiagnosticLog(root:scratch.path,now:stamp)
        let files = scratch.path.appendingPathComponent("Diagnostics")
        func stored(_ name:String) throws -> String {
            try String(contentsOf:files.appendingPathComponent(name+".txt"),encoding:.utf8)
        }
        log.append(.events,"opened",now:stamp)
        log.append(.packets,"telemetry",now:stamp)
        let live = try log.snapshot(now:stamp+1799)
        XCTAssertTrue(live.contains("telemetry"))
        let restart = try DiagnosticLog(root:scratch.path,now:stamp+1800)
        let later = try restart.snapshot(now:stamp+1800)
        XCTAssertFalse(later.contains("telemetry"))
        XCTAssertTrue(later.contains("opened"))
        XCTAssertFalse(try restart.snapshot(now:stamp+86400).contains("opened"))
        XCTAssertTrue(try stored("events").contains("opened"))
        _ = try restart.snapshot(now:stamp+172800)
        XCTAssertTrue(try stored("events").isEmpty)
        let now = stamp+200000
        for i in 0...300 {
            for stream in DiagnosticLog.Stream.allCases {
                restart.append(stream,"item-\(i)-"+String(repeating:"x",count:400),now:now)
            }
            if i%40 == 0 { _ = try restart.snapshot(now:now) }
        }
        let content = try restart.snapshot(now:now)
        XCTAssertTrue(content.contains("item-300-"))
        XCTAssertFalse(content.contains("item-0-"))
        XCTAssertLessThan(content.utf8.count,128*1024)
        XCTAssertLessThanOrEqual(try stored("packets").utf8.count,32*1024)
        XCTAssertLessThanOrEqual(try stored("events").utf8.count,64*1024)
        try restart.clear()
        XCTAssertTrue(try stored("packets").isEmpty)
        XCTAssertTrue(try stored("events").isEmpty)
    }

    func testDevicePreferenceAndRedaction() throws {
        let bytes = Data(repeating:255,count:80)
        XCTAssertEqual(DiagnosticLog.bytes(bytes,endpoint:"2a25"),"[redacted]")
        XCTAssertEqual(DiagnosticLog.bytes(bytes,endpoint:"fff2",redact:true),"[redacted]")
        XCTAssertEqual(DiagnosticLog.bytes(bytes,endpoint:"8813"),String(repeating:"ff",count:64)+" truncated")
        let scratch = try TransferDirectory()
        let radio = Radio()
        XCTAssertTrue(radio.tracing)
        radio.log = try DiagnosticLog(root:scratch.path)
        radio.packet(Data([0,92]),parsed:true,heart:true,endpoint:"2a37")
        radio.tracing = false
        radio.packet(Data([0,99]),parsed:true,heart:true,endpoint:"2a37")
        let report = try radio.report(demo:false)
        XCTAssertTrue(report.contains("len=2 005c"))
        XCTAssertFalse(report.contains("len=2 0063"))
        XCTAssertEqual(radio.packets(heart:true).parsed,2)
        try radio.clearEvents()
        XCTAssertFalse(try radio.report(demo:false).contains("005c"))
        XCTAssertEqual(radio.packets(heart:true).parsed,2)
        var lib = UserLibrary()
        lib.packetLogs = false
        let text = try PortablePreferences.shared(lib)
        var other = UserLibrary()
        try PortablePreferences.restore(text,groups:[],library:&other)
        XCTAssertNil(other.packetLogs)
        try PortablePreferences.restore(text,groups:[.devices],library:&other)
        XCTAssertEqual(other.packetLogs,false)
        let h = try History(root:scratch.path.appendingPathComponent("Workouts"))
        try h.writeLibrary(other)
        XCTAssertEqual(try History(root:h.root).library().packetLogs,false)
    }

    func testPacketChannelsAndSnapshotOmissions() throws {
        let scratch = try TransferDirectory()
        let radio = Radio()
        radio.log = try DiagnosticLog(root:scratch.path)
        let privateValue = Data("QA-private-serial".utf8)
        radio.packet(privateValue,parsed:true,heart:false,endpoint:"2a25")
        radio.packet(privateValue,parsed:true,heart:false,endpoint:"fff2",tx:true,redact:true)
        radio.packet(Data([0x80,0x04,1]),parsed:true,heart:false,endpoint:"2ad9")
        radio.packet(Data([0x00,0x48]),parsed:true,heart:true,endpoint:"2a37")
        radio.packet(Data([0x01]),parsed:false,heart:false,endpoint:"8814")
        radio.packet(Data([0x00]),parsed:true,heart:false,endpoint:"8811")
        let report = try radio.report(demo:false)
        XCTAssertFalse(report.contains("51412d70726976617465"))
        XCTAssertEqual(report.components(separatedBy:"[redacted]").count,4)
        XCTAssertTrue(report.contains("seq=6"))
        XCTAssertTrue(report.contains(" received=2 parsed=1 lastPacketAgeMs="))
        XCTAssertTrue(report.contains(" received=1 parsed=1 lastPacketAgeMs="))
        XCTAssertEqual(radio.packets(heart:false).received,2)
        XCTAssertEqual(radio.packets(heart:true).received,1)
        XCTAssertNotNil(radio.packets(heart:true).last)
        XCTAssertLessThan(report.utf8.count,128*1024)
        let reading = Feedback(target:0,readable:true,sentAt:0,reading:0)
        let confirmed = try radio.report(demo:false,feedback:reading,request:32,revision:45)
        XCTAssertTrue(confirmed.contains("resistanceControl=32 target=0.0 phase=matched expectsFeedback=true reading=0.0 resistanceRevision=45"))
        let setpoint = Feedback(target:7,readable:false,sentAt:1)
        let command = try radio.report(demo:false,feedback:setpoint,request:33,revision:45)
        XCTAssertTrue(command.contains("target=7.0 phase=writeOnly expectsFeedback=false reading=-"))
        let pending = try radio.report(demo:false,feedback:Feedback(target:4,readable:true),revision:46)
        XCTAssertTrue(pending.contains("resistanceControl=queued target=4.0 phase=sending"))
        XCTAssertLessThan(pending.utf8.count,128*1024)
    }
}

extension DiagnosticsTests {
    func testUpdateChannelRejectsDraftBetaAndOffProjectLinks() throws {
        func item(_ version:String, _ draft:Bool = false, _ pre:Bool = false,other:Bool = false) -> [String:Any] {
            ["tag_name":version,"draft":draft,"prerelease":pre,
             "html_url":"https://github.com/"+(other ? "other" : "q1ngyang")+"/open-mobifitness/releases/tag/"+version]
        }
        let bytes = try JSONSerialization.data(withJSONObject:[
            item("v0.3.9"),item("v0.3.10"),item("v1.0.0",true),item("v2.0.0",false,true),
            item("v10.0.0",other:true),item("v3.0.0-preview"),item("v0.3.6")])
        XCTAssertEqual(try StableRelease.latest(bytes,current:"0.3.7")?.tag_name,"v0.3.10")
        XCTAssertNil(try StableRelease.latest(bytes,current:"0.3.10"))
        XCTAssertThrowsError(try StableRelease.latest(Data("bad input".utf8),current:"0.3.7"))
    }
}
