#if DEBUG
import XCTest
@testable import OpenMOBI

final class DatasetTests: XCTestCase {
    private let names = ["Demo A","Demo B","Demo C","Demo D"]
    func testDirectHistoryIncludesOnlyDemosWithinStoredSampleDates() throws {
        let day = Date(timeIntervalSince1970:1_767_225_600)
        func row(_ offset:Double,_ id:UUID = UUID(),family:String = "DEMO") -> Workout {
            var w = Workout(device:"QA",machine:"BIKE",family:family,staged:false,
                            id:id,start:day.addingTimeInterval(offset))
            w.elapsed = 60_000
            w.end = w.start.addingTimeInterval(60)
            return w
        }
        let first = row(-172800,DebugSamples.entries[0].id)
        let last = row(172800,DebugSamples.entries[1].id)
        let personal = row(100),atEnd = row(172860)
        let outside = [row(-172800.001),row(172860.001),row(260000),row(0,family:"V1")]
        XCTAssertNil(DebugSamples.historyRange(outside))
        let included = [last,personal,first,atEnd]
        let input = outside + included
        let interval = try XCTUnwrap(DebugSamples.historyRange(input))
        var scope = RecordFilter(owner:"all",source:2,requestedRange:interval,all:true,year:0)
        let demos = input.filter { scope.matches($0,library:UserLibrary()) }
        for overview in [true,false] {
            let rows = scope.rows(demos,overview:overview)
            XCTAssertEqual(rows.map(\.id),included.map(\.id))
            XCTAssertEqual(scope.buckets(rows).reduce(0) { $0 + $1.minutes },4)
        }
        scope.requestedRange = nil
        XCTAssertEqual(scope.rows(demos,overview:false).count,7)
        scope.toggleArchive()
        XCTAssertFalse(scope.all)
        XCTAssertNil(scope.requestedRange)
    }
    func testAndroidCalendarExchangeKeys() throws {
        let zone = try XCTUnwrap(TimeZone(identifier:"Asia/Singapore"))
        let data = DebugSamples(anchor:Date(timeIntervalSince1970:1_797_307_234.304),zone:zone,names:names)
        let first = data.fixture(DebugSamples.entries[0]).0
        XCTAssertEqual(first.exchangeID,"264ee6c8-86d1-3723-8cc3-112fde9c2726")
        XCTAssertEqual(first.originalStart,"2023-12-05T01:00:00Z")
        XCTAssertEqual(first.originalEnd,"2023-12-05T01:08:00Z")
        XCTAssertEqual(first.importedPlanID,"")
        let edge = try XCTUnwrap(DebugSamples.entries.first { $0.key == "boundary/0/6" })
        let workout = data.fixture(edge).0
        XCTAssertEqual(workout.originalStart,"2026-12-15T03:45:34.304Z")
        XCTAssertEqual(workout.originalEnd,"2026-12-15T03:59:34.304Z")
        XCTAssertEqual(data.profiles.last?.removedAt,1_797_307_234_304)
        let line = Exchange.sessionRow(workout)
        XCTAssertTrue(line.contains("\"\(workout.exchangeID)\",\"2026-12-15T03:45:34.304Z\""))
        XCTAssertFalse(line.contains("'free"))
        XCTAssertTrue(Exchange.sampleRow(workout.exchangeID,try XCTUnwrap(data.fixture(edge).1.first))
            .hasPrefix("\"6\",\"\(workout.exchangeID)\","))
    }
    func testCalendarSamplesMatchAndroidBinary64() throws {
        // These four sample fields are taken from Android's v1 data export.
        let data = DebugSamples(anchor:Date(timeIntervalSince1970:1_797_307_234.304),
                                zone:try XCTUnwrap(TimeZone(identifier:"Asia/Singapore")),names:names)
        func reading(_ key:String,_ time:Int) throws -> Reading {
            let entry = try XCTUnwrap(DebugSamples.entries.first { $0.key == key })
            return try XCTUnwrap(data.fixture(entry).1.first { $0.id == time }).value
        }
        XCTAssertEqual(try reading("base/1/JUMP_ROPE/10",409830).cadence,102.94220680393083)
        XCTAssertEqual(try reading("base/0/ELLIPTICAL/6",583728).watts,68.8295213186457)
        XCTAssertEqual(try reading("base/0/ROWER/1",185000).force,146.5897577926996)
        XCTAssertEqual(try reading("base/0/TREADMILL/31",132203).stepRate,147.62428468878326)
    }
    func testCalendarCoverageAndFixedIDs() throws {
        XCTAssertEqual(DebugSamples.entries.count,780)
        XCTAssertEqual(DebugSamples.ids.count,780)
        XCTAssertEqual(DebugSamples.users.first,"e400ff44-7813-353d-8aa4-4fe766b58ce8")
        XCTAssertEqual(DebugSamples.entries.first?.id.uuidString.lowercased(),"264ee6c8-86d1-3723-8cc3-112fde9c2726")
        XCTAssertEqual(DebugSamples.entries.last?.id.uuidString.lowercased(),"661552f5-f3a0-36cb-b3ec-861a60d99b72")
        for zone in ["Asia/Shanghai","Pacific/Kiritimati","America/New_York"] {
            for instant in ["2026-10-04T11:31:00Z","2027-01-01T00:00:01Z","2028-03-01T06:00:00Z"] {
                let anchor = try XCTUnwrap(ISO8601DateFormatter().date(from:instant))
                let set = DebugSamples(anchor:anchor,zone:try XCTUnwrap(TimeZone(identifier:zone)),names:names)
                var months = [String:Set<Date>]()
                var samples = 0
                for entry in DebugSamples.entries {
                    let (w,points) = set.fixture(entry)
                    XCTAssertLessThanOrEqual(try XCTUnwrap(w.end),anchor)
                    XCTAssertEqual(points.first?.id,0)
                    XCTAssertEqual(points.last?.id,w.elapsed)
                    XCTAssertEqual(points.last?.value.distance,w.distance)
                    XCTAssertEqual(points.last?.value.calories,w.calories)
                    if let user = entry.user, user < 3, entry.boundary == nil {
                        months["\(user)/"+w.machine,default:[]].insert(set.calendar.dateInterval(of:.month,for:w.start)!.start)
                    }
                    samples += points.count
                }
                XCTAssertEqual(samples,57612)
                XCTAssertEqual(months.count,18)
                XCTAssertTrue(months.values.allSatisfy { $0.count == 36 })
            }
        }
    }
    func testRepeatRepairRetireAndRestorePreservingUserChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(freshID())
        defer { try? FileManager.default.removeItem(at:root) }
        let db = try History(root:root)
        try db.loadSamples(names:names)
        let rows = try db.list()
        XCTAssertEqual(rows.count,780)
        XCTAssertEqual(rows.filter { $0.owner == nil }.count,36)
        XCTAssertEqual(rows.filter { $0.owner == DebugSamples.users[3] }.count,72)
        let first = try XCTUnwrap(rows.first)
        try db.db.execute("DELETE FROM samples WHERE session=? AND elapsed=0",[.text(first.id.uuidString)])
        XCTAssertEqual(try db.db.count("SELECT count(*) FROM samples"),57611)
        var lib = try db.library()
        lib.profiles[1].name = "Changed"
        lib.selected = lib.profiles[0].id
        try lib.save(Program(title:"Keep",machine:"BIKE",owner:lib.selected))
        try db.writeLibrary(lib)
        try db.loadSamples(names:names)
        XCTAssertEqual(try db.db.count("SELECT count(*) FROM samples"),57612)
        let preview = try db.samplePreview()
        XCTAssertEqual(preview.remove.count,2)
        XCTAssertEqual(preview.keep.count,1)
        try db.assign(first.id,to:first.owner == lib.selected ? lib.profiles[1].id : lib.profiles[0].id)
        XCTAssertThrowsError(try db.clearSamples(preview))
        var real = Workout(device:"User device",machine:"BIKE",family:"V1",staged:false)
        real.end = Date()
        try db.commit(real)
        try db.clearSamples(db.samplePreview())
        XCTAssertEqual(try db.list().map(\.id),[real.id])
        XCTAssertEqual(try db.library().current?.id,lib.selected)
        try db.loadSamples(names:names)
        XCTAssertEqual(try db.library().profiles[1].name,"Changed")
        XCTAssertEqual(try db.library().available.count,3)
        XCTAssertEqual(try db.list().count,781)
    }
}
#endif
