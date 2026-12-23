import XCTest
@testable import OpenMOBI

final class ReportTests:XCTestCase {
    func testAndroidDecimalTiesInTilesTotalsChartsAndFrozenExport() throws {
        // Expected values recorded with String.format on Android API 29.
        let en = Locale(identifier:"en_US"), de = Locale(identifier:"de_DE")
        for (n,places,result) in [(0.5,0,"1"),(10_100_770.5,0,"10100771"),
                                  (1.25,1,"1.3"),(-2.25,1,"-2.3"),(16.65,1,"16.7"),
                                  (0.125,2,"0.13"),(1.005,2,"1.01"),(2.685,2,"2.69")] {
            XCTAssertEqual(displayNumber(n,digits:places,locale:en),result)
            XCTAssertEqual(displayNumber(n,digits:places,locale:de),result.replacingOccurrences(of:".",with:","))
        }
        let dir = try TransferDirectory(), h = try History(root:dir.path)
        var w = Workout(device:"QA",machine:"BIKE",family:"FTMS",staged:false)
        w.elapsed = 10_000
        w.end = w.start.addingTimeInterval(10)
        w.calories = 36.5
        w.distance = 1_250
        try h.commit(w,point:Point(id:5_000,value:Reading(cadence:60.05,watts:36.5)))
        let totals = ActivityTotals([w])
        XCTAssertEqual(totals.energy,"37")
        XCTAssertEqual(totals.length(false).replacingOccurrences(of:",",with:"."),"1.3")
        let rate = MetricValue.reading("cadence",machine:"BIKE",family:"FTMS",live:Reading(cadence:60.05),
                                      session:w,totals:nil,imperial:false)
        XCTAssertEqual(rate.text.replacingOccurrences(of:",",with:"."),"60.1")
        XCTAssertEqual(SeriesMetric.power.format(36.5,imperial:false),"37")
        let label = DataMark(id:5000,value:60.05,segment:0).readout(.cadence,machine:"BIKE",imperial:false)
        XCTAssertEqual(label.replacingOccurrences(of:",",with:"."),"00:05 · 60.1 rpm")
        let stats = StatisticsReport([w],library:UserLibrary(language:"en"))
        let url = dir.path.appendingPathComponent("stats.csv")
        try stats.write(url,history:h)
        var rows = [[String]]()
        try RowReader.read(url) { cells,_ in rows.append(cells) }
        let cells = try XCTUnwrap(rows.last)
        XCTAssertEqual(rows.count,2)
        XCTAssertEqual(cells[8],"37")
        XCTAssertEqual(cells[9],"1.25")
        XCTAssertEqual(try h.list().first?.calories,36.5)
        XCTAssertEqual(try h.summary(w).metrics[.power]?.high,36.5)
    }

    func testAndroidReportPrecisionAndApplicableCounts() {
        let cases:[(String,[String],Bool)] = [
            ("ELLIPTICAL",[],true),("BIKE",[],true),("ROWER",["strokes"],true),
            ("TREADMILL",["steps_total"],true),("JUMP_ROPE",["jump_count","continuous_jumps","jump_interruptions"],false),
            ("DUMBBELL",["repetitions"],false)
        ]
        for (machine,counts,distance) in cases {
            let w = Workout(device:"v0.3.2 UI fixture",machine:machine,family:"DEMO",staged:false)
            XCTAssertEqual(w.reportCounts,counts)
            XCTAssertEqual(w.distanceApplicable,distance)
        }
        // V032ReportTest: the recorded max, not the currently connected device,
        // governs the percentages. 4/32 and 10/16 are exact half-percent ties.
        for (limit,percent) in [(24.0,[32,42,17]),(32,[24,31,13]),(16,[48,63,25])] {
            let r = SeriesMetric.resistance
            let mean = r.format(7.6,imperial:false,average:true,limit:limit)
            XCTAssertEqual(mean.replacingOccurrences(of:",",with:"."),"7.6 · \(percent[0])%")
            XCTAssertEqual(r.format(10,imperial:true,limit:limit),"10 · \(percent[1])%")
            XCTAssertEqual(r.format(4,imperial:true,limit:limit),"4 · \(percent[2])%")
        }
        XCTAssertEqual(SeriesMetric.resistance.format(0,imperial:false),"0")
        XCTAssertEqual(SeriesMetric.heart.format(nil,imperial:false),"—")
        XCTAssertEqual(SeriesMetric.pace.format(187.99,imperial:true),"03:07")
        XCTAssertEqual(SeriesMetric.pace.format(3661.7,imperial:false),"01:01:01")
        XCTAssertEqual(SeriesMetric.stride.format(0.86,imperial:false).replacingOccurrences(of:",",with:"."),"0.86")
    }

