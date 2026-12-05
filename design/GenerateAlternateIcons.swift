// Extends the existing Minus mark with six materials. Run with the macOS Swift toolchain.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

private let size: CGFloat = 1024
private let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
private let assets = root.appendingPathComponent("TidyAlbum/Assets.xcassets")
private let iconSlots: [(idiom: String, points: String, scale: String, pixels: Int)] = [
    ("iphone", "20x20", "2x", 40), ("iphone", "20x20", "3x", 60),
    ("iphone", "29x29", "2x", 58), ("iphone", "29x29", "3x", 87),
    ("iphone", "40x40", "2x", 80), ("iphone", "40x40", "3x", 120),
    ("iphone", "60x60", "2x", 120), ("iphone", "60x60", "3x", 180),
    ("ipad", "20x20", "1x", 20), ("ipad", "20x20", "2x", 40),
    ("ipad", "29x29", "1x", 29), ("ipad", "29x29", "2x", 58),
    ("ipad", "40x40", "1x", 40), ("ipad", "40x40", "2x", 80),
    ("ipad", "76x76", "1x", 76), ("ipad", "76x76", "2x", 152),
    ("ipad", "83.5x83.5", "2x", 167), ("ios-marketing", "1024x1024", "1x", 1024)
]

private func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

private struct Design {
    let name: String
    let title: String
    let detail: String
    let background: [Int]
    let cards: [Int]
    let outlines: [Int]
    let bar: [Int]
    let glow: Int
}

private let designs: [Design] = [
    Design(name: "Mint", title: "薄荷", detail: "整理 20 项解锁",
           background: [0xF1FFE8, 0xB5E9C7, 0x76C6AC], cards: [0xA8D8B5, 0xC2E8CF],
           outlines: [0xE7FFEC, 0x5EAA90], bar: [0x285B48, 0x0C372F], glow: 0x163E31),
    Design(name: "Sunset", title: "落日", detail: "整理 100 项解锁",
           background: [0xFFCE8B, 0xEF7969, 0x662B61], cards: [0x9D445A, 0xC66464],
           outlines: [0xFFC08A, 0x8E385E], bar: [0xFFF6C9, 0xFFCD81, 0xFFAE7F], glow: 0xFF8E61),
    Design(name: "Glacier", title: "冰川", detail: "整理 500 项解锁",
           background: [0xEDF5FF, 0xB4C6D8, 0x6D819B], cards: [0x6C829F, 0x92A8C1],
           outlines: [0xF2FCFF, 0xA5BDD9, 0x46617E],
           bar: [0xF5FDFF, 0xA9BECE, 0xF8FFFF, 0x8295AC, 0xD8EEFA], glow: 0x3C5673),
    Design(name: "Aurora", title: "极光", detail: "Minus Pro 专属",
           background: [0x10172D, 0x151128, 0x080E1D], cards: [0x172C43, 0x20314F],
           outlines: [0x9CFFDC, 0x62CAE8, 0x9675FC], bar: [0xA8FFE2, 0x63E1F2, 0xA197FF], glow: 0x55E3EC),
    Design(name: "Lava", title: "熔岩", detail: "整理 2000 项解锁",
           background: [0x28171C, 0x171216, 0x0D0E15], cards: [0x321A22, 0x4D2529],
           outlines: [0xFFAA67, 0xF0603C, 0x84252C], bar: [0xFFF0AD, 0xFFB65B, 0xFF6845], glow: 0xF56A31),
    Design(name: "Cosmos", title: "星河", detail: "整理 5000 项解锁",
           background: [0x291C45, 0x13172F, 0x080E20], cards: [0x282D4A, 0x3D3E68],
           outlines: [0xD0B9FF, 0x8999E5, 0xF1B4E6],
           bar: [0xFFE0F8, 0xCABDFF, 0x91DBF4, 0xD4F5E5, 0xF1CBF4], glow: 0xAC91ED)
]

private func context(width: Int, height: Int) -> CGContext {
    guard let result = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
        fatalError("Cannot create drawing context")
    }
    result.interpolationQuality = .high
    return result
}

