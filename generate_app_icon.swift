import AppKit
import Foundation

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
guard let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
    bytesPerRow: 4096, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("Bitmap allocation failed") }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
NSColor(calibratedRed: 0.055, green: 0.09, blue: 0.07, alpha: 1).setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024)).fill()
let green = NSColor(calibratedRed: 0.65, green: 0.97, blue: 0.10, alpha: 1)
func stroke(_ points: [(CGFloat, CGFloat)], color: NSColor = green, width: CGFloat = 30) {
    guard let first = points.first else { return }
    let path = NSBezierPath()
    path.move(to: NSPoint(x: first.0, y: first.1))
    for point in points.dropFirst() { path.line(to: NSPoint(x: point.0, y: point.1)) }
    path.lineWidth = width; path.lineCapStyle = .round; path.lineJoinStyle = .round
    color.setStroke(); path.stroke()
}
func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, filled: Bool = false) {
    let path = NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    green.setFill(); green.setStroke(); path.lineWidth = 28
    if filled { path.fill() } else { path.stroke() }
}
// Original geometric bicycle, walker and merge paths; no external icon assets.
circle(155, 540, 105); circle(465, 540, 105)
stroke([(155, 540), (260, 735), (365, 540), (155, 540)])
stroke([(260, 735), (465, 540), (415, 795), (485, 795)])
stroke([(220, 735), (300, 735)], width: 24)
circle(335, 905, 43, filled: true)
stroke([(315, 830), (265, 775), (335, 690), (365, 615)])
stroke([(295, 810), (405, 795)])
circle(790, 510, 45, filled: true)
stroke([(780, 430), (730, 285), (660, 145)])
stroke([(730, 285), (850, 145)])
stroke([(770, 410), (870, 340)])
stroke([(765, 410), (690, 365)])
stroke([(100, 125), (250, 230), (450, 230)], color: .white, width: 25)
stroke([(100, 335), (250, 230)], color: .white, width: 25)
stroke([(385, 165), (450, 230), (385, 295)], color: .white, width: 25)
NSGraphicsContext.restoreGraphicsState()
guard let rendered = context.makeImage() else { fatalError("Bitmap rendering failed") }
let bitmap = NSBitmapImageRep(cgImage: rendered)
guard let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("PNG encoding failed") }
try png.write(to: output.appendingPathComponent("AppIcon.png"))
var images = [["filename": "AppIcon.png", "idiom": "ios-marketing", "scale": "1x", "size": "1024x1024"]]
for points in [20, 29, 40, 60] {
    for scale in [2, 3] {
        let pixels = points * scale
        let name = "AppIcon-\(points)@\(scale)x.png"
        guard let small = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: pixels * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fatalError("Icon allocation failed") }
        small.interpolationQuality = .high
        small.draw(rendered, in: CGRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(pixels)))
        guard let image = small.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            fatalError("Icon rendering failed")
        }
        try data.write(to: output.appendingPathComponent(name))
        images.append(["filename": name, "idiom": "iphone", "size": "\(points)x\(points)", "scale": "\(scale)x"])
    }
}
let contents: [String: Any] = [
    "images": images,
    "info": ["author": "xcode", "version": 1]
]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: output.appendingPathComponent("Contents.json"))
print("Generated original geometric app icon")
