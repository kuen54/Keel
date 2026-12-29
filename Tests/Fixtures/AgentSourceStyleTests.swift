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

    private static func luminance(_ color: Color) -> Double {
        let rgb = NSColor(color).usingColorSpace(.sRGB)!
        precondition(rgb.alphaComponent == 1, "Contrast requires opaque colors")
        func linear(_ component: CGFloat) -> Double {
            let c = Double(component)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
             + 0.0722 * linear(rgb.blueComponent)
    }

    static func checkPilaPalettes() {
        precondition(TelemetryThemePreset.allCases.count == 7)
        var surfaces = Set<AGYTheme.CacheKey>()
        for (scheme, notch, increased) in [
            (ColorScheme.light, false, false), (.dark, false, false), (.dark, true, false),
            (.light, false, true), (.dark, false, true), (.dark, true, true),
        ] {
            let canonical = AGYTheme(visualMode: .pila, colorScheme: scheme, isNotch: notch,
                                     isIncreasedContrast: increased)
            precondition(surfaces.insert(canonical.cacheKey).inserted)
            for preset in TelemetryThemePreset.allCases {
                let theme = AGYTheme(preset: preset, visualMode: .pila, colorScheme: scheme,
                                     isNotch: notch, isIncreasedContrast: increased)
                let context = "\(preset) \(scheme) notch=\(notch) increased=\(increased)"
                let p = theme.pila
                precondition(theme == canonical && theme.cacheKey == canonical.cacheKey, context)
                precondition(theme.preset == .monolith && p == canonical.pila && !theme.isMultiColorSpectrum, context)
                precondition(theme.presentation.persistedPreset == preset && !theme.presentation.showsThemeShortcutHint
                             && !theme.presentation.usesArchivalGrain, context)
                for mode in [TelemetryVisualMode.instrument, .classic] {
                    let studio = AGYTheme(preset: preset, visualMode: mode, colorScheme: scheme, isNotch: notch)
                    precondition(theme.cacheKey != studio.cacheKey, context)
                }
                for bucket in ExternalModelBucket.allCases {
                    let id = bucket.rawValue
                    precondition(theme.bucketColor(id: id) == canonical.bucketColor(id: id), context)
                    precondition(theme.bucketPattern(id: id) == canonical.bucketPattern(id: id), context)
                }
                for source in AgentSource.allCases {
                    precondition(theme.sourceAccent(for: source) == canonical.sourceAccent(for: source), context)
                    precondition(theme.replayHarnessAccent(for: source) == canonical.replayHarnessAccent(for: source), context)
                }
                // The production heatmap exposes five discrete levels from zero to full intensity.
                for intensity in [0.0, 0.25, 0.5, 0.75, 1.0] {
                    let level = Int(intensity * 4)
                    precondition(theme.heatmapColor(level: level) == canonical.heatmapColor(level: level), context)
                }
                let codex = theme.forUsageFilter(.codex, hasFable: false)
                let fable = theme.forUsageFilter(.claudeCode, hasFable: true)
                let opus = theme.forUsageFilter(.claudeCode, hasFable: false)
                precondition(Set([theme, codex, fable, opus].map(\.cacheKey)).count == 4, context)
                precondition(codex == theme.forActiveSources([.codex], hasFable: false), context)
                precondition(fable == theme.forActiveSources([.claudeCode], hasFable: true), context)
                precondition(opus == theme.forActiveSources([.claudeCode], hasFable: false), context)
                precondition(codex.bucketColor(id: ExternalModelBucket.gptAstra.rawValue) == theme.accent, context)
                precondition(fable.bucketColor(id: ExternalModelBucket.claudeFable.rawValue) == theme.accent, context)
                precondition(opus.bucketColor(id: ExternalModelBucket.claudeOpus.rawValue) == theme.accent, context)
                precondition(codex.forActiveSources([.codex, .claudeCode], hasFable: true) == theme, context)
                precondition(opus.forActiveSources([.antigravity], hasFable: false) == theme, context)

                func contrast(_ foreground: Color, _ background: Color) -> Double {
                    let a = luminance(foreground), b = luminance(background)
                    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
                }
                let dark = scheme == .dark
                let canvas: UInt32 = notch ? 0x000000 : dark ? 0x090A0C : 0xFDFDFD
                precondition(theme.canvas == p.canvas && p.canvas == Color(rgb: canvas), context)
                precondition(theme.isIncreasedContrast == increased && p.isIncreasedContrast == increased, context)
                precondition(theme.cacheKey.isIncreasedContrast == increased, context)
                precondition(theme.inkPrimary == p.ink && theme.inkSecondary == p.inkQuiet, context)
                precondition(theme.inkMuted == p.inkMuted && theme.accent == p.ink, context)
                precondition(p.paperWarm == Color(rgb: notch ? 0x161514 : dark ? 0x1A1917 : 0xEEECE8), context)
                precondition(p.paperCool == Color(rgb: notch ? 0x14171C : dark ? 0x181C22 : 0xE9ECEF), context)
                let muted: UInt32 = increased ? (dark ? 0xA6A49F : 0x63615D) : (dark && !notch ? 0x75736E : 0x8A8884)
                precondition(p.inkMuted == Color(rgb: muted), context)
                let orbs: [UInt32] = dark
                    ? [0xFF8373, 0xFF6E88, 0x6FA3FF, 0x8C8FF7, 0x4EDBB9]
                    : [0xFB8574, 0xFA8198, 0x719EF6, 0x8689EB, 0x5BD0B5]
                precondition([p.orbCoral, p.orbRose, p.orbBlue, p.orbIndigo, p.orbMint] == orbs.map { Color(rgb: $0) }, context)
                let accents: [UInt32]
                switch (dark, increased) {
                case (false, false): accents = [0x7F83E8, 0x4BC2A6, 0x6A98F2]
                case (false, true): accents = [0x5F63D6, 0x2E9C83, 0x3F74E0]
                case (true, false): accents = [0x8C8FF7, 0x4EDBB9, 0x6FA3FF]
                case (true, true): accents = [0xA3A6FA, 0x72E6C9, 0x93BBFF]
                }
                precondition([p.accentIndigo, p.accentMint, p.accentBlue] == accents.map { Color(rgb: $0) }, context)
                if dark && !notch && !increased {
                    precondition(contrast(p.ink, p.paperCool) >= 13.4, context)
                    precondition(contrast(p.inkQuiet, p.paperCool) >= 5.9, context)
                    precondition(contrast(p.inkMuted, p.paperCool) >= 3.6, context)
                }
                if !dark {
                    for color in [p.halftoneDense, p.halftoneSparse] {
                        let rgb = NSColor(color).usingColorSpace(.sRGB)!
                        let channels = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
                        let delta = zip(channels, [0xE9, 0xEC, 0xEF]).map { abs(Int(($0 * 255).rounded()) - $1) }
                        precondition(delta.max()! <= (increased ? 112 : 80), context)
                        precondition(rgb.saturationComponent < 0.12, context)
                    }
                }
                let inks: [UInt32]
                switch (dark, increased) {
                case (false, false): inks = [0x3E3D3B, 0x6A6864, 0x52504C, 0xAEACA8, 0x9BA3AD]
                case (false, true): inks = [0x2A2928, 0x4A4845, 0x3E3D3B, 0x7E7C78, 0x7D848D]
                case (true, false): inks = [0xE6E4DF, 0x9A9893, 0xC9C7C2, notch ? 0x55534E : 0x57554F, 0x6A7382]
                case (true, true): inks = [0xF4F2EE, 0xC2C0BB, 0xE6E4DF, 0x7A7873, 0x8A919C]
                }
                precondition([p.ink, p.inkQuiet, p.inkSolid, p.inkFaint, p.halftoneDense] == inks.map { Color(rgb: $0) }, context)
                let paperDetails: [UInt32]
                if notch {
                    paperDetails = increased ? [0x4A4843, 0x45433F, 0x434954] : [0x2E2D2A, 0x262523, 0x2B3039]
                } else if dark {
                    paperDetails = increased ? [0x4E4C47, 0x4A4843, 0x474D58] : [0x36352F, 0x2C2B28, 0x333945]
                } else {
                    paperDetails = increased ? [0xAFADA8, 0xB5B3AE, 0xA8AEB6] : [0xCFCCC9, 0xDAD8D4, 0xC6CCD4]
                }
                precondition([p.inkWhisper, p.hairline, p.halftoneSparse] == paperDetails.map { Color(rgb: $0) }, context)
                precondition(p.pathWhite == Color(rgb: dark ? 0xE9ECF2 : 0xFFFFFF), context)
                let opacity = increased ? (dark ? 0.09 : 0.07) : (dark ? 0.06 : 0.04)
                precondition(p.hoverWash == p.ink.opacity(opacity), context)
                for paper in [p.paperWarm, p.paperCool, p.canvas] {
                    let wash = NSColor(p.hoverWash).usingColorSpace(.sRGB)!
                    let bg = NSColor(paper).usingColorSpace(.sRGB)!
                    func blend(_ front: CGFloat, _ back: CGFloat) -> Double {
                        back + (front - back) * wash.alphaComponent
                    }
                    let hovered = Color(red: blend(wash.redComponent, bg.redComponent),
                                        green: blend(wash.greenComponent, bg.greenComponent),
                                        blue: blend(wash.blueComponent, bg.blueComponent))
                    precondition(contrast(p.ink, hovered) >= 4.5, context)
                    for ink in [p.ink, p.inkQuiet, p.inkSolid] {
                        precondition(contrast(ink, paper) >= 4.5, "\(context) \(ink) on \(paper)")
                    }
                    let ratio = contrast(p.inkMuted, paper)
                    precondition(ratio >= (increased ? 4.5 : 2.9), "\(context) structural ink \(ratio)")
                    // G8's 3:1 target is for Light on paper. Canvas and dark surfaces are brighter.
                    if !increased && !dark && paper != p.canvas {
                        precondition(ratio <= 3.2, "\(context) structural ink \(ratio)")
                    }
                }
                for kind in [AlertPillKind.error, .waiting, .done] {
                    let style = theme.alertPillStyle(for: kind)
                    precondition(style == canonical.alertPillStyle(for: kind), context)
                    precondition(contrast(style.fg, style.bg) >= 4.5, context)
                }
            }
        }
        precondition(surfaces.count == 6)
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
        func checkMode(_ mode: GlyphMotionMode) {
            let running = mode != .idle
            let keel = mode == .keelRelayPulse
            precondition(running ? view.activeAnimationCount > 0 : view.activeAnimationCount == 0)
            precondition(view.allInstalledAnimationsPersistOnCompletion)
            precondition(view.armsAnchorPoint == center)
            precondition(view.isRevealLayerVisible == (keel || mode == .agySheen || mode == .claudeRadiate))
            precondition(view.isArmsRevealVisible == keel)
            precondition(view.armsMaskAnchorPoint == (keel ? CGPoint(x: 0, y: 0.5) : nil))
            switch mode {
            case .keelRelayPulse: precondition(view.revealMaskAnchorPoint == CGPoint(x: 0.5, y: 0))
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

        func checkTrack(_ layer: CALayer, _ key: String, _ values: [NSNumber], _ times: [NSNumber],
                        _ timings: [CAMediaTimingFunctionName]) -> CAKeyframeAnimation {
            guard let track = layer.animation(forKey: key) as? CAKeyframeAnimation else {
                preconditionFailure("Missing Keel animation for \(key)")
            }
            precondition(track.keyPath == key && track.values as? [NSNumber] == values && track.keyTimes == times)
            precondition(track.timingFunctions == timings.map { CAMediaTimingFunction(name: $0) })
            precondition(track.duration == 1.8 && track.repeatCount == .infinity)
            let rate = track.preferredFrameRateRange
            precondition(rate.minimum == 24 && rate.maximum == 30 && rate.preferred == 30)
            return track
        }

        window.contentView!.addSubview(view)
        let container = view.layer!.sublayers!.first!
        let layers = container.sublayers!.compactMap { $0 as? CAShapeLayer }
        // The resolver keeps Keel active. Exercise dimming directly without changing geometry or mode.
        for size: CGFloat in [17, 19.5] {
            let full = CGRect(x: 0, y: 0, width: size, height: size)
            var previousTracks: [CAKeyframeAnimation] = []
            for dimmed in [false, true, false] {
                let state = GlyphVisualState(mode: .keelRelayPulse, dot: .none, isDimmed: dimmed)
                view.configure(kind: .keel, state: state, size: size, ink: dimmed ? .gray : .white)
                checkMode(.keelRelayPulse)
                let ghost: Float = dimmed ? 0.16 : 0.24
                precondition(layers.map(\.opacity) == [ghost, ghost, 1, 1])
                precondition(layers.allSatisfy { !$0.isHidden && $0.anchorPoint == center && $0.bounds == full })
                precondition(layers[0].path == KeelLogo.spineCGPath(in: full, flippedForCoreAnimation: true))
                precondition(layers[1].path == KeelLogo.armsCGPath(in: full, flippedForCoreAnimation: true))
                precondition(layers[2].path == layers[0].path && layers[3].path == layers[1].path)
                let spine = layers[2].mask!, arms = layers[3].mask!
                precondition(spine.backgroundColor == NSColor.white.cgColor && arms.backgroundColor == NSColor.white.cgColor)
                precondition(spine.bounds == full && spine.position == CGPoint(x: full.midX, y: 0))
                precondition(arms.bounds == CGRect(x: 0, y: 0, width: size * 0.55, height: size))
                precondition(arms.position == CGPoint(x: size * 0.45, y: full.midY))
                precondition(view.activeAnimationCount == 4)
                let rise = checkTrack(spine, "transform.scale.y", [0, 1, 1], [0, 0.40, 1], [.easeOut, .linear])
                let sweep = checkTrack(arms, "transform.scale.x", [0, 0, 1, 1], [0, 0.30, 0.70, 1],
                                       [.linear, .easeOut, .linear])
                let tracks = [rise, sweep] + layers.suffix(2).map { shape in
                    checkTrack(shape, "opacity", [1, 1, 0], [0, 0.84, 1], [.linear, .easeInEaseOut])
                }
                precondition(previousTracks.isEmpty || previousTracks.elementsEqual(tracks, by: { $0 === $1 }))
                previousTracks = tracks
            }
        }
        view.stopAllAnimations()
        checkMode(.idle)
        precondition(layers.allSatisfy { $0.opacity == 1 && $0.mask == nil && CATransform3DIsIdentity($0.transform) })

        // Switch directly on a mounted view, including Keel → reduced Keel without changing geometry.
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
                            let shapes = layers.filter { !$0.isHidden }
                            let ghost: Float = state.isDimmed ? 0.16 : 0.24
                            let expected: [Float]
                            if kind == .keel {
                                expected = reduced ? [1, 1] : [ghost, ghost, 1, 1]
                            } else {
                                expected = view.isRevealLayerVisible ? [ghost, 1] : [1]
                            }
                            precondition(shapes.map(\.opacity) == expected)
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
        checkPilaPalettes()
    }
}
