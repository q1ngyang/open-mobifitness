import XCTest
import UIKit

private enum PictureMeasurementError:Error { case missingBrand,invalidBounds }

extension XCUIApplication {
    // The three window controls belong to iPadOS. Some simulator runtimes
    // composite them above the app without exposing a Zoom accessibility
    // element. Resolve that control inside the upper left of our window.
    private func greenWindowControl(_ display:CGRect, in window:CGRect, name:String = "window-zoom") -> CGRect? {
        let screenshot = XCUIScreen.main.screenshot()
        XCTContext.runActivity(named:"Window controls") { activity in
            let photo = XCTAttachment(screenshot:screenshot)
            photo.name = name
            photo.lifetime = .keepAlways
            activity.add(photo)
        }
        guard let image = screenshot.image.cgImage else { return nil }
        let w = 212, h = 108
        guard let context = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x:-window.minX,y:CGFloat(h)+window.minY-display.height)
        if display.width > display.height && image.height > image.width {
            context.translateBy(x:display.width,y:0)
            context.rotate(by:.pi/2)
            context.draw(image,in:CGRect(x:0,y:0,width:display.height,height:display.width))
        } else {
            context.draw(image,in:display)
        }
        guard let bytes = context.data?.assumingMemoryBound(to:UInt8.self) else { return nil }
        var green = CGRect.null
        for y in 0..<h {
            for x in 0..<w {
                let offset = (y*w+x)*4
                let g = Int(bytes[offset+1])
                if g > 120 && g > Int(bytes[offset])+30 && g > Int(bytes[offset+2])+20 {
                    green = green.union(CGRect(x:x,y:y,width:1,height:1))
                }
            }
        }
        print("DISPLAY_ZOOM_BUTTON",green)
        return green.isNull ? nil : green
    }

    private func zoomControl(_ display:CGRect, in window:CGRect) -> CGPoint? {
        guard let green = greenWindowControl(display,in:window) else { return nil }
        guard (11...54).contains(green.width),(11...54).contains(green.height),
              abs(green.width-green.height)<5,green.midX>55 else { return nil }
        return CGPoint(x:green.midX,y:green.midY)
    }

    private func windowControls(_ display:CGRect, window:XCUIElement) -> XCUICoordinate? {
        let origin = window.coordinate(withNormalizedOffset:.zero)
        guard let green = greenWindowControl(display,in:window.frame,name:"window-dots"),
              (3...10).contains(green.width), (3...10).contains(green.height),
              (44...62).contains(green.midX) else { return nil }
        // The status bar shifts the three dots down when a tiled window
        // touches the top edge. Use the middle dot for tap and long press.
        let controls = origin.withOffset(CGVector(dx:green.midX-10,dy:green.midY))
        return display.contains(controls.screenPoint) ? controls : nil
    }

    func openArrangementMenu(_ display:CGRect, window:XCUIElement) {
        guard let controls = windowControls(display,window:window) else {
            XCTFail("No collapsed iPadOS window controls")
            return
        }
        controls.press(forDuration:1.25)
    }

    // iPadOS remembers the last window position across launches. Restore
    // only the app under test before measuring the display or starting a
    // fresh tiling gesture. The app's own frame can be smaller than the screen.
    func fullScreenForMeasurement(landscape:Bool = false, anchor:String = "start") -> CGRect {
        let bounds = XCUIApplication(bundleIdentifier:"com.apple.springboard").frame
        let short = min(bounds.width,bounds.height)
        let long = max(bounds.width,bounds.height)
        let display = CGRect(x:0,y:0,width:landscape ? long : short,height:landscape ? short : long)
        let window = windows.containing(.button,identifier:anchor).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout:10))
        let inner = display.insetBy(dx:2,dy:2)
        XCTAssertGreaterThan(short,0)
        print("DISPLAY_WINDOW",display,frame,window.frame)
        if !window.frame.contains(inner) {
            let origin = window.coordinate(withNormalizedOffset:.zero)
            guard let controls = windowControls(display,window:window) else {
                XCTFail("No collapsed iPadOS window controls")
                return display
            }
            print("DISPLAY_CONTROLS",controls.screenPoint)
            controls.tap()
            Thread.sleep(forTimeInterval:1)
            if let point = zoomControl(display,in:window.frame) {
                origin.withOffset(CGVector(dx:point.x,dy:point.y)).tap()
            } else {
                let titles = ["Zoom","Full Screen","Enter Full Screen","Maximize",
                              "缩放","放大","全屏","全屏幕","进入全屏幕","进入全屏","全屏显示"]
                let predicate = NSPredicate(format:"label IN %@",titles)
                let zoom = XCUIApplication(bundleIdentifier:"com.apple.springboard").buttons.matching(predicate).firstMatch
                let local = buttons.matching(predicate).firstMatch
                let action = local.exists ? local : zoom
                let area = CGRect(origin:window.frame.origin,size:CGSize(width:240,height:120))
                guard action.exists && action.isHittable && area.contains(action.frame) else {
                    XCTFail("Missing system Zoom button")
                    return display
                }
                action.tap()
            }
            Thread.sleep(forTimeInterval:2)
            print("DISPLAY_ZOOM",frame,window.frame)
        }
        XCTAssertTrue(window.frame.contains(inner))
        return display
    }
    // The AVKit overlay is positioned relative to the screen. Settings
    // can occupy either half, with a different size and origin.
    func pictureCentre(_ rect:CGRect) -> XCUICoordinate {
        let shell = XCUIApplication(bundleIdentifier:"com.apple.springboard")
        let centre = shell.coordinate(withNormalizedOffset:CGVector(dx:rect.midX,dy:rect.midY))
        print("PIP_CENTRE",frame,shell.frame,centre.screenPoint)
        return centre
    }

    func revealPictureControls() {
        do {
            let (rect,_) = try pictureRect()
            pictureCentre(rect).tap()
        } catch {
            XCTFail("Cannot locate the system picture on screen: \(error)")
        }
    }

    // Measure the visible AVKit surface, independently of the size requested by
    // its delegate. Avoid sending a gesture if Settings is no longer covered.
    func pictureRect(trailingOnly:Bool = false) throws -> (bounds:CGRect,secondRow:Bool) {
        XCTAssertEqual(state,.runningForeground)
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let w = 1200, h = w * image.height / image.width
        let context = try XCTUnwrap(CGContext(data:nil,width:w,height:h,bitsPerComponent:8,
            bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to:UInt8.self)
        // Settings and a light PiP window can share a white surface. Measure
        // the four slanted brand bars instead of assuming a dark background.
        func near(_ x:Int,_ y:Int,_ rgb:Int) -> Bool {
            let i = (y*w+x)*4
            return abs(Int(pixel[i])-(rgb >> 16)) < 32 &&
                abs(Int(pixel[i+1])-((rgb >> 8) & 255)) < 32 &&
                abs(Int(pixel[i+2])-(rgb & 255)) < 32
        }
        var bars = [CGPoint]()
        for y in 0..<(h/3) {
            var x = trailingOnly ? w/2 : 0
            while x < w {
                guard near(x,y,0xCD5849) else { x += 1; continue }
                let start = x
                while x < w && near(x,y,0xCD5849) { x += 1 }
                let red = (start+x)/2
                guard x-start >= 2 else { continue }
                for step in 4...22 where red-step >= 0 && red+2*step < w {
                    if near(red-step,y,0xF2A9BA) && near(red+step,y,0xF1D87D) && near(red+2*step,y,0x47669C) {
                        let blue = red+2*step
                        var lo = blue,hi = blue
                        while lo > 0 && near(lo-1,y,0x47669C) { lo -= 1 }
                        while hi < w-1 && near(hi+1,y,0x47669C) { hi += 1 }
                        bars.append(CGPoint(x:Double(red),y:Double(lo+hi)/2-Double(red)))
                        break
                    }
                }
            }
        }
        let offsets = bars.map(\.y).sorted()
        guard offsets.count >= 6 else { throw PictureMeasurementError.missingBrand }
        let scale = offsets[offsets.count/2]/34
        let red = bars.map(\.x).sorted()[bars.count/2]
        let start = max(0,Int(red-24*scale)), end = min(w,Int(red+24*scale))
        let stripe = (0..<(h/3)).filter { y in (start..<end).contains { near($0,y,0xCD5849) } }
        let center = CGFloat(try XCTUnwrap(stripe.first)) + 19*scale
        let x = red-56*scale,y = center-42*scale
        // Only the two-value layout has a stage pill halfway down each
        // side at y=275. Sample its fill away from the label and corners.
        var pill = 0
        for u in stride(from:55,through:337,by:3) {
            let px = Int(x+CGFloat(u)*scale),py = Int(y+275*scale)
            guard px >= 0,px < w,py >= 0,py < h else { throw PictureMeasurementError.invalidBounds }
            let green = Int(pixel[(py*w+px)*4+1])
            if (235...247).contains(green) || (46...58).contains(green) { pill += 1 }
        }
        let compact = pill > 45
        let bounds = CGRect(x:x,y:y,width:800*scale,height:(compact ? 400 : 600)*scale)
        print("PIP_BOUNDS",ProcessInfo.processInfo.systemUptime,bounds,w,h)
        XCTAssertGreaterThan(bounds.width,270)
        XCTAssertLessThan(bounds.maxY,CGFloat(h)/2)
        guard bounds.minX >= -20 && bounds.maxX <= CGFloat(w)+36 && bounds.minY >= -20 &&
                bounds.maxY < CGFloat(h) else { throw PictureMeasurementError.invalidBounds }
        // Check the digits in the second pair of the expanded layout.
        // Live uses this same area for the timestamp.
        let white = near(min(w-1,max(0,Int(bounds.midX))),max(0,Int(bounds.minY+12*scale)),0xFFFFFF)
        var bright = [0,0]
        for py in Int(bounds.minY+350*scale)..<Int(bounds.minY+370*scale) {
            for px in max(0,Int(bounds.minX+24*scale))..<min(w,Int(bounds.maxX-24*scale)) {
                let i = (py*w+px)*4
                if white ? pixel[i+1] < 120 : pixel[i+1] > 160 {
                    bright[CGFloat(px) < bounds.midX ? 0 : 1] += 1
                }
            }
        }
        print("PIP_SECOND_ROW",bright)
        let rect = CGRect(x:bounds.minX/CGFloat(w),y:bounds.minY/CGFloat(h),
                          width:bounds.width/CGFloat(w),height:bounds.height/CGFloat(h))
        return (rect,!compact && bright.allSatisfy { $0 >= 6 })
    }
}