private func linear(_ ctx: CGContext, _ colors: [CGColor],
                    from start: CGPoint = CGPoint(x: 120, y: 1000),
                    to end: CGPoint = CGPoint(x: 900, y: 0), path: CGPath? = nil) {
    ctx.saveGState()
    if let path { ctx.addPath(path); ctx.clip() }
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

private func glow(_ ctx: CGContext, hex: Int, center: CGPoint, radius: CGFloat, opacity: CGFloat) {
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [color(hex, opacity), color(hex, 0)] as CFArray,
                              locations: [0, 1])!
    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                          endCenter: center, endRadius: radius, options: [])
}

private func rounded(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

private func background(_ ctx: CGContext, design: Design) {
    linear(ctx, design.background.map { color($0) })
    switch design.name {
    case "Mint":
        glow(ctx, hex: 0xFFFFFF, center: CGPoint(x: 180, y: 970), radius: 830, opacity: 0.75)
    case "Sunset":
        glow(ctx, hex: 0xFFEFC3, center: CGPoint(x: 180, y: 1024), radius: 780, opacity: 0.7)
        glow(ctx, hex: 0xFA8F75, center: CGPoint(x: 1024, y: 330), radius: 680, opacity: 0.5)
        for index in 0..<3 {
            let path = CGMutablePath()
            let offset = CGFloat(index) * 170
            path.move(to: CGPoint(x: -100, y: 320 + offset))
            path.addLine(to: CGPoint(x: 1124, y: 840 + offset))
            path.addLine(to: CGPoint(x: 1124, y: 930 + offset))
            path.addLine(to: CGPoint(x: -100, y: 410 + offset))
            path.closeSubpath()
            ctx.addPath(path); ctx.setFillColor(color(0xFFF3D5, 0.045)); ctx.fillPath()
        }
    case "Glacier":
        let plane = CGMutablePath()
        plane.move(to: CGPoint(x: 0, y: 0)); plane.addLine(to: CGPoint(x: 1024, y: 780))
        plane.addLine(to: CGPoint(x: 1024, y: 1024)); plane.addLine(to: CGPoint(x: 0, y: 1024))
        plane.closeSubpath()
        linear(ctx, [color(0xFFFFFF, 0.28), color(0xD0E6F9, 0)], path: plane)
    case "Aurora":
        glow(ctx, hex: 0x32DBB7, center: CGPoint(x: 80, y: 180), radius: 720, opacity: 0.38)
        glow(ctx, hex: 0x9774FE, center: CGPoint(x: 1020, y: 1000), radius: 760, opacity: 0.48)
        for index in 0..<3 {
            let ribbon = CGMutablePath()
            ribbon.move(to: CGPoint(x: -150, y: 120 + CGFloat(index) * 55))
            ribbon.addCurve(to: CGPoint(x: 1200, y: 780 + CGFloat(index) * 55),
                            control1: CGPoint(x: 160, y: 850), control2: CGPoint(x: 800, y: 160))
            ctx.addPath(ribbon); ctx.setLineWidth(3 + CGFloat(index) * 2)
            ctx.setStrokeColor(color(0x72FFE1, 0.06 + CGFloat(index) * 0.018)); ctx.strokePath()
        }
    case "Lava":
        glow(ctx, hex: 0xD34522, center: CGPoint(x: 1050, y: -40), radius: 900, opacity: 0.58)
        glow(ctx, hex: 0xA5273E, center: CGPoint(x: 0, y: 900), radius: 630, opacity: 0.22)
        for index in 0..<4 {
            let seam = CGMutablePath()
            seam.move(to: CGPoint(x: 160 + CGFloat(index) * 38, y: -100))
            seam.addCurve(to: CGPoint(x: 1140, y: 840 + CGFloat(index) * 70),
                          control1: CGPoint(x: 850, y: 110), control2: CGPoint(x: 370, y: 550))
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 22, color: color(0xFF7636, 0.4))
            ctx.addPath(seam); ctx.setLineWidth(2.5)
            ctx.setStrokeColor(color(0xFF9960, 0.12)); ctx.strokePath()
            ctx.restoreGState()
        }
    case "Cosmos":
        glow(ctx, hex: 0x8250BE, center: CGPoint(x: 180, y: 1060), radius: 850, opacity: 0.38)
        glow(ctx, hex: 0x3B84BF, center: CGPoint(x: 1000, y: 120), radius: 700, opacity: 0.25)
        var seed: UInt64 = 27
        func random() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(seed >> 40) / CGFloat(1 << 24)
        }
        for _ in 0..<80 {
            let x = random() * size, y = random() * size, radius = 0.7 + random() * 1.8
            ctx.setFillColor(color(0xDBE4FF, 0.10 + random() * 0.3))
            ctx.fillEllipse(in: CGRect(x: x, y: y, width: radius * 2, height: radius * 2))
        }
        ctx.saveGState()
        ctx.translateBy(x: 512, y: 512); ctx.rotate(by: .pi / 7)
        ctx.setLineWidth(2); ctx.setStrokeColor(color(0xC2B7F4, 0.24))
        ctx.strokeEllipse(in: CGRect(x: -420, y: -186, width: 840, height: 372))
        ctx.restoreGState()
        for point in [CGPoint(x: 208, y: 786), CGPoint(x: 820, y: 270)] {
            ctx.setFillColor(color(0xE4DEFF, 0.8))
            let star = CGMutablePath()
            star.move(to: CGPoint(x: point.x, y: point.y + 17))
            star.addLine(to: CGPoint(x: point.x + 4, y: point.y + 4))
            star.addLine(to: CGPoint(x: point.x + 17, y: point.y))
            star.addLine(to: CGPoint(x: point.x + 4, y: point.y - 4))
            star.addLine(to: CGPoint(x: point.x, y: point.y - 17))
            star.addLine(to: CGPoint(x: point.x - 4, y: point.y - 4))
            star.addLine(to: CGPoint(x: point.x - 17, y: point.y))
            star.addLine(to: CGPoint(x: point.x - 4, y: point.y + 4)); star.closeSubpath()
            ctx.addPath(star); ctx.fillPath()
        }
    default: break
    }
}