    func testGapAndValidZero() {
        let w = Workout(device:"Test",machine:"ROWER",family:"FTMS",staged:false)
        var info = SessionSummary()
        for (ms,h,v) in [(1000,120,2.0),(3000,0,0.0),(12000,144,4.0)] {
            info.add(Point(id:ms,value:Reading(speed:v,heart:h,watts:v)),workout:w)
        }
        info.finish()
        XCTAssertEqual(info.metrics[.heart]?.coverage,6000)
        XCTAssertEqual(info.metrics[.heart]?.average,140)
        XCTAssertEqual(info.metrics[.heart]?.points.map(\.segment),[0,1])
        XCTAssertEqual(info.metrics[.power]?.coverage,8000)
        XCTAssertEqual(info.metrics[.power]?.low,0)
        XCTAssertEqual(info.metrics[.pace]?.average ?? 0,4000/22.0,accuracy:0.00001)
        XCTAssertNil(w.captured?.resistanceMax)
    }
    func testPowerPlotOnlyPicksMeasuredValues() throws {
        // V031RegressionTest has two ten-second gaps followed by real zeroes.
        var series = MetricSeries(.power)
        for second in 0...60 {
            let watts:Double?
            switch second {
            case 0...10: watts = Double(40+4*second)
            case 21...40: watts = Double(100-2*(second-21))
            case 51...60: watts = 0
            default: watts = nil
            }
            series.add(Reading(watts:watts),at:second*1000,interval:second == 0 ? 0 : 1000)
        }
        series.reduce()
        XCTAssertEqual(series.coverage,40000)
        XCTAssertEqual(series.average,56)
        XCTAssertEqual(series.points.map(\.segment),Array(repeating:0,count:11)+Array(repeating:1,count:20)+Array(repeating:2,count:10))
        let five = try XCTUnwrap(series.nearest(to:5123))
        XCTAssertEqual(five.readout(.power,machine:"ELLIPTICAL",imperial:false).replacingOccurrences(of:",",with:"."),"00:05 · 60.0 W")
        XCTAssertEqual(series.nearest(to:15500)?.id,10000)
        XCTAssertEqual(series.nearest(to:16000)?.id,21000)
        XCTAssertEqual(series.nearest(to:59500)?.value,0)
        XCTAssertEqual(series.nearest(to:60001)?.id,60000)
        XCTAssertNil(series.nearest(to:.nan))
        XCTAssertNil(MetricSeries(.heart).nearest(to:0))
        let speed = DataMark(id:2500,value:16.09344,segment:0)
        XCTAssertEqual(speed.readout(.speed,machine:"BIKE",imperial:true).replacingOccurrences(of:",",with:"."),"00:02 · 10.0 mph")
    }
    func testDownsamplingAndSnapshot() throws {
        var w = Workout(device:"Test",machine:"ELLIPTICAL",family:"DEMO",staged:false)
        w.capabilities = try CapabilitySnapshot.capture(w,level:true,feedback:true,live:nil,scale:.demo)
        XCTAssertEqual(try CapabilitySnapshot.parse(w)?.resistanceMax,24)
        XCTAssertEqual(w.captured?.resistanceFeedback,"supported")
        XCTAssertEqual(w.captured?.observed?["RESISTANCE"],"unknown")
        var input = Workout(device:"Test",machine:"JUMP_ROPE",family:"V2",staged:false)
        input.capabilities = try CapabilitySnapshot.capture(input,level:false,feedback:false,live:nil,scale:nil)
        XCTAssertEqual(input.captured?.resistanceFeedback,"unknown")
        XCTAssertEqual(input.captured?.resistanceWrite,"unknown")
        XCTAssertNil(input.captured?.resistanceMax)
        input = Workout(device:"Test",machine:"BIKE",family:"FTMS",staged:false)
        input.capabilities = try CapabilitySnapshot.capture(input,level:false,feedback:true,live:Reading(resistance:0),
            scale:ResistanceScale(minimum:0,maximum:100,increment:0.5))
        XCTAssertEqual(input.captured?.resistanceFeedback,"supported")
        XCTAssertEqual(input.captured?.resistanceWrite,"unknown")
        XCTAssertEqual(input.captured?.observed?["RESISTANCE"],"supported")
        XCTAssertEqual(input.captured?.resistanceMin,0)
        input = Workout(device:"Test",machine:"BIKE",family:"HUANTONG",staged:false)
        input.capabilities = try CapabilitySnapshot.capture(input,level:true,feedback:false,live:nil,scale:.demo)
        XCTAssertEqual(input.captured?.resistanceFeedback,"unsupported")
        XCTAssertEqual(input.captured?.resistanceWrite,"supported")
        let changed = w.capabilities?.replacingOccurrences(of:"ELLIPTICAL",with:"BIKE")
        w.capabilities = changed
        XCTAssertThrowsError(try CapabilitySnapshot.parse(w))
        var series = MetricSeries(.power)
        for i in 1...18000 {
            let power = i == 170 ? 450 : i == 5501 ? 0 : i%55+20
            series.add(Reading(watts:Double(power)),at:1000*i,interval:1000)
        }
        series.reduce()
        XCTAssertEqual(series.points.first?.id,1000)
        XCTAssertEqual(series.points.last?.id,18000000)
        XCTAssertTrue(series.points.contains { $0.value == 450 })
        XCTAssertTrue(series.points.contains { $0.value == 0 })
        XCTAssertLessThanOrEqual(series.points.count,240)
    }
}

