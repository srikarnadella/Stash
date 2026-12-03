// Draws the Stash app icon: a stack of clips dropping from the notch, flat colour only.
// Usage: swift icon.swift out.png   (build.sh turns it into AppIcon.icns)
import AppKit

let S: CGFloat = 1024

func rgb(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func fill(_ r: CGRect, radius: CGFloat, _ hex: UInt32) {
    rgb(hex).setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
}

let img = NSImage(size: NSSize(width: S, height: S), flipped: true) { _ in
    // Ground: the macOS icon tile (824pt squircle on the 1024 canvas).
    fill(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 186, 0x141518)

    // The notch the shelf drops from.
    fill(CGRect(x: S / 2 - 120, y: 196, width: 240, height: 56), radius: 28, 0xF2F2F0)

    // The stash: older clips peek out behind, narrower and darker; the newest is in front, in the accent.
    fill(CGRect(x: S / 2 - 190, y: 312, width: 380, height: 200), radius: 52, 0x34363B)
    fill(CGRect(x: S / 2 - 240, y: 372, width: 480, height: 200), radius: 60, 0x5E6168)
    fill(CGRect(x: S / 2 - 290, y: 432, width: 580, height: 372), radius: 72, 0x2EE6A6)
    return true
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
img.draw(in: NSRect(x: 0, y: 0, width: S, height: S))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
