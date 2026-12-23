import XCTest
@testable import OpenMOBI

final class DashboardTests:XCTestCase {
    func testMeterDraftDoesNotDiscardUserOrderOrOverwriteAnotherWindow() throws {
        var library = UserLibrary()
        let person = Profile(name:"A")
        try library.save(person)
        library.selected = person.id
        // DisplayPreferences.selected on Android, before saving any overrides.
        let cycle = ["distance","calories","cadence","heart_rate","power","speed"]
        let instant = ["cadence","heart_rate","power","speed"]
        let examples:[(String,String,[String],[String])] = [
            ("ELLIPTICAL","resistance",cycle,instant),
            ("BIKE","resistance",cycle,instant),
            ("ROWER","stroke_rate",["distance","calories","stroke_rate","heart_rate","power","pace"],
             ["stroke_rate","heart_rate","power","pace"]),
            ("TREADMILL","speed",["distance","calories","speed","heart_rate","step_rate","incline"],
             ["step_rate","heart_rate","speed","incline"]),
            ("JUMP_ROPE","jump_count",["jump_count","calories","jump_rate","heart_rate","continuous_jumps","jump_interruptions"],
             ["jump_rate","heart_rate","continuous_jumps"]),
            ("DUMBBELL","repetitions",["repetitions","load_weight","duration","heart_rate"],["heart_rate","load_weight"])
        ]
        for (machine,small,expanded,monitor) in examples {
            for free in [true,false] {
                let record = MetricDraft(library:library,machine:machine,control:false,free:free)
                XCTAssertEqual(record.choices["compact"],["duration",small],machine)
                XCTAssertEqual(record.choices["expanded"],expanded,machine)
            }
            let control = MetricDraft(library:library,machine:machine,control:true,free:false)
            XCTAssertEqual(control.choices["compact"],Array(monitor.prefix(2)),machine)
            XCTAssertEqual(control.choices["expanded"],monitor,machine)
            try control.apply(to:&library)
            XCTAssertTrue(library.preferences.metrics.isEmpty)
        }
        let imported = ["duration","calories","cadence","distance","speed","power"]
        library.preferences.metrics["expanded.ELLIPTICAL"] = imported
        var draft = MetricDraft(library:library,machine:"ELLIPTICAL",control:true,free:false)
        XCTAssertEqual(draft.choices["training"],["cadence","heart_rate","power","speed"])
        XCTAssertEqual(draft.choices["expanded"],imported)
        let custom = ["calories","duration","speed","cadence","distance","average_speed"]
        draft.choices["training"] = custom
        draft.choices["compact"] = ["power","speed"]
        let original = library
        try draft.apply(to:&library)
        XCTAssertEqual(library.preferences.metrics["expanded.ELLIPTICAL"],imported)
        XCTAssertEqual(library.preferences.metrics["compact.ELLIPTICAL"],["power","speed"])
        for control in [false,true] {
            XCTAssertEqual(MetricCatalog.selected(library.preferences,machine:"ELLIPTICAL",scope:"training",control:control),custom)
        }
        XCTAssertThrowsError(try draft.apply(to:&library))
        library = original
        library.selected = nil
        XCTAssertThrowsError(try draft.apply(to:&library))
        library = original
        draft.choices["compact"] = []
        XCTAssertThrowsError(try draft.apply(to:&library))
        XCTAssertEqual(library,original)
    }

    func testGridFollowsWindowAndTextSize() {
        func grid(_ width:CGFloat, count:Int = 6, pad:Bool = true, scale:CGFloat = 1) -> MetricGrid {
            MetricGrid(width:width,scale:scale,count:count,spacious:pad,accessibility:false)
        }
        for width in [350,398,470,539] {
            XCTAssertEqual(grid(CGFloat(width)).columns,3)
            XCTAssertEqual(grid(CGFloat(width)).capacity,6)
        }
        XCTAssertEqual(grid(370,pad:false).capacity,4)
        XCTAssertEqual(grid(440,pad:false).capacity,6)
        XCTAssertEqual(grid(430,count:4).columns,2)
        XCTAssertEqual(grid(430,scale:1.4).columns,2)
        XCTAssertEqual(grid(430,scale:2).columns,1)
    }