extension ReportTests {
    func testTrendAnchorAndArchiveControls() throws {
        var filter = RecordFilter()
        let calendar = filter.calendar
        func date(_ year:Int,_ month:Int,_ day:Int) -> Date {
            calendar.date(from:DateComponents(year:year,month:month,day:day,hour:12))!
        }
        let today = date(2026,1,10)
        filter.anchor = today
        XCTAssertNil(filter.shifted(1,now:today))
        filter.anchor = try XCTUnwrap(filter.shifted(-1,now:today))
        XCTAssertEqual(filter.anchor,date(2026,1,3))
        XCTAssertEqual(filter.shifted(1,now:today),today)
        filter.period = 1
        XCTAssertEqual(filter.shifted(-1,now:today),calendar.startOfDay(for:date(2025,12,1)))
        filter.period = 2
        XCTAssertEqual(filter.shifted(-1,now:today),calendar.startOfDay(for:date(2025,1,1)))
        filter.period = 3
        XCTAssertNil(filter.shifted(-1,now:today))
        XCTAssertNil(filter.shifted(1,now:today))
        filter.toggleArchive()
        filter.chooseYear(2024)
        filter.chooseMonth(2)
        let range = try XCTUnwrap(filter.interval(at:today,overview:false))
        XCTAssertEqual(range.start,calendar.startOfDay(for:date(2024,2,1)))
        XCTAssertEqual(range.end,calendar.startOfDay(for:date(2024,3,1)))
        filter.chooseYear(2025)
        XCTAssertEqual(filter.month,2)
        filter.chooseYear(0)
        XCTAssertEqual(filter.month,0)
        XCTAssertNil(filter.interval(at:today,overview:true))
        filter.chooseMonth(1,now:today)
        XCTAssertEqual(filter.year,2026)
        XCTAssertEqual(filter.month,1)
        XCTAssertEqual(recordDuration(59999),"00:59")
        XCTAssertEqual(recordDuration(3599999),"59:59")
        XCTAssertEqual(recordDuration(3600000),"01:00:00")
    }

