import XCTest
@testable import OpenMOBI

final class ExchangeTests:XCTestCase {
    func testReportQuotesOnlyReservedCharacters() throws {
        let fields = ["Train","0","3,5","\"km\"","朝\r\n夜","x\ny","a\rb",""]
        let row = Exchange.row(fields,quoteAll:false)
        XCTAssertEqual(row,"Train,0,\"3,5\",\"\"\"km\"\"\",\"朝\r\n夜\",\"x\ny\",\"a\rb\",\r\n")
        var reader = RowReader()
        var rows = [[String]]()
        try reader.consume(Data(row.utf8),final:true) { cells,_ in rows.append(cells) }
        XCTAssertEqual(rows,[fields])
        XCTAssertEqual(Exchange.row(["Train",""]), "\"Train\",\"\"\r\n")
    }

    func testQuotedBOMAndUTF8Boundary() throws {
        var reader = RowReader()
        var rows = [[String]]()
        let data = Data("\u{feff}A,B\r\n\"体能👣\",\"一,\"\"quoted\"\"\r\n二\"\r\n".utf8)
        for c in data { try reader.consume(Data([c])) { cells,_ in rows.append(cells) } }
        try reader.consume(Data(),final:true) { cells,_ in rows.append(cells) }
        XCTAssertEqual(rows,[["A","B"],["体能👣","一,\"quoted\"\r\n二"]])
        XCTAssertThrowsError(try reader.consume(Data("\"bad".utf8),final:true) { _,_ in })
    }

    func testEmbeddedPlanAndSampleFields() throws {
        var w = Workout(device:"Bike",machine:"BIKE",family:"DEMO",staged:true)
        w.program = Program(title:"A, B\n骑行",machine:"BIKE",stages:[Stage(percent:5),Stage(target:30)])
        w.position = StageProgress(index:1)
        w.owner = Profile.legacy
        w.startedUser = Profile.legacy
        w.startedName = "'A"
        w.end = Date()
        w.elapsed = 5000
        w.weight = 70
        w.met = 5
        var parser = RowReader()
        var result:Workout?
        try parser.consume(Data(Exchange.sessions(w).utf8),final:true) { cells,line in
            if line == 1 { XCTAssertEqual(try Table.identify(cells).0,.sessions);return }
            result = try InputRow(cells,line:line,count:33,version:7).session(UTCReader()).0
        }
        XCTAssertEqual(result?.program,w.program)
        XCTAssertEqual(result?.startedName,"'A")
        XCTAssertEqual(Exchange.sessions(try XCTUnwrap(result)),Exchange.sessions(w))
        let r = Reading(watts:0,stride:0.8,force:30,steps:4,jumps:5,repetitions:10,load:1,dumbbellNumber:2)
        let data = Exchange.samples(w,points:[Point(id:1000,value:r)])
        var next = RowReader()
        try next.consume(Data(data.utf8),final:true) { cells,line in
            if line == 1 { return }
            let p = try InputRow(cells,line:line,count:26,version:6).point()
            XCTAssertEqual(p.1.value,r)
        }
    }
}