/// Dedicated runs on a shared iPad in portrait. The UI captures the system
/// window independently from the application's frame and database timestamps.
final class PictureDurationUITests:XCTestCase {
    private let app = XCUIApplication()
    private let settings = XCUIApplication(bundleIdentifier:"com.apple.Preferences")
    private let shell = XCUIApplication(bundleIdentifier:"com.apple.springboard")
    private var button:XCUIElement { app.buttons["pipStart"].firstMatch }
    private var status:XCUIElement {
        app.buttons.matching(identifier:"pipToggle").matching(NSPredicate(format:"enabled == true")).firstMatch
    }
    private var uptime:Double { ProcessInfo.processInfo.systemUptime }

    private var prefix = ""
    private func snap(_ name:String) {
        let photo = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        photo.name = prefix + name
        photo.lifetime = .keepAlways
        add(photo)
    }
    private func roi(_ i:Int) {
        let screen = XCUIScreen.main.screenshot().image
        guard let whole = screen.cgImage else { XCTFail("No screenshot");return }
        let w = CGFloat(whole.width), h = CGFloat(whole.height)
        guard let crop = whole.cropping(to:CGRect(x:0.54*w,y:0,width:0.46*w,height:0.275*h)) else {
            XCTFail("No PiP region");return
        }
        let photo = XCTAttachment(image:UIImage(cgImage:crop))
        photo.name = prefix + String(format:"window-%04d",i)
        photo.lifetime = .keepAlways
        add(photo)
        print("PIP_CAPTURE",i,uptime)
    }
    private func show(_ element:XCUIElement) {
        if element.exists && element.identifier.hasPrefix("pip") {
            for _ in 0..<5 where !element.isHittable {
                let panel = app.scrollViews.containing(.button,identifier:"pipStart").firstMatch
                if panel.exists {
                    if element.identifier == "pipStart" { panel.swipeUp() } else { panel.swipeDown() }
                } else { Thread.sleep(forTimeInterval:0.25) }
            }
            XCTAssertTrue(element.isHittable,element.identifier)
            return
        }
        if !element.waitForExistence(timeout:3) { app.swipeUp() }
        XCTAssertTrue(element.waitForExistence(timeout:8))
        for _ in 0..<6 where !element.isHittable {
            if !element.frame.isEmpty && element.frame.midY < app.frame.midY { app.swipeDown() }
            else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable)
    }
    private func showDisplayAction(_ element:XCUIElement) {
        show(element)
        XCTAssertTrue(element.isHittable)
    }
    private func press(_ name:String) {
        let element = app.buttons[name].firstMatch
        show(element)
        element.tap()
    }
    private func field(_ key:String) -> String? {
        let control = button.exists ? button : status
        return (control.value as? String)?.split(separator:" ").first { $0.hasPrefix(key+"=") }.map { String($0.dropFirst(key.count+1)) }
    }
    private func launch(_ mode:String,additional:[String] = [],language:String = "en") {
        continueAfterFailure = false
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture","-exportTest","-pipTrace","-pipMeasure","-AppleLanguages","(\"\(language)\")"] + additional
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        _ = app.fullScreenForMeasurement()
        if mode.hasPrefix("plan-") {
            // A second scene leaves the system's window shelf over the first
            // card at AX5. It can intercept a tap even when isHittable is true.
            let card = app.buttons[mode].firstMatch
            show(card)
            let screen = app.frame
            for _ in 0..<4 where card.frame.midY >= screen.maxY - 185 {
                // At AX5 the search field takes the full row immediately
                // above the filters. Start on the title, clear of both it
                // and the system's bottom-centre window switcher.
                let from = card.coordinate(withNormalizedOffset:CGVector(dx:0.16,dy:0.18))
                from.press(forDuration:0.1,thenDragTo:from.withOffset(CGVector(dx:0,dy:-230)),
                           withVelocity:.slow,thenHoldForDuration:0.25)
            }
            XCTAssertLessThan(card.frame.midY,screen.maxY - 185)
            XCTAssertTrue(card.isHittable)
            snap("plan-visible")
            card.tap()
        } else {
            press(mode)
        }
    }
    private func preview() {
        press("pipToggle")
        show(button)
        for _ in 0..<15 where !button.isEnabled { Thread.sleep(forTimeInterval:0.5) }
        snap("inline-readings")
        print("PIP_INLINE",uptime,button.value as Any)
        XCTAssertTrue(button.isEnabled)
    }
    private func startDisplay() -> String {
        if !button.exists { preview() }
        showDisplayAction(button)
        let id = field("id") ?? ""
        XCTAssertFalse(id.isEmpty)
        print("PIP_START_FRAME",button.frame)
        button.tap()
        for _ in 0..<15 where !(status.value as? String ?? "").hasPrefix("active") { Thread.sleep(forTimeInterval:0.65) }
        print("PIP_ACTIVE",uptime,status.value as Any)
        XCTAssertTrue((status.value as? String ?? "").hasPrefix("active"))
        XCTAssertFalse(button.exists)
        return id
    }
    private func leaveApp() {
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval:2)
        snap("system-home")
        settings.activate()
        XCTAssertTrue(settings.wait(for:.runningForeground,timeout:12))
        Thread.sleep(forTimeInterval:2)
        snap("system-settings")
    }
    private func activate(beforeLeaving:() -> Void = {}) -> String {
        let id = startDisplay()
        beforeLeaving()
        leaveApp()
        return id
    }
    private func restore(_ id:String,writes:String = "0",count:String = "1",stops:String? = nil,afterReturning:() -> Void = {}) {
        let restore = shell.buttons.matching(NSPredicate(format:"label IN %@",
            ["恢复全屏幕","Restore Full Screen","Restore Fullscreen","Restore Full Screen Video"])).firstMatch
        if !restore.exists || !restore.isHittable {
            settings.revealPictureControls()
        }
        XCTAssertTrue(restore.waitForExistence(timeout:5),shell.buttons.debugDescription)
        snap("system-restore")
        let requested = uptime
        restore.tap()
        XCTAssertTrue(app.wait(for:.runningForeground,timeout:12))
        print("PIP_FOREGROUND_SECONDS",uptime-requested)
        let foreground = uptime
        snap("first-foreground")
        if prefix == "return-" {
            for frame in 1...4 {
                waitUntil(foreground+Double(frame)*0.25)
                snap("foreground-\(frame)")
                print("PIP_FOREGROUND_FRAME",frame,uptime-foreground)
            }
        }
        waitUntil(foreground+2)
        afterReturning()
        print("PIP_BACK",uptime,status.value as Any)
        snap("restored")
        XCTAssertEqual(field("id"),id)
        XCTAssertEqual(field("writes"),writes)
        XCTAssertEqual(field("stops"),stops ?? count)
        XCTAssertEqual(field("restores"),count)
    }
    private func waitUntil(_ time:Double) {
        while time > uptime { Thread.sleep(forTimeInterval:min(1,max(0,time-uptime))) }
    }

    func testLiveReadingsReturnToDashboard() throws {
        prefix = "return-"
        launch("plan-warmup_elliptical",language:"zh-Hans")
        press("start-plan")
        let timer = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout:8))
        let automatic = app.switches["automatic"].firstMatch
        show(automatic)
        automatic.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()
        XCTAssertEqual(automatic.value as? String,"0")
        let before = timer.frame
        preview()
        XCTAssertTrue(button.isHittable)
        let expanded = app.buttons["pip-page-pipLiveMore"].firstMatch
        showDisplayAction(expanded)
        expanded.tap()
        XCTAssertTrue(expanded.isSelected)
        let point = try XCTUnwrap(Int(field("point") ?? ""))
        let id = activate()
        waitUntil(uptime+2)
        for i in 0...3 {
            roi(i)
            waitUntil(uptime+0.68)
        }
        restore(id)
        XCTAssertEqual(field("id"),id)
        XCTAssertTrue(timer.isHittable)
        XCTAssertTrue(app.buttons["pause"].firstMatch.isHittable)
        XCTAssertTrue(app.descendants(matching:.any)["metric-distance"].firstMatch.isHittable)
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),point)
        XCTAssertEqual(timer.frame.minY,before.minY,accuracy:1)
        XCTAssertFalse(button.exists)
        XCTAssertEqual(automatic.value as? String,"0")
        snap("dashboard")
        press("pipToggle")
        XCTAssertTrue(button.isHittable)
        XCTAssertTrue(expanded.isSelected)
        snap("reopened-preview")
        press("pip-dismiss")
        XCTAssertFalse(button.exists)
        XCTAssertTrue(timer.isHittable)
        press("finish")
        press("save")
        press("close-report")
    }

    private func captureWindow(_ rect:CGRect,name:String) throws {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let bounds = rect.applying(.init(scaleX:CGFloat(image.width),y:CGFloat(image.height)))
        let crop = try XCTUnwrap(image.cropping(to:bounds.integral))
        let photo = XCTAttachment(image:UIImage(cgImage:crop))
        photo.name = name
        photo.lifetime = .keepAlways
        add(photo)
    }

    func testAutomaticPictureOnAppSwitch() throws {
        prefix = "auto-"
        launch("start",language:"zh-Hans")
        let timer = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(timer.waitForExistence(timeout:8))
        let id = try XCTUnwrap(field("id"))
        for index in 0...1 {
            if index == 1 {
                preview()
                press("pip-page-pipLiveMore")
                XCTAssertTrue(app.buttons["pip-page-pipLiveMore"].firstMatch.isSelected)
                waitUntil(uptime+1)
                snap("expanded-bubble")
                press("pip-dismiss")
            }
            let start = timer.frame
            waitUntil(uptime+3)
            let point = try XCTUnwrap(Int(field("point") ?? ""))
            print("AUTO_BEFORE",index,status.value as Any)
            XCTAssertEqual(field("automatic"),"true")
            XCTAssertEqual(field("preview"),"false")
            XCTAssertFalse(button.exists)
            snap("dashboard-\(index)")
            leaveApp()
            waitUntil(uptime+3)
            let (rect,secondRow) = try settings.pictureRect()
            try captureWindow(rect,name:"auto-\(index)-window")
            XCTAssertEqual(secondRow,index == 1)
            restore(id,count:String(index+1))
            XCTAssertFalse(button.exists)
            XCTAssertEqual(timer.frame.minY,start.minY,accuracy:1)
            XCTAssertTrue(timer.isHittable)
            XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),point)
        }
        // Returning via the app icon must not leave an overlay on top of
        // resistance controls or disable the next automatic presentation.
        prefix = "icon-"
        let before = try XCTUnwrap(Int(field("point") ?? ""))
        leaveApp()
        let (external,expanded) = try settings.pictureRect()
        XCTAssertTrue(expanded)
        try captureWindow(external,name:"icon-external")
        app.activate()
        XCTAssertTrue(app.wait(for:.runningForeground,timeout:12))
        for _ in 0..<20 where field("stops") != "3" { Thread.sleep(forTimeInterval:0.2) }
        print("AUTO_ICON_RETURN",uptime,status.value as Any)
        XCTAssertEqual(field("id"),id)
        XCTAssertEqual(field("stops"),"3")
        XCTAssertEqual(field("restores"),"2")
        XCTAssertEqual(field("automatic"),"true")
        XCTAssertEqual(field("writes"),"0")
        XCTAssertEqual(field("running"),"true")
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),before)
        XCTAssertFalse(button.exists)
        snap("foreground")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitUntil(uptime+2)
        XCTAssertTrue(app.buttons["more"].firstMatch.isHittable)
        snap("landscape")
        XCUIDevice.shared.orientation = .portrait
        waitUntil(uptime+2)
        leaveApp()
        let (next,stillExpanded) = try settings.pictureRect()
        XCTAssertTrue(stillExpanded)
        try captureWindow(next,name:"icon-next")
        restore(id,count:"3",stops:"4")
        prefix = "auto-"
        press("finish")
        press("save")
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:8))
        let table = app.descendants(matching:.any)["report-table"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout:8))
        let mean = app.descendants(matching:.any)["report-mean-HEART"].firstMatch
        XCTAssertTrue(mean.waitForExistence(timeout:8))
        XCTAssertTrue((mean.value as? String ?? "").contains("bpm"))
        snap("saved-report")
        press("close-report")
    }

    func testSystemResize() throws {
        // Select the app's theme in the isolated profile. Never change the
        // shared simulator's system appearance or the user's preferences.
        launch("Settings")
        let theme = app.descendants(matching:.any)["setting-theme"].firstMatch
        show(theme)
        theme.tap()
        let dark = app.descendants(matching:.any).matching(NSPredicate(format:"label == 'Dark'")).firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout:6))
        let ready = XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in dark.isHittable },object:dark)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:5),.completed)
        dark.tap()
        XCTAssertTrue((theme.label+" "+(theme.value as? String ?? "")).contains("Dark"))
        press("Train")
        press("start")
        preview()
        let point = try XCTUnwrap(Int(field("point") ?? ""))
        let id = activate()
        Thread.sleep(forTimeInterval:3)
        var (rect,secondRow) = try settings.pictureRect()
        let original = rect
        let originalRow = secondRow
        XCTAssertFalse(originalRow)
        try captureWindow(rect,name:"resize-initial-window")
        for pass in 1...2 {
            settings.pictureCentre(rect).doubleTap()
            snap("resize-\(pass)-transition")
            Thread.sleep(forTimeInterval:5)
            snap("resize-\(pass)-stable")
            let (resized,expanded) = try settings.pictureRect()
            try captureWindow(resized,name:"resize-\(pass)-window")
            XCTAssertGreaterThan(abs(resized.width-rect.width),0.08)
            XCTAssertFalse(expanded)
            XCTAssertEqual(expanded,secondRow)
            secondRow = expanded
            rect = resized
        }
        XCTAssertEqual(original.width,rect.width,accuracy:0.03)
        XCTAssertEqual(originalRow,secondRow)
        restore(id)
        XCTAssertEqual(field("running"),"true")
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),point+12000)
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:8))
    }

    // The host independently verifies a real simctl screen power change.
    // This asserts workout continuity only, never passcode lock or battery life.
    func testDisplayPowerTransition() throws {
        prefix = "power-"
        launch("start")
        preview()
        let point = try XCTUnwrap(Int(field("point") ?? ""))
        let id = activate()
        Thread.sleep(forTimeInterval:2)
        _ = try settings.pictureRect()
        snap("before")
        print("DISPLAY_POWER_READY",Int(Date().timeIntervalSince1970))
        Thread.sleep(forTimeInterval:22)
        snap("after")
        // Powering the framebuffer up does not itself wake SpringBoard.
        // Use the simulated device's Home button just as on normal return.
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval:3)
        snap("wake")
        app.activate()
        XCTAssertTrue(app.wait(for:.runningForeground,timeout:12))
        snap("active")
        // The simulator may keep the pre-sleep surface even after processes
        // have resumed. Exercise a new layout in both orientations and check
        // that the foreground app is actually drawn before sending a tap.
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval:3)
        snap("landscape")
        XCUIDevice.shared.orientation = .portrait
        Thread.sleep(forTimeInterval:3)
        show(status)
        print("DISPLAY_POWER_BACK",uptime,status.value as Any)
        XCTAssertEqual(field("id"),id)
        XCTAssertEqual(field("running"),"true")
        XCTAssertEqual(field("writes"),"0")
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),point)
        snap("foreground")
        let frame = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let luminance = try XCTUnwrap(CGContext(data:nil,width:64,height:64,bitsPerComponent:8,bytesPerRow:64,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue))
        luminance.draw(frame,in:CGRect(x:0,y:0,width:64,height:64))
        let pixels = try XCTUnwrap(luminance.data).assumingMemoryBound(to:UInt8.self)
        let bright = (0..<4096).filter { pixels[$0] > 40 }.count
        XCTAssertGreaterThan(bright,100,"No visible app after the display returned")
        if (status.value as? String ?? "").hasPrefix("active") {
            press("pipToggle")
            press("pipStart")
            Thread.sleep(forTimeInterval:2)
            XCTAssertFalse((status.value as? String ?? "").hasPrefix("active"))
        }
        snap("stopped")
        press("finish")
        snap("confirmed")
        press("save")
        press("close-report")
        app.terminate()
        app.launch()
        press("History")
        let rows = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'record-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout:10))
        XCTAssertEqual(rows.count,1)
        snap("history")
    }

    // The host records the interrupted simulator store, session and latest
    // committed sample before rebooting. Do not synthesize another workout.
    func testColdRecoveryAfterDisplayInterruption() throws {
        continueAfterFailure = false
        let values = ProcessInfo.processInfo.environment
        let store = try XCTUnwrap(UUID(uuidString:values["OPENMOBI_RECOVER_STORE"] ?? "")).uuidString
        let session = try XCTUnwrap(UUID(uuidString:values["OPENMOBI_RECOVER_SESSION"] ?? "")).uuidString
        let point = try XCTUnwrap(Int(values["OPENMOBI_RECOVER_POINT"] ?? ""))
        XCTAssertGreaterThan(point,0)
        prefix = "reboot-"
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-exportTest","-pipTrace","-AppleLanguages","(en)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        let clock = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:15))
        let held = clock.label
        snap("cold")
        Thread.sleep(forTimeInterval:2)
        XCTAssertEqual(clock.label,held)
        preview()
        print("DISPLAY_REOPENED",status.value as Any)
        XCTAssertEqual(field("id"),session)
        XCTAssertEqual(field("running"),"false")
        XCTAssertEqual(field("point"),String(point))
        XCTAssertEqual(field("writes"),"0")
        press("pause")
        Thread.sleep(forTimeInterval:3)
        XCTAssertEqual(field("running"),"true")
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),point)
        let id = activate()
        XCTAssertEqual(id,session)
        _ = try settings.pictureRect()
        for index in 0...4 {
            autoreleasepool { roi(index) }
            Thread.sleep(forTimeInterval:1)
        }
        restore(session)
        XCTAssertEqual(field("running"),"true")
        XCTAssertGreaterThan(try XCTUnwrap(Int(field("point") ?? "")),point+5000)
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:8))
        app.terminate()
        app.launch()
        press("History")
        let row = app.buttons["record-"+session].firstMatch
        if !row.waitForExistence(timeout:4) { app.swipeUp() }
        show(row)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'record-'")).count,1)
        snap("history")
    }

    func testSecondLivePage() throws {
        prefix = "more-"
        launch("Settings")
        press("setting-display")
        let expanded = app.buttons["settings-metrics-expanded"].firstMatch
        for _ in 0..<4 {
            if expanded.exists && expanded.isHittable { break }
            app.swipeUp()
        }
        press("settings-metrics-expanded")
        press("remove-metric-distance")
        press("remove-metric-speed")
        press("add-metric-speed")
        press("add-metric-duration")
        snap("fields")
        press("save-metrics")
        app.terminate()
        app.launch()
        press("start")
        preview()
        let selected = app.buttons["pip-page-pipLiveMore"].firstMatch
        show(selected)
        selected.tap()
        let display = app.descendants(matching:.any).matching(identifier:"pipPreview").firstMatch
        let change = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS 'Expanded'"),object:display)
        XCTAssertEqual(XCTWaiter.wait(for:[change],timeout:8),.completed)
        XCTAssertTrue(selected.isSelected)
        let point = try XCTUnwrap(Int(field("point") ?? ""))
        print("PIP_MORE",display.label)
        snap("selected")
        let id = activate()
        let start = uptime
        for i in 0...10 {
            waitUntil(start+Double(i))
            autoreleasepool { roi(i) }
        }
        restore(id)
        preview()
        XCTAssertTrue(selected.isSelected)
        XCTAssertTrue(display.label.contains("Expanded"))
        press("pip-dismiss")
        XCTAssertGreaterThan(Int(field("point") ?? "") ?? 0,point+9000)
        XCTAssertEqual(field("running"),"true")
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].waitForExistence(timeout:8))
    }

    func testFixedViews() {
        for (code,index) in [("en",0),("zh-Hans",1),("zh-Hant",0),("de",0),("ja",1),("ko",0)] {
            fixedViews(language:code,pages:code == "en" ? [0,1] : [index])
        }
    }

    func testLargeFixedViews() {
        for code in ["de","zh-Hans"] { fixedViews(language:code,pages:[0,1]) }
    }

    private func fixedViews(language:String,pages:[Int]) {
        prefix = language+"-"
        launch("plan-warmup_elliptical",language:language)
        defer { app.terminate() }
        press("start-plan")
        let automatic = app.switches["automatic"].firstMatch
        show(automatic)
        XCTAssertEqual(automatic.value as? String,"1")
        automatic.coordinate(withNormalizedOffset:CGVector(dx:0.94,dy:0.5)).tap()
        XCTAssertEqual(automatic.value as? String,"0")
        let dock = app.buttons["pipToggle"].firstMatch.frame
        preview()
        XCTAssertFalse(app.switches["pipRotate"].exists)
        let choices = ["pipLive","pipLiveMore"]
        let display = app.descendants(matching:.any).matching(identifier:"pipPreview").firstMatch
        let original = field("id")
        let writes = field("writes") ?? ""
        XCTAssertNotNil(original)
        XCTAssertFalse(writes.isEmpty)
        for (round,index) in pages.enumerated() {
            prefix = "\(language)-\(index+1)-"
            let selected = app.buttons["pip-page-"+choices[index]].firstMatch
            showDisplayAction(selected)
            XCTAssertEqual(app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'pip-page-'")).count,choices.count)
            print("PIP_CHOICE",selected.label,selected.frame)
            selected.tap()
            let page = selected.label
            let change = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@",page),object:display)
            XCTAssertEqual(XCTWaiter.wait(for:[change],timeout:8),.completed)
            XCTAssertTrue(selected.isSelected)
            print("PIP_SELECTED",language,page,display.label)
            snap("selected")
            // XCTest may report a clipped sliver of the start button as
            // hittable. On the full-height iPad the whole action must fit.
            let action = button.frame
            print("PIP_PANEL",language,index,action,dock)
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(action.height,44)
            XCTAssertTrue(app.frame.contains(action))
            XCTAssertLessThanOrEqual(action.maxY,dock.minY)
            let point = Int(field("point") ?? "") ?? -1
            let id = activate()
            XCTAssertEqual(id,original)
            let start = uptime
            for i in 0...10 {
                waitUntil(start+Double(i))
                autoreleasepool { roi(i) }
            }
            restore(id,writes:writes,count:String(round+1))
            preview()
            XCTAssertTrue(selected.isSelected)
            XCTAssertTrue(display.label.contains(page))
            XCTAssertFalse(app.switches["pipRotate"].exists)
            XCTAssertGreaterThan(Int(field("point") ?? "") ?? 0,point+9000)
            XCTAssertEqual(field("running"),"true")
        }
    }

    func testWindowRestoration() { windowScenario(destroy:false) }
    func testDestroyPictureWindow() { windowScenario(destroy:true) }

    private func windowScenario(destroy:Bool) {
        prefix = destroy ? "destroy-" : "claim-"
        continueAfterFailure = false
        let store = UUID().uuidString
        print("SOAK_STORE",store)
        app.launchEnvironment["OPENMOBI_TEST_STORE"] = store
        app.launchArguments = ["-demoFixture","-twoWindows","-exportTest","-pipTrace","-pipMeasure","-AppleLanguages","(en)"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        Thread.sleep(forTimeInterval:5)
        func action(_ identifier:String) -> XCUIElement {
            app.buttons.matching(identifier:identifier).matching(NSPredicate(format:"enabled == true")).firstMatch
        }
        func tap(_ identifier:String) {
            let target = action(identifier)
            XCTAssertTrue(target.waitForExistence(timeout:12),identifier)
            XCTAssertTrue(target.isHittable,identifier)
            target.tap()
        }
        snap("window-before")
        if action("takeover").isHittable { tap("takeover") }
        tap("start")
        let elapsed = app.staticTexts.matching(identifier:"elapsed").matching(NSPredicate(format:"enabled == true")).firstMatch
        XCTAssertTrue(elapsed.waitForExistence(timeout:10))
        let trace = elapsed.value as? String ?? ""
        print("PIP_ORIGINAL",trace)
        func claimWindow() {
            tap("new-window")
            Thread.sleep(forTimeInterval:5)
            snap("window-new")
            tap("takeover")
            XCTAssertTrue(action("close-test-window").waitForExistence(timeout:8))
            snap("window-claimed")
        }
        if destroy { claimWindow() }
        XCTAssertTrue(status.waitForExistence(timeout:8))
        let point = Int(field("point") ?? "") ?? -1
        XCTAssertGreaterThanOrEqual(point,0)
        let id:String
        // Opening the second scene can background the first and trigger
        // automatic PiP. In that case the panel action would stop playback.
        if destroy, (status.value as? String ?? "").hasPrefix("active") {
            id = field("id") ?? ""
            XCTAssertFalse(id.isEmpty)
            let frames = Int(field("frames") ?? "") ?? 0
            XCTAssertGreaterThan(frames,0)
            snap("window-automatic")
            for _ in 0..<15 where (Int(field("frames") ?? "") ?? 0) <= frames {
                Thread.sleep(forTimeInterval:0.25)
            }
            XCTAssertGreaterThan(Int(field("frames") ?? "") ?? 0,frames)
        } else {
            tap("pipToggle")
            show(button)
            for _ in 0..<15 where !button.isEnabled { Thread.sleep(forTimeInterval:0.5) }
            snap("window-preview")
            XCTAssertTrue(button.isEnabled)
            id = startDisplay()
        }
        print("PIP_OWNER",status.value as Any)
        XCTAssertTrue((status.value as? String ?? "").hasPrefix("active"))
        XCTAssertEqual(field("id"),id)
        XCTAssertTrue(trace.contains(id))
        XCTAssertEqual(field("stops"),"0")
        XCTAssertEqual(field("restores"),"0")
        XCTAssertEqual(field("writes"),"0")
        var stops = 1
        if destroy {
            // The top-right system overlay can cover the centre of this
            // simulator-only button. Tap its visible leading word.
            let close = action("close-test-window")
            XCTAssertTrue(close.waitForExistence(timeout:8))
            XCTAssertTrue(close.isHittable)
            let target = close.coordinate(withNormalizedOffset:CGVector(dx:0.10,dy:0.5))
            XCTAssertTrue(close.frame.contains(target.screenPoint))
            print("PIP_WINDOW_CLOSE",close.frame,target.screenPoint)
            target.tap()
            Thread.sleep(forTimeInterval:5)
            snap("after-destruction")
            // Closing the foreground scene on iPadOS can send the app to
            // SpringBoard and stop system playback. Never restart silently.
            if app.state != .runningForeground { app.activate() }
            XCTAssertTrue(app.wait(for:.runningForeground,timeout:10))
            XCTAssertTrue(action("close-test-window").waitForNonExistence(timeout:5))
            XCTAssertTrue(action("finish").waitForExistence(timeout:10))
            XCTAssertTrue(status.waitForExistence(timeout:8))
            snap("window-remaining")
            print("PIP_AFTER_CLOSE",status.value as Any)
            XCTAssertEqual(field("id"),id)
            XCTAssertEqual(field("writes"),"0")
            XCTAssertEqual(field("restores"),"0")
            XCTAssertEqual(field("running"),"true")
            if field("stops") == "1" {
                tap("pipToggle")
                let message = app.staticTexts["pip-closed"].firstMatch
                show(message)
                snap("closed-by-system")
                XCTAssertTrue((button.value as? String ?? "").hasPrefix("ready"))
                XCTAssertEqual(startDisplay(),id)
                stops = 2
            }
        } else {
            claimWindow()
        }
        XCTAssertTrue(status.waitForExistence(timeout:8))
        XCTAssertTrue((status.value as? String ?? "").hasPrefix("active"))
        XCTAssertTrue(trace.contains(id))
        leaveApp()
        for i in 0..<8 {
            Thread.sleep(forTimeInterval:1)
            snap("remaining-\(i)")
        }
        restore(id,stops:String(stops))
        XCTAssertEqual(action("close-test-window").exists,!destroy)
        XCTAssertEqual(field("running"),"true")
        XCTAssertGreaterThan(Int(field("point") ?? "") ?? 0,point+10000)
        XCTAssertEqual(app.buttons.matching(identifier:"pause").matching(NSPredicate(format:"enabled == true")).count,1)
        tap("finish")
        XCTAssertTrue(action("save").waitForExistence(timeout:5),"First tap on the restored window must open confirmation")
        snap("window-confirm")
        tap("save")
        XCTAssertTrue(action("close-report").waitForExistence(timeout:15))
        snap("window-saved")
    }

    func testControlOnly() {
        launch("control-only")
        preview()
        XCTAssertTrue(app.buttons["pip-page-pipLiveMore"].firstMatch.exists)
        XCTAssertFalse(app.buttons["pip-page-pipSession"].firstMatch.exists)
        XCTAssertFalse(app.buttons["pip-page-pipStage"].firstMatch.exists)
        let id = activate()
        let start = uptime
        for i in 0...12 {
            waitUntil(start+Double(i))
            autoreleasepool { roi(i) }
        }
        restore(id)
        XCTAssertEqual(field("running"),"false")
        XCTAssertEqual(field("point"),"0")
        XCTAssertFalse(app.staticTexts["elapsed"].firstMatch.exists)
        press("exit-control")
        XCTAssertTrue(app.buttons["control-only"].firstMatch.waitForExistence(timeout:10))
        snap("control-ended")
    }

    func testCustomControlOnly() {
        prefix = "six-"
        launch("control-only",additional:["-overlayReference"],language:"zh-Hans")
        preview()
        let expanded = app.buttons["pip-page-pipLiveMore"].firstMatch
        showDisplayAction(expanded)
        expanded.tap()
        let display = app.descendants(matching:.any).matching(identifier:"pipPreview").firstMatch
        let change = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS '展开'"),object:display)
        XCTAssertEqual(XCTWaiter.wait(for:[change],timeout:8),.completed)
        XCTAssertTrue(expanded.isSelected)
        XCTAssertTrue(display.label.contains("距离 —"))
        XCTAssertTrue(display.label.contains("热量 —"))
        XCTAssertFalse(display.label.contains("林 Overlay"))
        snap("selected")
        let id = activate()
        let start = uptime
        for i in 0...5 {
            waitUntil(start+Double(i))
            autoreleasepool { roi(i) }
        }
        restore(id)
        preview()
        XCTAssertTrue(expanded.isSelected)
        press("pip-dismiss")
        XCTAssertEqual(field("running"),"false")
        XCTAssertEqual(field("point"),"0")
        XCTAssertFalse(app.staticTexts["elapsed"].firstMatch.exists)
        press("exit-control")
        XCTAssertTrue(app.buttons["control-only"].firstMatch.waitForExistence(timeout:10))
        snap("control-ended")
    }

    func testRestoreWhileEditing() throws {
        prefix = "metrics-"
        launch("control-only")
        preview()
        let removed = app.buttons["remove-metric-duration"].firstMatch
        let dismiss = app.buttons["cancel-metrics"].firstMatch
        let id = startDisplay()
        // The system can put PiP over the top-right Display button. Drag
        // the measured window clear and return it to the same corner on
        // Settings. Exclude the app's own top-left logo from the search.
        Thread.sleep(forTimeInterval:2)
        let picture = try? app.pictureRect(trailingOnly:true).bounds
        let display = app.buttons["edit-metrics"].firstMatch
        var moved = false
        if let picture, app.pictureCentre(picture).screenPoint.x > app.frame.midX {
            let overlay = picture.applying(CGAffineTransform(scaleX:app.frame.width,y:app.frame.height))
            if overlay.intersects(display.frame) {
                let left = shell.coordinate(withNormalizedOffset:CGVector(dx:1-picture.midX,dy:picture.midY))
                app.pictureCentre(picture).press(forDuration:0.15,thenDragTo:left)
                moved = true
                Thread.sleep(forTimeInterval:1)
                snap("moved")
            }
        }
        press("edit-metrics")
        press("add-metric-duration")
        XCTAssertTrue(removed.waitForExistence(timeout:5))
        snap("unsaved")
        leaveApp()
        if moved,let picture {
            let left = try settings.pictureRect().bounds
            XCTAssertLessThan(left.midX,0.5)
            settings.pictureCentre(left).press(forDuration:0.15,thenDragTo:settings.pictureCentre(picture))
            Thread.sleep(forTimeInterval:1)
            XCTAssertGreaterThan(try settings.pictureRect().bounds.midX,0.5)
        }
        restore(id)
        XCTAssertFalse(dismiss.exists)
        XCTAssertEqual(field("point"),"0")
        XCTAssertFalse(app.descendants(matching:.any)["metric-duration"].firstMatch.exists)
        press("edit-metrics")
        XCTAssertTrue(removed.waitForExistence(timeout:6))
        snap("draft")
        press("cancel-metrics")
        press("edit-metrics")
        XCTAssertTrue(app.buttons["add-metric-duration"].firstMatch.waitForExistence(timeout:6))
        XCTAssertFalse(removed.exists)
        press("cancel-metrics")

        prefix = "presets-"
        let input = app.textFields["preset-input"].firstMatch
        let four = app.buttons["preset-4"].firstMatch
        let original = activate {
            press("edit-presets")
            XCTAssertTrue(input.waitForExistence(timeout:6))
            input.tap()
            input.typeText("4, 8")
            input.assertTypedValue("4, 8")
            snap("unsaved")
        }
        XCTAssertEqual(original,id)
        restore(id,count:"2")
        XCTAssertFalse(input.exists)
        XCTAssertFalse(four.exists)
        press("edit-presets")
        XCTAssertTrue(input.waitForExistence(timeout:6))
        input.assertTypedValue("4, 8")
        snap("draft")
        press("save-presets")
        XCTAssertTrue(four.waitForExistence(timeout:6))
        XCTAssertFalse(four.isSelected)
        XCTAssertTrue(app.buttons["preset-8"].firstMatch.exists)
        XCTAssertEqual(field("id"),id)
        XCTAssertEqual(field("writes"),"0")
        XCTAssertEqual(field("point"),"0")
        XCTAssertEqual(field("running"),"false")
        snap("saved")
        press("exit-control")
        XCTAssertTrue(app.buttons["control-only"].firstMatch.waitForExistence(timeout:10))
    }

    func testLostLinkAndPendingConfirmation() {
        launch("start",additional:["-faultFixture"])
        press("more")
        let feedback = app.staticTexts["feedback"].firstMatch
        let failed = XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS 'Failed'"),object:feedback)
        XCTAssertEqual(XCTWaiter.wait(for:[failed],timeout:9),.completed)
        press("more")
        XCTAssertTrue(feedback.label.contains("write only"))
        snap("target-only")
        preview()
        let first = activate {
            press("less")
            XCTAssertTrue(self.app.buttons["reconnect"].firstMatch.waitForExistence(timeout:8))
            snap("link-lost")
        }
        for i in 0..<7 {
            Thread.sleep(forTimeInterval:1)
            snap("lost-\(i)")
        }
        restore(first,writes:"3")
        let paused = field("point")
        XCTAssertEqual(field("running"),"false")
        let pause = app.buttons["pause"].firstMatch
        XCTAssertFalse(pause.isEnabled)
        press("reconnect")
        Thread.sleep(forTimeInterval:2)
        XCTAssertEqual(field("point"),paused)
        XCTAssertEqual(field("running"),"false")
        snap("link-recovered")
        press("pause")
        Thread.sleep(forTimeInterval:3)
        XCTAssertEqual(field("running"),"true")
        XCTAssertNotEqual(field("point"),paused)
        let again = activate {
            self.press("finish")
            XCTAssertTrue(self.app.buttons["save"].firstMatch.waitForExistence(timeout:6))
            self.snap("pending-before")
        }
        XCTAssertEqual(again,first)
        snap("pending-away")
        restore(again,writes:"3",count:"2") {
            XCTAssertTrue(self.app.buttons["save"].firstMatch.waitForExistence(timeout:6))
            self.snap("pending-after")
            let cancel = self.app.buttons["Cancel"].firstMatch
            if cancel.isHittable { cancel.tap() }
            else { self.app.coordinate(withNormalizedOffset:CGVector(dx:0.1,dy:0.18)).tap() }
        }
        XCTAssertEqual(field("running"),"true")
        press("finish")
        press("save")
        press("close-report")
        XCTAssertTrue(app.buttons["start"].firstMatch.waitForExistence(timeout:12))
        XCTAssertFalse(button.exists)
        snap("recovery-saved")
    }

    func testComparison() {
        launch("start")
        let clock = app.staticTexts["elapsed"].firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout:10))
        let baseline = uptime
        for i in 0...10 {
            waitUntil(baseline+Double(i*60))
            XCTAssertEqual(app.state,.runningForeground)
            print("PIP_BASELINE",i,uptime,clock.label)
            snap("no-preview-\(i)")
        }
        preview()
        press("pip-page-pipLiveMore")
        XCTAssertTrue(app.buttons["pip-page-pipLiveMore"].firstMatch.isSelected)
        let inline = uptime
        for i in 0...3 {
            waitUntil(inline+Double(i*10))
            snap("preview-\(i)")
            print("PIP_PREVIEW",i,uptime,button.value as Any)
        }
        let point = Int(field("point") ?? "") ?? -1
        let id = activate()
        let start = uptime
        for i in 0...606 {
            waitUntil(start+Double(i))
            autoreleasepool { roi(i) }
            if i%60 == 0 {
                XCTAssertEqual(settings.state,.runningForeground)
                snap("full-screen-\(i)")
            }
        }
        restore(id)
        XCTAssertEqual(field("running"),"true")
        XCTAssertGreaterThan(Int(field("point") ?? "") ?? 0,point+599000)
        XCTAssertGreaterThan(Int(field("frames") ?? "") ?? 0,590)
        XCTAssertFalse(button.exists)
        let post = uptime
        for i in 0...3 {
            waitUntil(post+Double(i*10))
            print("PIP_POST",i,uptime,clock.label)
            snap("after-\(i)")
        }
        press("finish")
        press("save")
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:15))
        snap("comparison-report")
    }
}