    func testReportSourceAndBlankTitle() {
        var w = Workout(device:"QA",machine:"BIKE",family:"DEMO",staged:false)
        w.workoutName = " \n"
        XCTAssertNil(w.recordedTitle)
        XCTAssertEqual(w.energySourceKey,"energy_unknown")
        w.calories = 0
        XCTAssertEqual(w.energySourceKey,"measured_label")
        w.estimatedCalories = true
        XCTAssertEqual(w.energySourceKey,"energy_unknown")
        w.met = 5
        XCTAssertEqual(w.energySourceKey,"energy_met")
        w.energyModel = "mixed"
        XCTAssertEqual(w.energySourceKey,"energy_mixed")
    }
    @MainActor func testDeniedReportWriteThenRetryAndRawHeaders() throws {
        let dir = try TransferDirectory()
        let h = try History(root:dir.path)
        let view = TransferModel()
        var w = Workout(device:"QA",machine:"BIKE",family:"DEMO",staged:false)
        w.elapsed = 1000
        w.end = w.start.addingTimeInterval(1)
        try h.commit(w,point:Point(id:1000,value:Reading(cadence:40,watts:0)))
        let report = StatisticsReport([w],library:UserLibrary())
        let blocked = dir.path.appendingPathComponent("read-only",isDirectory:true)
        let fm = FileManager.default
        try fm.createDirectory(at:blocked,withIntermediateDirectories:false,attributes:[.posixPermissions:0o500])
        defer { try? fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:blocked.path) }
        let target = blocked.appendingPathComponent("report.csv")
        XCTAssertThrowsError(try report.write(target,history:h)) { error in
            view.error(error,writing:true)
            XCTAssertEqual(view.message,"transfer_permission")
        }
        XCTAssertFalse(fm.fileExists(atPath:target.path))
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:blocked.path)
        try report.write(target,history:h)
        let saved = try Data(contentsOf:target)
        XCTAssertTrue(saved.starts(with:[0xef,0xbb,0xbf]))
        XCTAssertThrowsError(try report.write(target,history:h))
        XCTAssertEqual(try Data(contentsOf:target),saved)
        let raw = dir.path.appendingPathComponent("sessions.csv")
        try h.writeSessions([w],to:raw)
        XCTAssertEqual(try Data(contentsOf:raw),Data(Exchange.sessions(w).utf8))
        let samples = dir.path.appendingPathComponent("samples.csv")
        try h.writeSamples(w,to:samples)
        XCTAssertTrue(try Data(contentsOf:samples).starts(with:Data(("\u{feff}"+Exchange.samplesHeader+"\r\n\"6\",").utf8)))
        XCTAssertEqual(try h.list().map(\.id),[w.id])
        XCTAssertEqual(try h.db.count("SELECT count(*) FROM samples"),1)
        view.error(CocoaError(.userCancelled))
        XCTAssertEqual(view.message,"backup_cancelled")
        view.error(CocoaError(.fileReadNoPermission))
        XCTAssertEqual(view.message,"transfer_permission")
        view.error(NSError(domain:NSCocoaErrorDomain,code:512,
                           userInfo:[NSUnderlyingErrorKey:POSIXError(.ENOSPC)]))
        XCTAssertEqual(view.message,"backup_space")
    }

    func testLocalizedFrozenReportAndSource() throws {
        let d = try TransferDirectory()
        let h = try History(root:d.path)
        var p = Profile(name:"=owner")
        p.preferences.imperial = true
        var lib = UserLibrary(profiles:[p],selected:p.id,language:"en")
        var w = Workout(device:"@test",machine:"ROWER",family:"FTMS",staged:false,
                        start:Date(timeIntervalSince1970:1704067200),zone:"Asia/Singapore")
        w.owner = p.id
        w.workoutName = " =test"
        w.weightSource = "user"
        w.metSource = "default"
        w.distance = 1609.344
        w.estimatedDistance = true
        w.elapsed = 10000
        w.end = w.start.addingTimeInterval(10)
        try h.commit(w,point:Point(id:1000,value:Reading(cadence:34,speed:0,heart:0,watts:0)))
        try h.commit(w,point:Point(id:10000,value:Reading(cadence:28,speed:4,heart:128,watts:120,estimated:true)))
        let report = StatisticsReport([w],library:lib)
        lib.preferences.imperial = false
        lib.language = "de"
        let url = d.path.appendingPathComponent("stats.csv")
        try report.write(url,history:h)
        var rows = [[String]]()
        try RowReader.read(url) { cells,_ in rows.append(cells) }
        XCTAssertEqual(rows.count,2)
        let header = rows[0],cells = rows[1]
        XCTAssertEqual(header.count,cells.count)
        XCTAssertEqual(header.count,64)
        XCTAssertEqual(header[7],"Active time")
        XCTAssertEqual(cells[7],"00:10")
        XCTAssertEqual(cells.last,"weight: User supplied; MET: Product default")
        XCTAssertTrue(cells[cells.count-8].contains("Distance; Overall average speed"))
        XCTAssertEqual(cells[0],"2024-01-01 08:00:00 +08:00")
        XCTAssertEqual(cells[3],"' =test")
        XCTAssertEqual(cells[4],"'@test")
        XCTAssertTrue(cells[5].hasPrefix("'=owner"))
        XCTAssertEqual(cells[try XCTUnwrap(header.firstIndex(of:"Distance (mi)"))],"1.00")
        XCTAssertEqual(cells[try XCTUnwrap(header.firstIndex(of:"Average Power (W)"))],"100")
        XCTAssertEqual(cells[try XCTUnwrap(header.firstIndex(of:"Minimum Power (W)"))],"0")
        XCTAssertTrue(cells[cells.count-8].contains("Power"))
        XCTAssertEqual(cells[cells.count-4],"2")
        XCTAssertFalse(header.contains(where:{ $0.contains("%1$") }))
    }
}

