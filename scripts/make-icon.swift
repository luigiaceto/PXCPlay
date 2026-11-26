// Renders the app icon and packs it into Resources/AppIcon.icns.
// Run from the project root: swift scripts/make-icon.swift
import AppKit

let canvas: CGFloat = 1024
let image = NSImage(size: NSSize(width: canvas, height: canvas), flipped: false) { _ in
    // macOS icon grid: the shape is 824 pt inside the 1024 canvas
    let inset: CGFloat = 100
    let shape = NSRect(x: inset, y: inset, width: canvas - 2 * inset, height: canvas - 2 * inset)
    let path = NSBezierPath(roundedRect: shape, xRadius: 185, yRadius: 185)

    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.shadowBlurRadius = 28
    shadow.set()
    NSColor.black.setFill()
    path.fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    NSGradient(colors: [NSColor(red: 0.05, green: 0.16, blue: 0.55, alpha: 1),
                        NSColor(red: 0.36, green: 0.18, blue: 0.85, alpha: 1)])!
        .draw(in: path, angle: 60)

    NSColor.white.setFill()

    // MacBook silhouette, drawn by hand (Apple's logo and SF Symbols can't be used in app icons)
    let screen = NSBezierPath(roundedRect: NSRect(x: 382, y: 600, width: 260, height: 168), xRadius: 18, yRadius: 18)
    screen.append(NSBezierPath(roundedRect: NSRect(x: 400, y: 618, width: 224, height: 132), xRadius: 6, yRadius: 6).reversed)
    screen.fill()
    let base = NSBezierPath()
    base.move(to: NSPoint(x: 352, y: 590))
    base.line(to: NSPoint(x: 672, y: 590))
    base.line(to: NSPoint(x: 652, y: 566))
    base.line(to: NSPoint(x: 372, y: 566))
    base.close()
    base.fill()

    // a whole apple (no bite) on the screen, centered at (512, 680)
    let apple = NSBezierPath()
    apple.move(to: NSPoint(x: 512, y: 712))                       // top notch
    apple.curve(to: NSPoint(x: 466, y: 668), controlPoint1: NSPoint(x: 492, y: 726), controlPoint2: NSPoint(x: 462, y: 712))
    apple.curve(to: NSPoint(x: 494, y: 636), controlPoint1: NSPoint(x: 468, y: 646), controlPoint2: NSPoint(x: 480, y: 634))
    apple.curve(to: NSPoint(x: 512, y: 640), controlPoint1: NSPoint(x: 502, y: 637), controlPoint2: NSPoint(x: 506, y: 641))
    apple.curve(to: NSPoint(x: 530, y: 636), controlPoint1: NSPoint(x: 518, y: 641), controlPoint2: NSPoint(x: 522, y: 637))
    apple.curve(to: NSPoint(x: 558, y: 668), controlPoint1: NSPoint(x: 544, y: 634), controlPoint2: NSPoint(x: 556, y: 646))
    apple.curve(to: NSPoint(x: 512, y: 712), controlPoint1: NSPoint(x: 562, y: 712), controlPoint2: NSPoint(x: 532, y: 726))
    apple.close()
    apple.fill()
    let leaf = NSBezierPath()
    leaf.move(to: NSPoint(x: 514, y: 718))
    leaf.curve(to: NSPoint(x: 540, y: 742), controlPoint1: NSPoint(x: 514, y: 734), controlPoint2: NSPoint(x: 526, y: 742))
    leaf.curve(to: NSPoint(x: 514, y: 718), controlPoint1: NSPoint(x: 542, y: 726), controlPoint2: NSPoint(x: 530, y: 718))
    leaf.close()
    leaf.fill()

    // controller, smaller, below the Mac
    let config = NSImage.SymbolConfiguration(pointSize: 330, weight: .regular)
        .applying(.init(paletteColors: [.white]))
    if let glyph = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let size = glyph.size
        glyph.draw(in: NSRect(x: (canvas - size.width) / 2, y: 330 - size.height / 2,
                              width: size.width, height: size.height))
    }
    return true
}

let fm = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}

try fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote Resources/AppIcon.icns")
