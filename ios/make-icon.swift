// Renders the Kväll website favicon (cream rounded square, italic Georgia "K")
// as iOS app icon PNGs. Runs on the macOS build host.
// Usage: swift make-icon.swift <app-bundle-dir>
import AppKit

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."

func drawIcon(size: CGFloat) -> Data {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()

    // iOS masks the corners itself, so the icon is full-bleed like the favicon.
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor(red: 0xF4 / 255, green: 0xF3 / 255, blue: 0xEF / 255, alpha: 1).setFill()
    rect.fill()

    let font = NSFont(name: "Georgia-Italic", size: size * 0.59)
        ?? NSFont.systemFont(ofSize: size * 0.59)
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
    ("AppIcon60x60@2x.png", 120),
    ("AppIcon60x60@3x.png", 180),
    ("AppIcon76x76@2x.png", 152),
    ("AppIcon83.5x83.5@2x.png", 167),
    ("AppIcon1024x1024.png", 1024),
]

for entry in sizes {
    let data = drawIcon(size: entry.pixels)
    try data.write(to: URL(fileURLWithPath: outputPath).appendingPathComponent(entry.name))
}
print("iOS icons written to \(outputPath)")
