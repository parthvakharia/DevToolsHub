// Draws the app icon at every size macOS needs. Run from the project folder:
//   swift design/build-icon.swift
import AppKit

let output = "apps/mac/App/Assets.xcassets/AppIcon.appiconset"
for size in [16, 32, 64, 128, 256, 512, 1024] {
    // The prompt blurs when tiny, so small sizes use a bolder drawing.
    let source = size <= 32 ? "design/AppIcon-small.svg" : "design/AppIcon.svg"
    guard let image = NSImage(contentsOfFile: source),
          let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { fatalError("Couldn’t draw \(source)") }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSGraphicsContext.current?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.current?.flushGraphics()
    try bitmap.representation(using: .png, properties: [:])!
        .write(to: URL(filePath: "\(output)/icon-\(size).png"))
}
