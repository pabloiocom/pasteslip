// Renders the PasteSlip app icon: near-black rounded square, mint clipboard.
// Usage: swift Scripts/make-icon.swift /path/to/master-1024.png
import AppKit

guard CommandLine.arguments.count == 2 else {
    fputs("usage: make-icon.swift <output.png>\n", stderr)
    exit(1)
}
let outputPath = CommandLine.arguments[1]

let px = 1024
guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
    fputs("could not create bitmap context\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = ctx

let size = CGFloat(px)
let inset = size * 0.05
let bgRect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let bg = NSBezierPath(roundedRect: bgRect, xRadius: size * 0.185, yRadius: size * 0.185)
NSColor(calibratedRed: 0.043, green: 0.043, blue: 0.043, alpha: 1).setFill() // #0b0b0b
bg.fill()

func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
    let copy = NSImage(size: image.size)
    copy.lockFocus()
    image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
    color.set()
    NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
    copy.unlockFocus()
    return copy
}

if let symbol = NSImage(systemSymbolName: "list.clipboard.fill", accessibilityDescription: nil),
   let configured = symbol.withSymbolConfiguration(.init(pointSize: 480, weight: .regular)) {
    let mint = NSColor(srgbRed: 70 / 255, green: 220 / 255, blue: 168 / 255, alpha: 1) // #46dca8
    let glyph = tinted(configured, mint)
    let target = size * 0.52
    let scale = target / max(glyph.size.width, glyph.size.height)
    let w = glyph.size.width * scale
    let h = glyph.size.height * scale
    glyph.draw(
        in: NSRect(x: (size - w) / 2, y: (size - h) / 2, width: w, height: h),
        from: .zero, operation: .sourceOver, fraction: 1
    )
}

ctx.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("png encode failed\n", stderr)
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: outputPath))
print("wrote \(outputPath)")
