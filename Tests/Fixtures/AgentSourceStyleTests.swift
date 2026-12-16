import QuartzCore
import SwiftUI

@main
enum AgentSourceStyleTests {
    static func raster(_ path: CGPath, size: Int, rule: CGPathFillRule) -> [UInt8] {
        var pixels = Array(repeating: UInt8(0), count: size * size)
        pixels.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: size, height: size, bitsPerComponent: 8,
                                    bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            context.setFillColor(gray: 1, alpha: 1)
            context.addPath(path)
            context.fillPath(using: rule)
        }
        return pixels
    }

    static func checkGlyphs() {
        let unit = CGRect(x: -1, y: -1, width: 2, height: 2)
        for source in AgentSource.allCases {
            for flipped in [false, true] {
                for rect in [unit, unit.insetBy(dx: -2, dy: 0), unit.insetBy(dx: 0, dy: -2)] {
                    let path = AgentSourceGlyph.cgPath(for: source, in: rect, flippedForCoreAnimation: flipped)
                    let bounds = path.boundingBoxOfPath
                    precondition(!path.isEmpty && !bounds.isEmpty && unit.contains(bounds), "\(source) \(bounds)")
                    precondition(unit.contains(path.boundingBox))
                    if source != .antigravity {
                        precondition(unit.insetBy(dx: 0.001, dy: 0.001).contains(path.boundingBox))
                        var contours = 0
                        path.applyWithBlock { if $0.pointee.type == .closeSubpath { contours += 1 } }
                        precondition(contours == (source == .codex ? 8 : 1))
                    }
                    precondition(bounds.width > 1.5 && bounds.height > 1.5, "\(source) \(bounds)")
                }
            }
            precondition(AgentSourceGlyph.cgPath(for: source, in: .zero).isEmpty)
            precondition(AgentSourceGlyph.cgPath(for: source, in: .infinite).isEmpty)
            for size in [11, 12, 13, 14, 22, 24, 26, 28, 128] {
                let rect = CGRect(x: 0, y: 0, width: size, height: size)
                let down = AgentSourceGlyph.cgPath(for: source, in: rect)
                let up = AgentSourceGlyph.cgPath(for: source, in: rect, flippedForCoreAnimation: true)
                var mirror = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(size))
                let pixels = raster(down, size: size, rule: .winding)
                precondition(pixels.contains { $0 > 128 })
                precondition(pixels == raster(down, size: size, rule: .evenOdd))
                precondition(raster(up, size: size, rule: .winding) == raster(up, size: size, rule: .evenOdd))
                precondition(pixels == raster(up.copy(using: &mirror)!, size: size, rule: .winding))
                if source == .codex && size == 24 {
                    // Sample each flat of the center hexagon, then the open
                    // petal and its outside ribbon in the 24 px raster.
                    for y in 11...12 {
                        for x in 10...13 { precondition(pixels[y * size + x] == 0) }
                    }
                    for k in 0..<6 {
                        let rotation = CGAffineTransform(rotationAngle: CGFloat(k) * .pi / 3)
                        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                            let p = CGPoint(x: x, y: y).applying(rotation)
                            return CGPoint(x: 12 + p.x, y: 12 + p.y)
                        }
                        precondition(!down.contains(point(2.3, 0)))
                        precondition(down.contains(point(3, 0)))
                        let channel = point(4.5, 3.5)
                        let rim = point(6.5, 3.5)
                        let clear = pixels[(size - 1 - Int(channel.y)) * size + Int(channel.x)]
                        let ink = pixels[(size - 1 - Int(rim.y)) * size + Int(rim.x)]
                        precondition(clear < 40 && ink > 160, "Petal \(k): channel \(clear), rim \(ink)")
                    }
                }
            }
        }
    }

    static func checkPalettes() {
        for preset in TelemetryThemePreset.allCases {
            for (scheme, notch) in [(ColorScheme.light, false), (.dark, false), (.dark, true)] {
                let theme = AGYTheme(preset: preset, colorScheme: scheme, isNotch: notch)
                let signals = [theme.signalRed, theme.signalAmber, theme.signalGreen]
                let tracks = AgentSource.allCases.map { theme.replayHarnessAccent(for: $0) }
                precondition(Set(tracks).count == 3 && Set(tracks).isDisjoint(with: signals))
                precondition(theme.replayHarnessAccent(for: .antigravity) == theme.accent)
                if preset != .google {
                    precondition(theme.replayHarnessAccent(for: .codex) == theme.accentSecondary)
                }
                let colors = ExternalModelBucket.allCases.filter { $0 != .externalOther }
                    .map { theme.bucketColor(id: $0.rawValue) }
                precondition(Set(colors).count == colors.count)
                let astra = ExternalModelBucket.gptAstra.rawValue
                let fable = ExternalModelBucket.claudeFable.rawValue
                let opus = ExternalModelBucket.claudeOpus.rawValue
                if preset != .google {
                    let dark = scheme == .dark
                    precondition(theme.bucketColor(id: fable) == theme.inkPrimary.opacity(dark ? 0.74 : 0.68))
                    precondition(theme.bucketColor(id: opus) == theme.inkPrimary.opacity(dark ? 0.56 : 0.52))
                }
                precondition(theme.bucketColor(id: astra, sources: [.codex]) == theme.accentSecondary)
                precondition(theme.bucketColor(id: astra, singleSourceMode: true) == theme.accent)
                let codex = theme.forUsageFilter(.codex, hasFable: false)
                let claude = theme.forUsageFilter(.claudeCode, hasFable: true)
                let opusOnly = theme.forUsageFilter(.claudeCode, hasFable: false)
                precondition(theme.forActiveSources([.codex], hasFable: true) == codex)
                precondition(theme.forActiveSources([.claudeCode], hasFable: true) == claude)
                precondition(theme.forActiveSources([.claudeCode], hasFable: false) == opusOnly)
                precondition(codex.forActiveSources([.antigravity], hasFable: false) == theme)
                precondition(codex.forActiveSources([.codex, .claudeCode], hasFable: true) == theme)
                precondition(claude.forActiveSources([], hasFable: false) == theme)
                precondition(codex.cacheKey != theme.cacheKey && claude.cacheKey != opusOnly.cacheKey)
                precondition(codex.bucketColor(id: astra) == theme.accent)
                precondition(claude.bucketColor(id: fable) == theme.accent)
                precondition(claude.bucketColor(id: opus) == theme.accentSecondary)
                precondition(opusOnly.bucketColor(id: opus) == theme.accent)
                precondition(opusOnly.bucketColor(id: fable) == theme.accentSecondary)
                precondition(theme.bucketColor(id: fable, singleSourceMode: true) == theme.accent)
                precondition(theme.bucketColor(id: opus, singleSourceMode: true) == theme.accentSecondary)
                let buckets: [ExternalModelBucket] = [.claudeFable, .claudeOpus, .claudeSonnet, .claudeHaiku]
                for (palette, direct) in [(claude, false), (opusOnly, false), (theme, true)] {
                    let swatches = buckets.map { palette.bucketColor(id: $0.rawValue, singleSourceMode: direct) }
                    precondition(Set(swatches).count == buckets.count, "\(preset) \(scheme) notch=\(notch) \(palette.cacheKey)")
                }
            }
        }
    }

    static func checkKeelLogo() {
        let invalid: [CGRect] = [.zero, .null, .infinite,
            CGRect(x: 0, y: 0, width: -1, height: 1),
            CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1),
            CGRect(x: 0, y: 0, width: 1, height: CGFloat.nan)]
        for rect in invalid {
            precondition(KeelLogo.cgPath(in: rect).isEmpty)
            precondition(KeelLogo.spineCGPath(in: rect).isEmpty)
            precondition(KeelLogo.armsCGPath(in: rect).isEmpty)
        }
        // Positive signed area is clockwise in the SVG coordinate system.
        for points in [KeelLogo.spinePoints, KeelLogo.armsPoints] {
            var area: CGFloat = 0
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                area += a.0 * b.1 - b.0 * a.1
            }
            precondition(area > 0)
        }
        let square = CGRect(x: 13, y: -7, width: 100, height: 100)
        for rect in [square, square.insetBy(dx: -30, dy: 0), square.insetBy(dx: 0, dy: -30)] {
            for flip in [false, true] {
                let full = KeelLogo.cgPath(in: rect, flippedForCoreAnimation: flip)
                let spine = KeelLogo.spineCGPath(in: rect, flippedForCoreAnimation: flip)
                let arms = KeelLogo.armsCGPath(in: rect, flippedForCoreAnimation: flip)
                let bounds = full.boundingBoxOfPath
                precondition(square.contains(bounds))
                precondition(bounds == CGRect(x: 23, y: flip ? 0 : 5, width: 81, height: 81))
                let gap = arms.boundingBox.minX - spine.boundingBox.maxX
                precondition(gap > 0 && abs(gap / square.width - 0.095) < 1e-8)
                let union = CGMutablePath()
                union.addPath(spine)
                union.addPath(arms)
                precondition(full == union)
            }
        }
        for size in [11, 12, 13, 14, 22, 24, 26, 28, 128] {
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            let down = KeelLogo.cgPath(in: rect)
            let up = KeelLogo.cgPath(in: rect, flippedForCoreAnimation: true)
            let pixels = raster(down, size: size, rule: .winding)
            precondition(pixels.contains { $0 > 128 })
            precondition(pixels == raster(down, size: size, rule: .evenOdd))
            let upright = raster(up, size: size, rule: .winding)
            precondition(upright.contains { $0 > 128 })
            precondition(upright == raster(up, size: size, rule: .evenOdd))
            var mirror = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(size))
            precondition(pixels == raster(up.copy(using: &mirror)!, size: size, rule: .winding))
            guard size == 28 else { continue }
            for y in 0..<size {
                precondition(pixels[y * size + 10] == 0 && pixels[y * size + 11] == 0)
            }
            // Bitmap memory starts at the top, so use the AppKit (y-up) path for SVG row indices.
            func row(_ y: Int, _ columns: Range<Int>) -> [UInt8] {
                columns.map { upright[y * size + $0] }
            }
            precondition(row(13, 0..<10).contains { $0 > 200 })
            precondition(row(13, 12..<28).contains { $0 > 200 })
            let bottom = KeelLogo.spinePoints.filter { $0.1 == 93 }
            precondition(bottom.count == 2)
            let width = abs(bottom[0].0 - bottom[1].0) * 28 / KeelLogo.viewBoxSize
            precondition(width >= 2.2 && abs(width - 2.8) < 1e-8)
            let coverage = row(25, 0..<10).reduce(0.0) { $0 + Double($1) / 255 }
            precondition(coverage >= 2.2)
            for y in 24...25 {
                precondition(row(y, 0..<10).contains { $0 > 200 })
                precondition(row(y, 12..<28).allSatisfy { $0 == 0 })
            }
        }
    }

    @MainActor
    static func checkMotionEngine() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 40, height: 40),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let view = AgentGlyphMotionNSView(size: 14)
        precondition(!view.isFlipped && view.hitTest(.zero) == nil)
        let cases: [(GlyphVisualKind, GlyphMotionMode)] = [
            (.keel, .keelRelayPulse), (.agent(.antigravity), .agySheen),
            (.agent(.codex), .codexSpin), (.agent(.claudeCode), .claudeRadiate)
        ]
        let center = CGPoint(x: 0.5, y: 0.5)
        let fulcrum = CGPoint(x: 0.45, y: 1 - KeelLogo.fulcrumYRatio)
        func checkMode(_ mode: GlyphMotionMode) {
            let running = mode != .idle
            precondition(running ? view.activeAnimationCount > 0 : view.activeAnimationCount == 0)
            precondition(view.allInstalledAnimationsPersistOnCompletion)
            precondition(view.armsAnchorPoint == (mode == .keelRelayPulse ? fulcrum : center))
            precondition(view.isRevealLayerVisible == (mode == .agySheen || mode == .claudeRadiate))
            switch mode {
            case .agySheen: precondition(view.revealMaskAnchorPoint == CGPoint(x: 0.5, y: 1))
            case .claudeRadiate: precondition(view.revealMaskAnchorPoint == center)
            default: precondition(view.revealMaskAnchorPoint == nil)
            }
        }

        for (kind, mode) in cases {
            for reduced in [false, true] {
                func apply(_ active: Bool, busy: Bool = true, size: CGFloat = 14) {
                    let state = GlyphVisualState.resolve(kind: kind, isBusy: busy, dot: .none,
                                                         reduceMotion: reduced, isActive: active)
                    precondition(state.mode == (busy ? (reduced ? .reducedBreathe : mode) : .idle))
                    view.configure(kind: kind, state: state, size: size,
                                   ink: active ? .white : .gray)
                }
                func check(running: Bool) {
                    checkMode(running ? (reduced ? .reducedBreathe : mode) : .idle)
                }
                apply(true)
                check(running: false)
                window.contentView!.addSubview(view)
                check(running: true)
                for active in [false, true] {
                    apply(active)
                    check(running: true)
                }
                view.isHidden = true
                check(running: false)
                apply(false)
                check(running: false)
                view.isHidden = false
                check(running: true)
                view.removeFromSuperview()
                check(running: false)
                window.contentView!.addSubview(view)
                check(running: true)
                view.stopAllAnimations()
                check(running: false)
                apply(true)
                check(running: true)
                apply(true, busy: false)
                check(running: false)
                apply(true, size: 0)
                check(running: false)
                apply(true)
                check(running: true)
                apply(true, size: 14.005)
                precondition(view.intrinsicContentSize.width == 14)
                check(running: true)
                view.removeFromSuperview()
                check(running: false)
            }
        }

        // Switch directly on a mounted view, including Keel → reduced Keel without changing geometry.
        window.contentView!.addSubview(view)
        for preset in TelemetryThemePreset.allCases {
            for (scheme, notch) in [(ColorScheme.light, false), (.dark, false), (.dark, true)] {
                let theme = AGYTheme(preset: preset, colorScheme: scheme, isNotch: notch)
                for (kind, mode) in cases {
                    for reduced in [false, true] {
                        for active in [true, false] {
                            let state = GlyphVisualState.resolve(kind: kind, isBusy: true, dot: .none,
                                                                 reduceMotion: reduced, isActive: active)
                            let ink = state.isDimmed ? theme.inkMuted.opacity(0.42) : theme.inkPrimary
                            view.configure(kind: kind, state: state, size: 13.5, ink: ink)
                            checkMode(reduced ? .reducedBreathe : mode)
                            let container = view.layer!.sublayers!.first!
                            let shapes = container.sublayers!.compactMap { $0 as? CAShapeLayer }.filter { !$0.isHidden }
                            precondition(shapes.count == (kind == .keel || view.isRevealLayerVisible ? 2 : 1))
                            let ghost: Float = state.isDimmed ? 0.16 : 0.24
                            precondition(shapes[0].opacity == (view.isRevealLayerVisible ? ghost : 1))
                            precondition(shapes.last?.opacity == 1)
                            for shape in shapes {
                                precondition(shape.fillColor == NSColor(ink).cgColor)
                                precondition(shape.position == CGPoint(x: shape.anchorPoint.x * 13.5,
                                                                       y: shape.anchorPoint.y * 13.5))
                                precondition(CATransform3DIsIdentity(shape.transform))
                            }
                        }
                    }
                }
            }
        }
        view.removeFromSuperview()
        checkMode(.idle)
    }

    @MainActor
    static func main() {
        checkKeelLogo()
        checkMotionEngine()
        checkGlyphs()
        checkPalettes()
    }
}