private func render(_ design: Design) -> CGImage {
    let ctx = context(width: 1024, height: 1024)
    background(ctx, design: design)

    for (index, placement) in [(-62.0, 10.0, 10.0), (28.0, -8.0, -4.0)].enumerated() {
        var transform = CGAffineTransform(translationX: 512 + placement.0, y: 512 + placement.1)
            .rotated(by: placement.2 * .pi / 180)
        let rect = CGRect(x: -166, y: -220, width: 332, height: 440)
        let path = CGPath(roundedRect: rect, cornerWidth: 48, cornerHeight: 48, transform: &transform)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 30, color: color(0x000000, 0.22))
        ctx.addPath(path); ctx.setFillColor(color(design.cards[index])); ctx.fillPath()
        ctx.restoreGState()
        linear(ctx, [color(design.cards[index]), color(design.cards[index]), color(0x000000, 0.24)], path: path)
        let stroke = path.copy(strokingWithWidth: 15, lineCap: .round, lineJoin: .round, miterLimit: 4)
        linear(ctx, design.outlines.map { color($0) }, path: stroke)
        linear(ctx, [color(0xFFFFFF, 0.10), color(0xFFFFFF, 0)],
               from: CGPoint(x: 260, y: 740), to: CGPoint(x: 630, y: 380), path: path)
    }

    let barRect = CGRect(x: 222, y: 450, width: 580, height: 124)
    let bar = rounded(barRect, radius: 62)
    let isNeon = ["Aurora", "Lava", "Cosmos"].contains(design.name)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: isNeon ? 50 : 24,
                  color: color(design.glow, isNeon ? 0.65 : 0.25))
    ctx.addPath(bar); ctx.setFillColor(color(design.bar[0])); ctx.fillPath()
    ctx.restoreGState()
    if design.name == "Glacier" {
        var shift = CGAffineTransform(translationX: 0, y: -8)
        ctx.addPath(bar.copy(using: &shift)!); ctx.setFillColor(color(0x5B7187)); ctx.fillPath()
    }
    linear(ctx, design.bar.map { color($0) },
           from: CGPoint(x: 300, y: 585), to: CGPoint(x: 760, y: 430), path: bar)
    ctx.saveGState()
    ctx.addPath(bar); ctx.clip()
    linear(ctx, [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)],
           from: CGPoint(x: 512, y: 574), to: CGPoint(x: 512, y: 500))
    if design.name == "Glacier" {
        for y in stride(from: 452, through: 574, by: 3) {
            ctx.setFillColor(color(0xFFFFFF, 0.045))
            ctx.fill(CGRect(x: 222, y: y, width: 580, height: 1))
        }
    }
    ctx.restoreGState()
    let edge = bar.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 4)
    linear(ctx, [color(0xFFFFFF, 0.38), color(0xFFFFFF, 0.02)], path: edge)
    return ctx.makeImage()!
}

