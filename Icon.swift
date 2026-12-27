import AppKit

let path = ".build/RippleType.iconset"
try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
for n in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let d = n * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: d, pixelsHigh: d,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(d) / 1024)
        transform.concat()
        let shape = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840),
                                 xRadius: 190, yRadius: 190)
        NSGradient(starting: NSColor(srgbRed: 0.23, green: 0.18, blue: 0.61, alpha: 1),
                   ending: NSColor(srgbRed: 0.09, green: 0.08, blue: 0.24, alpha: 1))!
                   .draw(in: shape, angle: -75)
        for (i, h) in [130, 295, 506, 324, 438, 210, 96].enumerated() {
            let bar = NSBezierPath(roundedRect: NSRect(x: 205 + i * 92, y: 512 - h / 2,
                                                      width: 62, height: h), xRadius: 31, yRadius: 31)
            (i < 3 ? NSColor.white : NSColor(srgbRed: 0.38, green: 0.94, blue: 0.82, alpha: 1)).setFill()
            bar.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path + "/" + name))
    }
}