extension ReportTests {
    func testWeekSpanningNewYearAndArchivedMonths() throws {
        var filter = RecordFilter()
        let calendar = filter.calendar
        func date(_ y:Int,_ m:Int,_ d:Int) -> Date {
            calendar.date(from:DateComponents(year:y,month:m,day:d,hour:12))!
        }
        func finished(_ start:Date) -> Workout {
            var w = Workout(device:"QA",machine:"BIKE",family:"DEMO",staged:false,start:start)
            w.elapsed = 60000
            w.end = start.addingTimeInterval(60)
            return w
        }
        filter.anchor = date(2026,1,3)
        var sample = finished(date(2025,12,31))
        sample.calories = 42
        let next = finished(date(2026,1,1))
        let values = [sample,next,finished(date(2026,1,5))]
        let week = filter.buckets(values)
        XCTAssertEqual(week.map(\.label),["29","30","31","1","2","3","4"])
        XCTAssertEqual(RecordFilter.Bucket.axisLabels(week),week.map(\.label))
        XCTAssertEqual(RecordFilter.Bucket.axisLabels([]),[])
        XCTAssertEqual(week.map(\.minutes),[0,0,1,1,0,0,0])
        let totals = ActivityTotals(filter.rows(values,overview:true))
        XCTAssertNil(totals.calories)
        XCTAssertEqual(totals.knownCalories,42)
        XCTAssertEqual(totals.calorieCount,1)
        XCTAssertEqual(totals.count,2)
        XCTAssertEqual(totals.demo,2)
        XCTAssertEqual(totals.time,120000)
        filter.period = 1
        let month = filter.buckets(values)
        XCTAssertEqual(month.count,31)
        XCTAssertEqual(RecordFilter.Bucket.axisLabels(month),["1","8","16","23","31"])
        XCTAssertEqual(RecordFilter.Bucket.axisLabels(Array(month.prefix(28))),["1","7","14","21","28"])
        filter.period = 2
        XCTAssertEqual(filter.buckets(values).count,12)
        XCTAssertEqual(RecordFilter.Bucket.axisLabels(filter.buckets(values)),["1","3","6","9","12"])
        filter.period = 3
        XCTAssertEqual(filter.buckets(values).map(\.label),["2025","2026"])
        let recent = filter.rows([finished(date(2025,7,31)),finished(date(2025,8,1)),sample,next,values[2]],overview:false,at:filter.anchor)
        XCTAssertEqual(recent.count,3)
        filter.all = true
        filter.year = 2025
        filter.month = 12
        XCTAssertEqual(filter.rows(values,overview:false).map(\.id),[sample.id])
        filter.text = "2025-12-31"
        XCTAssertFalse(filter.matches(sample,library:UserLibrary()))
        filter.owner = "unassigned"
        XCTAssertTrue(filter.matches(sample,library:UserLibrary()))
        filter.source = 1
        XCTAssertFalse(filter.matches(sample,library:UserLibrary()))
        filter.source = 2
        filter.machine = "BIKE"
        XCTAssertTrue(filter.matches(sample,library:UserLibrary()))
        for term in ["2025/12/31","12月31日","2025年12月31日"," QA ","bike"] {
            filter.text = term
            XCTAssertTrue(filter.matches(sample,library:UserLibrary()),term)
        }
        for term in ["1/1","2026-1-1","2026年1月1日","1月1日"] {
            filter.text = term
            XCTAssertTrue(filter.matches(next,library:UserLibrary()),term)
            XCTAssertFalse(filter.matches(sample,library:UserLibrary()),term)
        }
        for term in ["%","_","2025/12/32","12月1日","2025-12-3_"] {
            filter.text = term
            XCTAssertFalse(filter.matches(sample,library:UserLibrary()),term)
        }
    }

