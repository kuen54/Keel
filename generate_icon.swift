import Cocoa

/// Draw in physical pixels. Set the logical size only after rendering.
private func renderPNG(size: Int, retina: Bool) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let ctx = graphics.cgContext
    let s = CGFloat(size)
    let full = CGRect(x: 0, y: 0, width: s, height: s)
    let radius = s * 0.2237
    func plate(inset: CGFloat) -> CGPath {
        CGPath(roundedRect: full.insetBy(dx: inset, dy: inset),
               cornerWidth: radius - inset, cornerHeight: radius - inset, transform: nil)
    }
    ctx.clear(full)
    ctx.addPath(plate(inset: 0))
    ctx.clip()
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let depthComponents: [CGFloat] = [
        6.0 / 255.0, 8.0 / 255.0, 12.0 / 255.0, 1.0,
        13.0 / 255.0, 16.0 / 255.0, 23.0 / 255.0, 1.0
    ]
    let depth = CGGradient(colorSpace: space, colorComponents: depthComponents, locations: nil, count: 2)!
    ctx.drawLinearGradient(depth, start: .zero, end: CGPoint(x: 0, y: s), options: [])

    let hairline = max(1, s * 0.002)
    ctx.setStrokeColor(gray: 1, alpha: 0.14)
    ctx.setLineWidth(hairline)
    ctx.addPath(plate(inset: hairline / 2))
    ctx.strokePath()
    if size > 32 {
        ctx.saveGState()
        ctx.clip(to: CGRect(x: 0, y: s * 0.92, width: s, height: s * 0.08))
        ctx.setStrokeColor(gray: 1, alpha: 0.08)
        ctx.addPath(plate(inset: hairline * 1.5))
        ctx.strokePath()
        ctx.restoreGState()
    }

    let mark = full.insetBy(dx: s * 0.20, dy: s * 0.20)
    KeelLogo.draw(in: ctx, rect: mark, color: NSColor.white.cgColor, flippedForCoreAnimation: true)

    // Thin the scale at small sizes, retaining the center and quarter indices.
    let quarter = size <= 16 ? 1 : size <= 32 ? 2 : size <= 64 ? 4 : 10
    let margin = (s * 0.065).rounded()
    for i in (-2 * quarter)...(2 * quarter) {
        let major = i.isMultiple(of: quarter)
        let width = max(1, (s * (major ? 0.004 : 0.002)).rounded())
        let length = max(1, (s * (i == 0 ? 0.068 : major ? 0.047 : 0.024)).rounded())
        let center = s * (0.5 + CGFloat(i) * 0.16 / CGFloat(quarter))
        let x = i == 0 ? center - width / 2 : (center - width / 2).rounded()
        ctx.setFillColor(gray: 1, alpha: i == 0 ? 0.92 : major ? 0.62 : 0.32)
        for y in [margin, s - margin - length] {
            ctx.fill(CGRect(x: x, y: y, width: width, height: length))
        }
    }

    ctx.setFillColor(NSColor(srgbRed: 0.325, green: 0.506, blue: 1, alpha: 1).cgColor)
    func datum(_ ratio: CGFloat, left: Bool = false, minor: Bool = false) {
        let length = max(minor ? 1 : 2, (s * (minor ? 0.065 : 0.112)).rounded())
        let thickness = max(minor ? 0.8 : 1, s * (minor ? 0.006 : 0.009))
        let y = mark.minY + (1 - ratio) * mark.height
        ctx.fill(CGRect(x: left ? margin : s - margin - length, y: y - thickness / 2,
                        width: length, height: thickness))
    }
    datum(KeelLogo.fulcrumYRatio, left: true)
    datum(KeelLogo.fulcrumYRatio)
    datum(KeelLogo.armsBottomYRatio, minor: true)

    let points = retina ? s / 2 : s
    bitmap.size = NSSize(width: points, height: points)
    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return data
}

/// Writes a spec-compliant Apple `.icns` container directly from PNG representations
/// (`icp4`/`ic11`/`icp5`/`ic12`/`ic07`/`ic13`/`ic08`/`ic14`/`ic09`/`ic10`), so builds
/// also succeed in sandboxed environments where `iconutil`'s XPC/temp-dir access is blocked.
func writeICNS(chunks: [(tag: String, png: Data)], to url: URL) throws {
    func beUInt32(_ v: UInt32) -> Data {
        var big = v.bigEndian
        return Data(bytes: &big, count: 4)
    }

    var body = Data()
    for (tag, png) in chunks {
        guard let tagBytes = tag.data(using: .ascii), tagBytes.count == 4 else { continue }
        body.append(tagBytes)
        body.append(beUInt32(UInt32(8 + png.count)))
        body.append(png)
    }
    var out = Data("icns".utf8)
    out.append(beUInt32(UInt32(8 + body.count)))
    out.append(body)
    try out.write(to: url, options: .atomic)
}

// ── Main ──
// Wrapped in @main (not top-level statements) because build.sh compiles this file
// together with Sources/KeelLogo.swift — in a multi-file swiftc invocation only a
// file literally named main.swift may contain top-level code.

@main
enum GenerateIcon {
    static func main() throws {

        let iconsetPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
        let iconsetURL = URL(fileURLWithPath: iconsetPath)
        try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

        let entries: [(name: String, tag: String, px: Int, retina: Bool)] = [
            ("icon_16x16.png",      "icp4", 16,   false),
            ("icon_16x16@2x.png",   "ic11", 32,   true),
            ("icon_32x32.png",      "icp5", 32,   false),
            ("icon_32x32@2x.png",   "ic12", 64,   true),
            ("icon_128x128.png",    "ic07", 128,  false),
            ("icon_128x128@2x.png", "ic13", 256,  true),
            ("icon_256x256.png",    "ic08", 256,  false),
            ("icon_256x256@2x.png", "ic14", 512,  true),
            ("icon_512x512.png",    "ic09", 512,  false),
            ("icon_512x512@2x.png", "ic10", 1024, true),
        ]

        var icnsChunks: [(tag: String, png: Data)] = []
        for entry in entries {
            let png = try renderPNG(size: entry.px, retina: entry.retina)
            try png.write(to: iconsetURL.appendingPathComponent(entry.name), options: .atomic)
            icnsChunks.append((tag: entry.tag, png: png))
        }

        // Also write the `.icns` directly (either explicit argv[2] or sibling `<name>.icns`
        // when argv[1] ends with `.iconset`) so sandboxed builds work without `iconutil`.
        let icnsURL: URL? = {
            if CommandLine.arguments.count > 2 {
                return URL(fileURLWithPath: CommandLine.arguments[2])
            }
            if iconsetPath.hasSuffix(".iconset") {
                let stem = String(iconsetPath.dropLast(".iconset".count))
                return URL(fileURLWithPath: stem + ".icns")
            }
            return nil
        }()
        if let icnsURL = icnsURL {
            try writeICNS(chunks: icnsChunks, to: icnsURL)
        }

        print("Generated Keel 2A icon in \(iconsetPath)")
    }
}
