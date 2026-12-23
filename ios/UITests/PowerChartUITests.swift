import XCTest
import UIKit

final class PowerChartUITests:OpenMOBIScenario {
    // Find the rendered data, independently of AX grouping and of the Y-axis
    // labels. The Android record has three strokes separated by two gaps.
    private func powerLine(below title:XCUIElement) throws -> CGRect {
        let screen = app.frame
        let text = title.frame
        let band = CGRect(x:text.minX,y:text.maxY+4,width:screen.maxX-text.minX,height:210)
        XCTAssertTrue(screen.contains(band))
        // Match the full-screen attachment. On an iPad the application
        // snapshot can omit the chart in the detail column. LandscapeLeft
        // screen attachments are stored in native portrait pixels.
        let shot = XCUIScreen.main.screenshot()
        let raw = try XCTUnwrap(shot.image.cgImage)
        let rotated = screen.width > screen.height && raw.height > raw.width
        print("POWER_SCREEN",screen,raw.width,raw.height,rotated)
        let full:CGImage
        if rotated {
            let size = CGSize(width:raw.height,height:raw.width)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size:size,format:format).image { _ in
                UIImage(cgImage:raw,scale:1,orientation:.left).draw(in:CGRect(origin:.zero,size:size))
            }
            full = try XCTUnwrap(image.cgImage)
        } else { full = raw }
        let scale = CGFloat(full.width)/screen.width
        XCTAssertEqual(CGFloat(full.height)/screen.height,scale,accuracy:0.01)
        let crop = band.offsetBy(dx:-screen.minX,dy:-screen.minY)
            .applying(CGAffineTransform(scaleX:scale,y:scale)).integral
        let image = try XCTUnwrap(full.cropping(to:crop))
        let w = image.width, h = image.height
        let context = try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,
            bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
        var runs:[ClosedRange<Int>] = []
        for x in 0..<w {
            let blue = (0..<h).contains { y in
                let i = (y*w+x)*4
                return bytes[i+2] > 180 && Int(bytes[i+2])-Int(bytes[i]) > 100 && bytes[i+1] < 205
            }
            guard blue else { continue }
            if let last = runs.last, CGFloat(x-last.upperBound) < scale*3 {
                runs[runs.count-1] = last.lowerBound...x
            } else {
                runs.append(x...x)
            }
        }
        print("VISIBLE_POWER",band,scale,runs)
        if runs.count != 3 {
            let evidence = XCTAttachment(screenshot:shot)
            evidence.name = "power-sampled-screen"
            evidence.lifetime = .keepAlways
            add(evidence)
        }
        XCTAssertEqual(runs.count,3)
        let start = CGFloat(try XCTUnwrap(runs.first?.lowerBound))/scale+1
        let end = CGFloat(try XCTUnwrap(runs.last?.upperBound))/scale-1
        XCTAssertGreaterThan(end-start,150)
        for (run,expected) in zip(runs,[(0.0,10.0),(21.0,40.0),(51.0,60.0)]) {
            let lo = (CGFloat(run.lowerBound)/scale+1-start)/(end-start)
            let hi = (CGFloat(run.upperBound)/scale-1-start)/(end-start)
            XCTAssertEqual(Double(lo*60),expected.0,accuracy:0.5)
            XCTAssertEqual(Double(hi*60),expected.1,accuracy:0.5)
        }
        return CGRect(x:crop.minX/scale+start,y:band.minY-screen.minY,width:end-start,height:band.height)
    }

    func testImportedPowerGapsAndZeros() throws {
        launch(["-curveFixture"])
        let large = app.frame.width >= 1000
        if large {
            XCUIDevice.shared.orientation = .landscapeLeft
            Thread.sleep(forTimeInterval:1)
        }
        defer { XCUIDevice.shared.orientation = .portrait }
        tap("History")
        let record = "record-DA8F8119-7FBA-3070-BDDF-C8DD45CF4F5D"
        tap(record)
        let power = app.buttons["report-series-POWER"].firstMatch
        let heart = app.buttons["report-series-HEART"].firstMatch
        let readout = app.descendants(matching:.any)["detail-chart-readout"].firstMatch
        // The plot repeats the selected metric's average below the graph.
        // On a wide iPad both lists are visible and either can come first in AX.
        let table = app.descendants(matching:.any)["report-table"].firstMatch
        if large { XCTAssertTrue(table.waitForExistence(timeout:5)) }
        let summary:XCUIElement = large ? table : app
        let mean = summary.descendants(matching:.any)["report-mean-POWER"].firstMatch
        locate(mean)
        XCTAssertTrue((mean.label+" "+(mean.value as? String ?? "")).contains("56"),mean.description)
        shot("power-summary")
        revealSeries(power)
        shot("power-line")
        XCTAssertTrue(readout.waitForExistence(timeout:5))
        let plot = try powerLine(below:readout)
        if large {
            XCTAssertTrue(app.buttons["close-detail"].firstMatch.exists)
            let high = table.descendants(matching:.any)["report-high-POWER"].firstMatch
            let low = table.descendants(matching:.any)["report-low-POWER"].firstMatch
            XCTAssertTrue(high.isHittable && low.isHittable)
            print("POWER_COLUMNS",mean.frame,high.frame,low.frame,readout.frame)
            XCTAssertLessThanOrEqual(mean.frame.maxX,high.frame.minX)
            XCTAssertLessThanOrEqual(high.frame.maxX,low.frame.minX)
            XCTAssertGreaterThan(readout.frame.minX,mean.frame.maxX)
            XCTAssertGreaterThan(readout.frame.minX,low.frame.maxX)
        }
        func check(_ second:CGFloat,_ expected:String) {
            print("PLOT_TAP",plot,second)
            app.coordinate(withNormalizedOffset:.zero).withOffset(
                CGVector(dx:plot.minX+plot.width*second/60,dy:plot.midY)).tap()
            let predicate = NSPredicate(format:"label == %@",expected)
            let ready = XCTNSPredicateExpectation(predicate:predicate,object:readout)
            let result = XCTWaiter.wait(for:[ready],timeout:4)
            XCTAssertEqual(result,.completed,readout.label)
            print("PLOT_VALUE",readout.label)
        }
        check(5,"00:05 · 60.0 W")
        shot("power-point")
        check(14,"00:10 · 80.0 W")
        check(18,"00:21 · 100.0 W")
        check(55,"00:55 · 0.0 W")
        shot("power-zero")
        locate(heart,up:false)
        heart.tap()
        XCTAssertTrue(heart.isSelected)
        let none = app.staticTexts["No measured data available"].firstMatch
        locate(none)
        XCTAssertFalse(readout.exists)
        shot("power-missing-heart")
        power.tap()
        XCTAssertTrue(readout.waitForExistence(timeout:5))
        XCTAssertFalse(readout.label.contains("00:55"))
        shot("power-restored")
        if large { tap("close-detail") } else { app.navigationBars.buttons.element(boundBy:0).tap() }
        XCTAssertTrue(app.buttons[record].firstMatch.waitForExistence(timeout:6))
    }
}