    func testCorrectionRechecksOwnerAndActiveSessionInsideTransaction() throws {
        let root = try TransferDirectory()
        let store = try History(root:root.path)
        let first = Profile(name:"A"),second = Profile(name:"B")
        try store.writeLibrary(UserLibrary(profiles:[first,second],selected:first.id))
        var record = Workout(device:"QA",machine:"BIKE",family:"DEMO",staged:false)
        record.owner = first.id
        record.startedName = first.name
        record.startedUser = first.id
        record.weight = 72
        record.end = Date()
        try store.commit(record)
        try store.changeRecord(record,person:second)
        XCTAssertThrowsError(try store.changeRecord(record,person:nil))
        let copy = try History(root:root.path)
        let updated = try XCTUnwrap(copy.list().first)
        XCTAssertEqual(updated.owner,second.id)
        XCTAssertEqual(updated.startedUser,first.id)
        XCTAssertEqual(updated.startedName,first.name)
        XCTAssertEqual(updated.weight,72)
        XCTAssertEqual(try copy.library().selected,first.id)
        let active = Workout(device:"QA",machine:"BIKE",family:"DEMO",staged:false)
        try copy.commit(active)
        XCTAssertThrowsError(try store.changeRecord(updated,person:first))
        XCTAssertThrowsError(try store.changeRecord(updated,person:nil))
        try copy.remove(active)
        try store.changeRecord(updated,person:first)
        XCTAssertThrowsError(try store.changeRecord(record,person:nil))
        try store.changeRecord(try XCTUnwrap(store.list().first),person:nil)
        XCTAssertTrue(try store.list().isEmpty)
    }
}