private func write(_ image: CGImage, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Cannot create PNG at \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    precondition(CGImageDestinationFinalize(destination))
}

private func metadata(filename: String, appIcon: Bool) throws -> Data {
    let entries: [[String: String]] = appIcon ? iconSlots.map { slot in
        ["filename": slot.pixels == 1024 ? filename : "Icon-\(slot.pixels).png",
         "idiom": slot.idiom, "size": slot.points, "scale": slot.scale]
    } : [["filename": filename, "idiom": "universal"]]
    return try JSONSerialization.data(withJSONObject: ["images": entries, "info": ["author": "xcode", "version": 1]],
                                      options: [.prettyPrinted, .sortedKeys])
}

private func label(_ text: String, in ctx: CGContext, centerX: CGFloat, y: CGFloat,
                   size: CGFloat, hex: Int, font: String = "PingFangSC-Semibold") {
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(hex)
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    ctx.textPosition = CGPoint(x: centerX - width / 2, y: y)
    CTLineDraw(line, ctx)
}

var rendered: [CGImage] = []
for design in designs {
    let image = render(design)
    rendered.append(image)
    let icon = assets.appendingPathComponent("AppIcon\(design.name).appiconset")
    try write(image, to: icon.appendingPathComponent("Icon.png"))
    for pixels in Set(iconSlots.map(\.pixels)).sorted() where pixels != 1024 {
        let smaller = context(width: pixels, height: pixels)
        smaller.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        try write(smaller.makeImage()!, to: icon.appendingPathComponent("Icon-\(pixels).png"))
    }
    try metadata(filename: "Icon.png", appIcon: true).write(to: icon.appendingPathComponent("Contents.json"))
    let preview = assets.appendingPathComponent("IconPreview\(design.name).imageset")
    try write(image, to: preview.appendingPathComponent("Icon.png"))
    try metadata(filename: "Icon.png", appIcon: false).write(to: preview.appendingPathComponent("Contents.json"))
    print("Generated AppIcon\(design.name)")
}

let classicPreview = assets.appendingPathComponent("IconPreviewClassic.imageset")
try FileManager.default.createDirectory(at: classicPreview, withIntermediateDirectories: true)
let classicData = try Data(contentsOf: assets.appendingPathComponent("AppIcon.appiconset/AppIcon.png"))
try classicData.write(to: classicPreview.appendingPathComponent("Icon.png"))
try metadata(filename: "Icon.png", appIcon: false).write(to: classicPreview.appendingPathComponent("Contents.json"))

let sheet = context(width: 1320, height: 1060)
sheet.setFillColor(color(0x111218)); sheet.fill(CGRect(x: 0, y: 0, width: 1320, height: 1060))
label("Minus · 图标收藏", in: sheet, centerX: 660, y: 976, size: 36, hex: 0xF1F3F7)
for (index, design) in designs.enumerated() {
    let x = CGFloat(index % 3) * 420 + 112
    let y: CGFloat = index < 3 ? 640 : 190
    sheet.saveGState()
    sheet.addPath(rounded(CGRect(x: x, y: y, width: 256, height: 256), radius: 58)); sheet.clip()
    sheet.draw(rendered[index], in: CGRect(x: x, y: y, width: 256, height: 256))
    sheet.restoreGState()
    label(design.title, in: sheet, centerX: x + 128, y: y - 48, size: 28, hex: 0xF1F3F7)
    label(design.detail, in: sheet, centerX: x + 128, y: y - 80, size: 18, hex: 0x9299A8)
}
try write(sheet.makeImage()!, to: root.appendingPathComponent("design/AppIconCollection.png"))
print("Generated design/AppIconCollection.png")
