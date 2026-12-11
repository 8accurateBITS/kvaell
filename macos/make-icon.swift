// Renders the Kväll website favicon (cream rounded square, italic Georgia "K")
// as a macOS iconset. Usage: swift make-icon.swift <output.iconset>
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try FileManager.default.createDirectory(atPath: outputPath, withIntermediateDirectories: true)

func drawIcon(size: CGFloat) -> Data {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    // Match the favicon proportions, with the padding macOS icons expect.
    let inset = size * 0.094
    let rect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: size * 0.18, yRadius: size * 0.18)
    NSColor(red: 0xF4 / 255, green: 0xF3 / 255, blue: 0xEF / 255, alpha: 1).setFill()
    path.fill()
    NSColor(red: 0xE6 / 255, green: 0xE4 / 255, blue: 0xDF / 255, alpha: 1).setStroke()
    path.lineWidth = max(1, size * 0.006)
    path.stroke()

    let font = NSFont(name: "Georgia-Italic", size: size * 0.53)
        ?? NSFont.systemFont(ofSize: size * 0.53)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(red: 0x1E / 255, green: 0x3A / 255, blue: 0x2F / 255, alpha: 1),
    ]
    let letter = "K" as NSString
    let textSize = letter.size(withAttributes: attributes)
    let origin = NSPoint(
        x: (size - textSize.width) / 2,
        y: (size - textSize.height) / 2 - size * 0.01)
    letter.draw(at: origin, withAttributes: attributes)

    image.unlockFocus()

    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Could not render icon at size \(size)")
    }
    return png
}

let sizes: [(name: String, pixels: CGFloat)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for entry in sizes {
    let data = drawIcon(size: entry.pixels)
    try data.write(to: URL(fileURLWithPath: outputPath).appendingPathComponent(entry.name))
}
print("Iconset written to \(outputPath)")