extension PictureDurationUITests {
    // A separate, locally provisioned simulator player supplies audible music
    // and a real AVPlayer video. Never put either in the training process.
    func testOtherMedia() {
        launch("start")
        let id = field("id")
        XCTAssertNotNil(id)
        // Set up the other app without requesting an automatic PiP first.
        press("pause")
        let player = XCUIApplication(bundleIdentifier:"org.openmobifitness.testing.mediav037")
        defer { player.terminate() }
        let playerStatus = player.staticTexts["progress"].firstMatch
        func play(_ name:String) {
            let key = player.buttons[name].firstMatch
            XCTAssertTrue(key.waitForExistence(timeout:10))
            key.tap()
            Thread.sleep(forTimeInterval:3)
        }
        func inspect(_ stage:String) {
            Thread.sleep(forTimeInterval:2)
            print("MEDIA_STATE",stage,uptime,status.value as Any)
            snap("back-"+stage)
            XCTAssertEqual(field("running"),"true")
            XCTAssertEqual(field("writes"),"0")
            XCTAssertEqual(field("id"),id)
            if (status.value as? String ?? "").hasPrefix("active") ||
                (status.value as? String ?? "").hasPrefix("suspended") {
                press("pipToggle")
                press("pipStart")
                Thread.sleep(forTimeInterval:3)
            }
        }
        player.launch()
        play("Music")
        print("MUSIC_BEFORE",playerStatus.label)
        XCTAssertTrue(playerStatus.label.contains("rate=1"))
        app.activate()
        press("pause")
        let first = activate()
        let start = uptime
        for i in 0...9 {
            waitUntil(start+Double(i))
            autoreleasepool { roi(i) }
        }
        restore(first)
        player.activate()
        Thread.sleep(forTimeInterval:1)
        print("MUSIC_AFTER",playerStatus.label)
        snap("music-after")
        play("Stop")
        app.activate()
        inspect("music")
        for (i,name) in ["Full video","Video"].enumerated() {
            let previous = Int(field("point") ?? "") ?? 0
            let observed = activate()
            XCTAssertEqual(observed,id)
            player.activate()
            play(name)
            if i == 1 {
                snap("other-video")
                print("OTHER_VIDEO",playerStatus.label)
                play("Other PiP")
                print("OTHER_PIP",playerStatus.label)
            }
            for j in 0..<8 {
                snap("media-\(i)-\(j)")
                Thread.sleep(forTimeInterval:1)
            }
            if i == 1 {
                XCUIDevice.shared.press(.home)
                Thread.sleep(forTimeInterval:2)
                snap("other-home")
            }
            player.terminate()
            app.activate()
            inspect("video-\(i)")
            XCTAssertGreaterThan(Int(field("point") ?? "") ?? 0,previous)
            if i == 0 {
                player.launch()
                app.activate()
            }
        }
        press("finish")
        press("save")
        XCTAssertTrue(app.buttons["close-report"].firstMatch.waitForExistence(timeout:12))
        snap("media-report")
    }
}
