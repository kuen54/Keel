import SwiftUI

private struct PilaArtworkKey: Hashable {
    enum Kind: Hashable { case ring, band, daily, matrix, throughput, timeline, barcode, calendar, live }
    let kind: Kind
    let digest: UInt64
    let theme: AGYTheme.CacheKey
    var variant: Int = 0
}

private func pilaCapsule(_ rect: CGRect) -> CGPath {
    let radius = min(rect.width, rect.height) / 2
    return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// MARK: - Quota instruments

typealias PilaDotRingDial = PilaDotRingDialView

struct PilaDotRingDialView: View {
    let layout: PilaDotRingDialLayout
    var resetCountdown: String?
    var isCritical = false
    var warnsEarly = false
    var diameter: CGFloat = 144
    var isUrgentFocus: Bool?
    var showsExpectedPaceRing: Bool
    var showsNumeral: Bool
    let focusOverlayOnly: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    init(layout: PilaDotRingDialLayout, resetCountdown: String? = nil,
         isCritical: Bool = false, warnsEarly: Bool = false, diameter: CGFloat = 144,
         isUrgentFocus: Bool? = nil, showsExpectedPaceRing: Bool = true, showsNumeral: Bool = true,
         focusOverlayOnly: Bool = false) {
        self.layout = layout
        self.resetCountdown = resetCountdown
        self.isCritical = isCritical
        self.warnsEarly = warnsEarly
        self.diameter = diameter
        self.isUrgentFocus = isUrgentFocus
        self.showsExpectedPaceRing = showsExpectedPaceRing
        self.showsNumeral = showsNumeral
        self.focusOverlayOnly = focusOverlayOnly
    }

    var body: some View {
        let colors = theme.pila
        let showUrgentGlow = isUrgentFocus ?? (isCritical || warnsEarly || layout.earlyDepletionSeconds != nil)
        let percent = Int((layout.remainingFraction * 100).rounded())
        let flags = (showUrgentGlow ? 1 : 0) | (showsExpectedPaceRing ? 2 : 0) | (showsNumeral ? 4 : 0)
        let key = PilaArtworkKey(kind: .ring, digest: layout.geometryDigest, theme: theme.cacheKey,
                                 variant: flags | (focusOverlayOnly ? 8 : 0))
        ZStack {
            CachedCGTelemetryArtwork(key: key, width: diameter, height: diameter) { context, size in
                drawFace(in: context, diameter: size.width, colors: colors, urgent: showUrgentGlow)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(percent)%"))
            if let resetCountdown {
                Text(verbatim: String(format: loc("planResetShortFmt"), resetCountdown))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(colors.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: diameter * 0.48)
                    .offset(y: diameter * 0.35)
            }
            if let early = layout.earlyDepletionSeconds {
                Text(verbatim: earlyReadout(early))
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(colors.signalTextRed)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: diameter * 0.94)
                    .offset(y: diameter * 0.445)
            }
        }
        .frame(width: diameter, height: diameter)
    }

    private func earlyReadout(_ seconds: Double) -> String {
        if loc.language == .en, let minutes = Int(exactly: (seconds / 60).rounded()) {
            return minutes == 0 ? "EARLY  <1m" : "EARLY  −\(minutes / 60)h \(minutes % 60)m"
        }
        let duration = PlanSummaryBuilder.formatBurnETADuration(seconds, includeDays: true)
        return String(format: loc("pilaDepletesEarlyFmt"), duration)
    }

    private func drawFace(in context: CGContext, diameter d: CGFloat, colors: PilaSurfaceTokens, urgent: Bool) {
        let scale = d / 128
        let end = layout.lastFilledDotIndex ?? -1
        func ink(_ color: Color) -> CGColor { resolveCGColor(color, isDark: colors.isDark) }
        if urgent, let point = layout.urgentGlowPoint {
            let center = CGPoint(x: d * point.x, y: d * point.y)
            let coral = ink(colors.opticalCoralGlow)
            let stops = [1.0, 0.77, 0.29, 0.0].map { cgColorWithAlphaScale(coral, $0) }
            if let glow = CGGradient(colorsSpace: agySRGBColorSpace, colors: stops as CFArray,
                                     locations: [0, 0.32, 0.65, 1]) {
                context.drawRadialGradient(glow, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: 8 * scale, options: [])
            }
        } else if !urgent, showsExpectedPaceRing, let point = layout.expectedMarkerPoint {
            context.setStrokeColor(ink(colors.opticalMint))
            context.setLineWidth(1.6 * scale)
            context.strokeEllipse(in: pilaCircle(d * point.x, d * point.y, 5.5 * scale))
        }
        let fog = ink(colors.ringTrackFog)
        // The live focus overlay restores only the three dots touched by the halo.
        let dots = focusOverlayOnly ? layout.dots.dropFirst(max(0, end - 1)).prefix(3) : layout.dots[...]
        for dot in dots {
            let filled = dot.fillFraction > 0
            if urgent && end >= 0 && abs(end - dot.index) == 1 {
                context.setFillColor(ink(colors.urgentNeighborInk(filled: filled)))
            } else {
                context.setFillColor(filled ? ink(colors.ceramicInk(index: dot.index, endIndex: end)) : fog)
            }
            // The partial tail has only its actual area, with no full-size underprint.
            let diameter = 3.5 * scale * (filled ? sqrt(dot.fillFraction) : 1)
            context.fillEllipse(in: pilaCircle(d * dot.xNorm, d * dot.yNorm, diameter))
        }
        guard showsNumeral else { return }
        let stamp = layout.numeralLayout(dialDiameter: Double(d))
        func drawDots(_ dots: [PilaDotNumeralDot], color: Color) {
            context.setFillColor(ink(color))
            for dot in dots { context.fillEllipse(in: pilaCircle(dot.x, dot.y, dot.diameter)) }
        }
        drawDots(stamp.digitDots, color: colors.inkPrimary)
        drawDots(stamp.percentDots, color: colors.readableMetaInk)
    }
}

struct PilaCeramicDotBandView: View, Equatable {
    let fraction: Double
    var dotCount = 40

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fraction == rhs.fraction && lhs.dotCount == rhs.dotCount
    }
    @Environment(\.agyTheme) private var theme

    private var artworkKey: PilaArtworkKey {
        var digest = PilaGeometryDigest()
        digest.combine(fraction)
        digest.combine(dotCount)
        return PilaArtworkKey(kind: .band, digest: digest.value, theme: theme.cacheKey)
    }

    var body: some View {
        let colors = theme.pila
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: artworkKey, width: proxy.size.width, height: 8) { context, size in
                guard dotCount > 0 else { return }
                let step = max(0, size.width - 4) / CGFloat(max(1, dotCount - 1))
                let amount = min(1, max(0, fraction)) * Double(dotCount)
                let end = Int(ceil(amount)) - 1
                for i in 0..<dotCount {
                    let f = min(1, max(0, amount - Double(i)))
                    let x = dotCount == 1 ? size.width / 2 : 2 + CGFloat(i) * step
                    let color = f > 0 ? colors.ceramicInk(index: i, endIndex: end) : colors.ringBandTrack
                    let d = f > 0 ? 2.7 * sqrt(f) : 2.5
                    context.setFillColor(resolveCGColor(color, isDark: colors.isDark))
                    context.fillEllipse(in: pilaCircle(x, size.height / 2, d))
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}
