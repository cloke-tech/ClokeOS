// SVG -> PNG (Kantenlänge als 3. Argument): swift render.swift <svg-ordner> <png-ordner> <pixel>
import AppKit
let a = CommandLine.arguments
let src = URL(fileURLWithPath: a[1]), dst = URL(fileURLWithPath: a[2]), px = Int(a[3]) ?? 256
try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
for f in try FileManager.default.contentsOfDirectory(at: src, includingPropertiesForKeys: nil) where f.pathExtension == "svg" {
    guard let img = NSImage(contentsOf: f) else { print("nicht lesbar: \(f.lastPathComponent)"); continue }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: dst.appendingPathComponent(f.deletingPathExtension().lastPathComponent + ".png"))
}