    func testPresetRules() {
        for input in ["1,2,","1,1","0","-1","2.5","25","2,3,4,5,6","NaN"] { XCTAssertNil(PresetEdit.parse(input)) }
        XCTAssertEqual(PresetEdit.parse(""),[])
        XCTAssertEqual(PresetEdit.parse("4，8, 12, 18"),[4,8,12,18])
    }
    func testLiveUnitsRemainVisibleOnSignalLoss() {
        for (machine,key,unit) in [("ELLIPTICAL","cadence","rpm"),("ELLIPTICAL","power","W"),
                                  ("BIKE","heart_rate","bpm"),("ROWER","stroke_rate","spm"),
                                  ("ROWER","target_cadence","spm"),("ROWER","pace","/500 m"),
                                  ("TREADMILL","step_rate","spm"),("TREADMILL","average_speed","mph"),
                                  ("JUMP_ROPE","jump_rate","/min"),("DUMBBELL","load_weight","lb")] {
            let stale = MetricValue.reading(key,machine:machine,family:"V2",live:nil,session:nil,totals:nil,imperial:true)
            XCTAssertEqual(stale.unit,unit,key)
            XCTAssertEqual(stale.text,"—",key)
            XCTAssertFalse(stale.estimated)
            XCTAssertEqual(stale.spoken,loc("noReading"))
            XCTAssertEqual(stale.visible,"—")
        }
    }
    func testMetricFormatting() {
        let raw = Reading(cadence:62,resistance:0,speed:2,heart:120,watts:0,estimated:true,stride:0.72,load:6)
        func metric(_ key:String) -> MetricValue {
            .reading(key,machine:"ROWER",family:"V2",live:raw,session:nil,totals:nil,imperial:false)
        }
        XCTAssertEqual(metric("pace").visible,label("minutes_seconds",4,10)+" /500 m")
        let split = MetricValue.reading("pace",machine:"ROWER",family:"FTMS",
                                       live:Reading(speed:3),session:nil,totals:nil,imperial:true)
        XCTAssertEqual(split.visible,label("minutes_seconds",2,47)+" /500 m")
        XCTAssertTrue(metric("pace").spoken.hasSuffix(loc("unit./500 m")))
        XCTAssertTrue(metric("stroke_rate").spoken.hasSuffix(loc("unit.spm")))
        let treadmill = MetricValue.reading("step_rate",machine:"TREADMILL",family:"FTMS",
                                            live:Reading(stepRate:147),session:nil,totals:nil,imperial:false)
        XCTAssertTrue(treadmill.spoken.hasSuffix(loc("unit.steps")))
        XCTAssertNotEqual(loc("unit.steps"),loc("unit.spm"))
        let rope = MetricValue.reading("jump_rate",machine:"JUMP_ROPE",family:"FTMS",
                                       live:Reading(cadence:120),session:nil,totals:nil,imperial:false)
        let weight = MetricValue.reading("load_weight",machine:"DUMBBELL",family:"FTMS",
                                         live:Reading(load:12),session:nil,totals:nil,imperial:false)
        XCTAssertEqual(rope.visible,"120 /min")
        let mass = Catalog.language.hasPrefix("de") ? "12,0" : "12.0"
        XCTAssertEqual(weight.visible,mass + " kg")
        XCTAssertEqual(rope.spoken,"120 " + loc("unit./min"))
        XCTAssertEqual(weight.spoken,mass + " " + loc("unit.kg"))
        XCTAssertEqual(metric("resistance").visible,"0")
        XCTAssertEqual(metric("stride").visible,"≈72 cm")
        XCTAssertEqual(metric("power").visible,"≈0 W")
        XCTAssertEqual(metric("distance").visible,"—")
        XCTAssertEqual(metric("force").visible,"—")
        for type in machines {
            var p = PersonalSettings()
            let keys = MetricCatalog.choices(type)
            for (scope,max) in [("compact",2),("expanded",6),("training",12)] {
                p.metrics[scope+"."+type] = keys + keys
                XCTAssertEqual(MetricCatalog.selected(p,machine:type,scope:scope),Array(keys.prefix(max)))
            }
        }
    }
}
