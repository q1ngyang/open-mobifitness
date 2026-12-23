import AVFoundation
import CoreText

// The same surface, text, separator and state colours as Android's OverlayPalette.
struct WorkoutPalette {
    static let accents = [0xF2A9BA,0xCD5849,0xF1D87D,0x47669C]
    static let colorSpace = CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static func color(_ rgb:Int) -> CGColor {
        let components = [CGFloat((rgb >> 16) & 255)/255, CGFloat((rgb >> 8) & 255)/255,
                          CGFloat(rgb & 255)/255, 1]
        return CGColor(colorSpace:colorSpace,components:components) ?? CGColor(gray:0,alpha:1)
    }
    let dark:Bool
    var surface:CGColor { Self.color(dark ? 0x1C2129 : 0xFFFFFF) }
    var ink:CGColor { Self.color(dark ? 0xF1F4FA : 0x192538) }
    var muted:CGColor { Self.color(dark ? 0xB8C2D1 : 0x536279) }
    var line:CGColor { Self.color(dark ? 0x3C4552 : 0xDCE3ED) }
    var track:CGColor { Self.color(dark ? 0x394250 : 0xE1E8F1) }
    var primary:CGColor { Self.color(dark ? 0xA9C7FF : 0x0062CC) }
    var soft:CGColor { Self.color(dark ? 0x2C3441 : 0xEDF1F7) }
    var warning:CGColor { Self.color(dark ? 0xFFD08A : 0x995800) }
    var caution:CGColor { Self.color(dark ? 0x49351C : 0xFFF2DB) }
}

protocol WorkoutFrameRendering: Sendable {
    func frame(_ snapshot: WorkoutDisplaySnapshot, width: Int, paused: String?) -> CMSampleBuffer?
}

// Accessed only on the coordinator's serial rendering queue.
final class WorkoutFrameRenderer: WorkoutFrameRendering, @unchecked Sendable {
    private var pool: CVPixelBufferPool?
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var lastTime = CMTime.invalid
    private let lowPower:@Sendable () -> Bool

