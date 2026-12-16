// Draws the app's icon as macOS shows it and checks both halves keep their colors.
import AppKit

let app = URL(fileURLWithPath: CommandLine.arguments[1]).path
NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
let icon = NSWorkspace.shared.icon(forFile: app)
let size = 256
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                              samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
icon.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
NSGraphicsContext.current?.flushGraphics()

func color(_ x: Int, _ y: Int) -> (Int, Int, Int) {
    let c = bitmap.colorAt(x: x, y: y)!
    return (Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
}
let green = color(58, 62), orange = color(198, 194)
print("green half:", green, "orange half:", orange)
if CommandLine.arguments.contains("--png") {
    print("PNG:" + bitmap.representation(using: .png, properties: [:])!.base64EncodedString())
}
func near(_ a: (Int, Int, Int), _ b: (Int, Int, Int)) -> Bool {
    abs(a.0 - b.0) < 30 && abs(a.1 - b.1) < 30 && abs(a.2 - b.2) < 30
}
exit(near(green, (63, 156, 86)) && near(orange, (248, 162, 71)) ? 0 : 1)