    init(lowPower:@escaping @Sendable () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }) {
        self.lowPower = lowPower
    }

    func frame(_ snapshot: WorkoutDisplaySnapshot, width requested: Int, paused: String?) -> CMSampleBuffer? {
        // Scale pixel cost only. Page selection, timestamps, training and
        // the logical field layout still use the original request.
        let width = max(640, min(lowPower() ? 800 : 1280, requested / 16 * 16))
        let height = snapshot.overlay.expanded ? width * 3 / 4 : width / 2
        if pixelWidth != width || pixelHeight != height || pool == nil {
            let attributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess else { return nil }
            pixelWidth = width
            pixelHeight = height
        }
        var buffer: CVPixelBuffer?
        guard let pool,
              CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        guard draw(snapshot, width: width, height: height, on: buffer, paused: paused)
        else { return nil }
        var desc: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer,
                                                          formatDescriptionOut: &desc) == noErr, let desc else { return nil }
        var pts = CMClockGetTime(CMClockGetHostTimeClock())
        if lastTime.isValid && pts <= lastTime { pts = lastTime + CMTime(value: 1, timescale: 60_000) }
        lastTime = pts
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: desc,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }

    private func draw(_ snapshot: WorkoutDisplaySnapshot, width: Int, height: Int, on buffer: CVPixelBuffer,
                      paused: String?) -> Bool {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                      space: WorkoutPalette.colorSpace, bitmapInfo: format) else { return false }
        let scale = CGFloat(width) / 800
        context.scaleBy(x: scale, y: scale)
        let overlay = snapshot.overlay
        let palette = WorkoutPalette(dark:overlay.dark)
        let small = !overlay.expanded
        let tiles = snapshot.tiles
        let columns = min(tiles.count,2)
        let rows = columns > 0 ? (tiles.count+columns-1)/columns : 0
        // Only changing the mode changes the aspect. AVKit controls the
        // on-screen size. Resizing a window never changes the metric list.
        let canvas:CGFloat = small ? 400 : 600
        func fill(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ color:CGColor,_ radius:CGFloat = 0) {
            guard w > 0, h > 0 else { return }
            context.setFillColor(color)
            let bounds = CGRect(x:x,y:canvas-y-h,width:w,height:h)
            context.addPath(CGPath(roundedRect:bounds,cornerWidth:radius,cornerHeight:radius,transform:nil))
            context.fillPath()
        }
        @discardableResult
        func text(_ string:String,_ x:CGFloat,_ y:CGFloat,_ limit:CGFloat,_ size:CGFloat,
                  _ color:CGColor,bold:Bool = false,numeric:Bool = false,align:CGFloat = 0) -> CGFloat {
            guard !string.isEmpty, limit > 0 else { return 0 }
            func line(_ point:CGFloat) -> CTLine {
                let name = numeric ? "Menlo-Bold" : (bold ? "HelveticaNeue-Bold" : "HelveticaNeue-Medium")
                let font = CTFontCreateWithName(name as CFString,point,nil)
                let attributes:[NSAttributedString.Key:Any] = [
                    .init(kCTFontAttributeName as String):font, .init(kCTForegroundColorAttributeName as String):color
                ]
                return CTLineCreateWithAttributedString(NSAttributedString(string:string,attributes:attributes))
            }
            var output = line(size)
            var length = CGFloat(CTLineGetTypographicBounds(output,nil,nil,nil))
            if length > limit {
                output = line(size*limit/length)
                length = CGFloat(CTLineGetTypographicBounds(output,nil,nil,nil))
            }
            context.textPosition = CGPoint(x:x+max(0,limit-length)*align,y:canvas-y)
            CTLineDraw(output,context)
            return length
        }
        func badge(_ string:String,_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,warning:Bool = false) {
            fill(x,y,width,46,warning ? palette.caution : palette.soft,23)
            text(string,x+12,y+33,width-24,28,warning ? palette.warning : palette.primary,bold:true,align:0.5)
        }
        func tile(_ field:WorkoutDisplaySnapshot.Tile,x:CGFloat,y:CGFloat,width:CGFloat,height:CGFloat) {
            let labelSize = min(42,height*0.27)
            let numberSize = min(small ? 94 : 76,height*0.52)
            let unitSize = min(numberSize*0.57,small ? 39 : 29)
            let baseline = y + height*0.865
            text(field.label + (field.estimated ? " ≈" : ""),x,y+height*0.325,width,labelSize,palette.muted)
            let unit = field.suffix
            let unitWidth = unit.isEmpty ? 0 : min(width*0.43,CGFloat(unit.count)*unitSize*0.58+6)
            let length = text(field.number,x,baseline,width-unitWidth,numberSize,palette.ink,bold:true,numeric:true)
            if unitWidth > 0 { text(unit,x+length+6,baseline,width-length-6,unitSize,palette.muted) }
        }

        fill(0,0,800,canvas,palette.surface)
        for (index,color) in WorkoutPalette.accents.enumerated() {
            context.saveGState()
            context.translateBy(x:CGFloat(index)*17+39,y:canvas-42)
            context.rotate(by:-.pi/10)
            fill(-5,canvas-20,10,40,WorkoutPalette.color(color),5)
            context.restoreGState()
        }
        text("OpenMOBI",112,54,192,35,palette.ink,bold:true)
        let emphasis = overlay.warning || paused != nil
        badge(paused ?? snapshot.status,322,18,450,warning:emphasis)
        var top:CGFloat = 78
        if !small,let elapsed = overlay.elapsed {
            tile(elapsed,x:34,y:72,width:352,height:112)
            fill(400,86,2,82,palette.line)
            text(overlay.stage,418,108,350,30,palette.muted,bold:true)
            text(overlay.remaining,418,168,350,45,palette.ink,bold:true)
            top = 184
        } else {
            let y:CGFloat = small ? 265 : 463
            badge(overlay.stage,28,y,337)
            badge(overlay.remaining,380,y,392,warning:overlay.elapsed == nil || overlay.warning)
        }
        if let progress = overlay.progress {
            let trackY:CGFloat = small ? 243 : top
            fill(28,trackY,744,8,palette.track,4)
            fill(28,trackY,744*min(1,max(0,progress)),8,palette.primary,4)
            if !small { top += 12 }
        }
        let bottom:CGFloat = small ? (overlay.progress == nil ? 259 : 239) : (overlay.elapsed == nil ? 445 : 518)
        let cell = 756/CGFloat(max(1,columns))
        let row = (bottom-top)/CGFloat(max(1,rows))
        fill(26,top,748,2,palette.line)
        for (i,field) in tiles.enumerated() {
            let x = 22 + CGFloat(i%columns)*cell
            let y = top + CGFloat(i/columns)*row
            if i%columns != 0 { fill(x,y+10,2,row-20,palette.line) }
            else if i > 0 { fill(26,y,748,2,palette.line) }
            tile(field,x:x+10,y:y,width:cell-20,height:row)
        }
        // Keep the level distinct from pending feedback and the live fields.
        // The AVKit window contains no training commands or user identity.
        let level = small && overlay.compactShowsLevel ? nil : overlay.level
        let clock = small && !overlay.compactShowsClock ? overlay.elapsed : nil
        let footer:CGFloat = small ? 325 : 522
        fill(26,footer,748,2,palette.line)
        if let level {
            text(level.label,28,footer+45,176,27,palette.muted)
            text(level.value,216,footer+46,165,32,palette.ink,bold:true)
        }
        let x:CGFloat = level != nil ? 392 : 32
        let detail = clock?.value ?? (paused == nil ? snapshot.page : snapshot.status)
        text(detail,x,footer+45,568-x,clock == nil ? 29 : 36,palette.primary,bold:true)
        text(snapshot.timestamp,577,footer+45,190,27,palette.muted,numeric:true,align:1)
        return true
    }
}
