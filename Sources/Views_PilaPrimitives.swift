import AppKit
import QuartzCore
import SwiftUI

// MARK: - Paper and bridge tickets

enum PilaCardTone: Hashable {
    case warm, cool, elevated

    func fill(_ tokens: PilaSurfaceTokens) -> Color {
        switch self {
        case .warm: return tokens.cardWarm
        case .cool: return tokens.cardCool
        case .elevated: return tokens.cardElevated
        }
    }
}

struct PilaCard<Content: View>: View {
    var tone: PilaCardTone = .warm
    var cornerRadius: CGFloat = 13
    @ViewBuilder let content: () -> Content
    @Environment(\.agyTheme) private var theme

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.fill(theme.pila))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct PilaBridgeTicketShape: Shape {
    let splitOffset: CGFloat
    var metrics = PilaBridgeTicketMetrics()

    func path(in rect: CGRect) -> Path {
        let horizontal = metrics.axis == .horizontalSeam
        let w = horizontal ? rect.width : rect.height
        let h = horizontal ? rect.height : rect.width
        guard w > 0, h > 0, w.isFinite, h.isFinite else { return Path() }
        let gap = CGFloat(metrics.seamGap)
        let top = splitOffset - gap / 2, bottom = splitOffset + gap / 2
        let r = CGFloat(metrics.outerCornerRadius)
        let a = (w - metrics.bridgeLength) / 2, b = w - a
        guard top > 0, bottom < h, gap > 0, a > 0 else {
            return RoundedRectangle(cornerRadius: r, style: .continuous).path(in: rect)
        }
        let f = min(metrics.bridgeFilletRadius, gap / 2, max(0, a - r))
        var paper = Path()
        paper.addRoundedRect(in: CGRect(x: 0, y: 0, width: w, height: top),
                             cornerSize: CGSize(width: r, height: r), style: .continuous)
        paper.addRoundedRect(in: CGRect(x: 0, y: bottom, width: w, height: h - bottom),
                             cornerSize: CGSize(width: r, height: r), style: .continuous)
        // Each inner quarter arc is tangent to the pane and the solid central web.
        paper.move(to: CGPoint(x: b + f, y: top))
        paper.addArc(tangent1End: CGPoint(x: b, y: top), tangent2End: CGPoint(x: b, y: bottom), radius: f)
        paper.addLine(to: CGPoint(x: b, y: bottom - f))
        paper.addArc(tangent1End: CGPoint(x: b, y: bottom), tangent2End: CGPoint(x: b + f, y: bottom), radius: f)
        paper.addLine(to: CGPoint(x: a - f, y: bottom))
        paper.addArc(tangent1End: CGPoint(x: a, y: bottom), tangent2End: CGPoint(x: a, y: top), radius: f)
        paper.addLine(to: CGPoint(x: a, y: top + f))
        paper.addArc(tangent1End: CGPoint(x: a, y: top), tangent2End: CGPoint(x: a - f, y: top), radius: f)
        paper.closeSubpath()
        let transform = horizontal ? CGAffineTransform(translationX: rect.minX, y: rect.minY)
            : CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: rect.minX, ty: rect.minY)
        return paper.applying(transform)
    }
}

/// The parent supplies the ticket height. splitFraction locates the center of the cut.
struct PilaSplitTicketCard<Primary: View, Secondary: View>: View {
    var metrics = PilaBridgeTicketMetrics()
    var splitFraction: CGFloat = 0.5
    var tone: PilaCardTone = .warm
    var secondaryTone: PilaCardTone?
    @ViewBuilder let primary: () -> Primary
    @ViewBuilder let secondary: () -> Secondary
    @Environment(\.agyTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            let horizontal = metrics.axis == .horizontalSeam
            let size = proxy.size
            let depth = horizontal ? size.height : size.width
            let half = min(depth, metrics.seamGap) / 2
            let split = min(depth - half, max(half, depth * splitFraction))
            let first = max(0, split - half), last = max(0, depth - split - half)
            let colors = theme.pila
            let other = secondaryTone ?? tone
            let shape = PilaBridgeTicketShape(splitOffset: split, metrics: metrics)
            ZStack {
                if other == tone {
                    tone.fill(colors)
                } else {
                    LinearGradient(stops: [
                        .init(color: tone.fill(colors), location: first / max(1, depth)),
                        .init(color: other.fill(colors), location: (split + half) / max(1, depth))
                    ], startPoint: horizontal ? .top : .leading, endPoint: horizontal ? .bottom : .trailing)
                }
                if horizontal {
                    VStack(spacing: 2 * half) {
                        primary().frame(width: size.width, height: first).clipped()
                        secondary().frame(width: size.width, height: last).clipped()
                    }
                } else {
                    HStack(spacing: 2 * half) {
                        primary().frame(width: first, height: size.height).clipped()
                        secondary().frame(width: last, height: size.height).clipped()
                    }
                }
            }
            .clipShape(shape)
            .overlay {
                if first > 0, last > 0 {
                    let key = PilaPerforationKey(splitHalfPt: (split * 2).rounded(), metrics: metrics,
                                                 tone: tone, theme: theme.cacheKey)
                    CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height) { context, size in
                        let dots = PilaBridgeTicketGeometry.dotCenters(inWidth: size.width, height: size.height,
                            splitOffset: key.splitHalfPt / 2, metrics: metrics)
                        let ink = tone == .cool ? colors.perforationCool : colors.perforationWarm
                        context.setFillColor(resolveCGColor(colors.isDark ? colors.branchRail : ink, isDark: theme.isDark))
                        for dot in dots {
                            context.fillEllipse(in: pilaCircle(dot.x, dot.y, metrics.dotDiameter))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
    }
}

private struct PilaPerforationKey: Hashable {
    let splitHalfPt: CGFloat
    let metrics: PilaBridgeTicketMetrics
    let tone: PilaCardTone
    let theme: AGYTheme.CacheKey
}

private func pilaCircle(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat) -> CGRect {
    CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter)
}

// MARK: - GPU breathing and static artwork

struct PilaMotionGate: DynamicProperty {
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible
    @Environment(\.telemetryReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    func allows(_ active: Bool) -> Bool {
        TelemetryAnimationGate.shouldAnimate(active: active, panelVisible: panelVisible,
            reduceMotion: reduceMotion || accessibilityReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            staticRender: staticRender)
    }
}

struct PilaGlowDot: View {
    let color: Color
    var size: CGFloat = 14
    var breathing = false
    private var gate = PilaMotionGate()

    init(color: Color, size: CGFloat = 14, breathing: Bool = false) {
        self.color = color
        self.size = size
        self.breathing = breathing
    }

    fileprivate static let stops: [(location: CGFloat, alpha: Double)] = [(0, 0.96), (0.34, 0.72), (0.56, 0.36), (1, 0)]

    var body: some View {
        Group {
            if breathing && gate.allows(true) {
                PilaPulseLayer(color: color)
            } else {
                RadialGradient(stops: Self.stops.map { .init(color: color.opacity($0.alpha), location: $0.location) },
                               center: .center, startRadius: 0, endRadius: size / 2)
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PilaPulseLayer: NSViewRepresentable {
    let color: Color

    func makeNSView(context: Context) -> PilaGlowDotNSView {
        let view = PilaGlowDotNSView(frame: .zero)
        view.configure(color: color)
        return view
    }

    func updateNSView(_ view: PilaGlowDotNSView, context: Context) {
        view.configure(color: color)
    }

    static func dismantleNSView(_ view: PilaGlowDotNSView, coordinator: ()) {
        view.stopAllAnimations()
    }
}

final class PilaGlowDotNSView: NSView {
    private let gradient = CAGradientLayer()
    private var appliedInk: CGColor?
    private var appliedBounds: CGRect?
    private var appliedScale: CGFloat?
    var activeAnimationCount: Int { gradient.animationKeys()?.count ?? 0 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        gradient.actions = Dictionary(uniqueKeysWithValues:
            ["bounds", "position", "colors", "locations", "type", "startPoint", "endPoint", "cornerRadius",
             "contentsScale", "onOrderIn", "onOrderOut"].map { ($0, NSNull() as CAAction) })
        layer?.addSublayer(gradient)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(color: Color) {
        let ink = NSColor(color)
        let cgColor = ink.cgColor
        if appliedInk != cgColor {
            appliedInk = cgColor
            gradient.type = .radial
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            gradient.locations = PilaGlowDot.stops.map { NSNumber(value: Double($0.location)) }
            gradient.colors = PilaGlowDot.stops.map { ink.withAlphaComponent($0.alpha).cgColor }
        }
        syncGeometry()
        updateAnimations()
    }

    override func layout() {
        super.layout()
        syncGeometry()
        updateAnimations()
    }

    private func syncGeometry() {
        let scale = window?.backingScaleFactor ?? 2
        if appliedBounds != bounds {
            appliedBounds = bounds
            gradient.frame = bounds
        }
        if appliedScale != scale {
            appliedScale = scale
            gradient.contentsScale = scale
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncGeometry()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        stopAllAnimations()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(updateAnimations),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        syncGeometry()
        updateAnimations()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopAllAnimations()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateAnimations()
    }

    override func removeFromSuperview() {
        stopAllAnimations()
        super.removeFromSuperview()
    }

    func stopAllAnimations() {
        gradient.removeAllAnimations()
    }

    @objc private func updateAnimations() {
        guard let window, window.isVisible, window.occlusionState.contains(.visible),
              !isHiddenOrHasHiddenAncestor, !bounds.isEmpty, gradient.colors != nil else {
            stopAllAnimations()
            return
        }
        guard gradient.animation(forKey: "opacity") == nil else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.52
        pulse.duration = 1.1
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Synchronize paired Path lights even if their views were attached separately.
        let now = CACurrentMediaTime()
        pulse.beginTime = gradient.convertTime(now - now.truncatingRemainder(dividingBy: 2 * pulse.duration), from: nil)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        pulse.isRemovedOnCompletion = false
        gradient.add(pulse, forKey: "opacity")
    }
}

struct PilaCrosshairMatrix: View {
    var color: Color?
    var breathing = false
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            for row in -1...1 {
                for col in -1...1 where col != 0 || row != 0 {
                    let x = CGFloat(19 + 14 * col), y = CGFloat(19 + 14 * row)
                    path.move(to: CGPoint(x: x - 3.2, y: y))
                    path.addLine(to: CGPoint(x: x + 3.2, y: y))
                    path.move(to: CGPoint(x: x, y: y - 3.2))
                    path.addLine(to: CGPoint(x: x, y: y + 3.2))
                }
            }
            context.stroke(path, with: .color(theme.pila.inkSecondary), lineWidth: 0.9)
        }
        .frame(width: 38, height: 38)
        .overlay {
            if let color { PilaGlowDot(color: color, breathing: breathing) }
        }
        .accessibilityHidden(true)
    }
}

struct PilaDotMatrixGlyph: View {
    let kind: PilaDotGlyphKind
    var size: CGFloat = 18.5
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let key = TelemetryArtKey("pila.glyph", strings: [kind.rawValue], theme: theme.cacheKey)
        CachedCGTelemetryArtwork(key: key, width: size, height: size) { context, size in
            let base = resolveCGColor(theme.pila.decorativeInk.opacity(0.45), isDark: theme.isDark)
            let ink = resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark)
            context.scaleBy(x: size.width / 18.5, y: size.height / 18.5)
            for (row, line) in PilaDotGlyphCatalog.grid(for: kind).enumerated() {
                for (col, active) in line.enumerated() {
                    let x = 9.25 + CGFloat(col - 4) * 2.1
                    let y = 9.25 + CGFloat(row - 4) * 2.1
                    context.setFillColor(base)
                    context.fillEllipse(in: pilaCircle(x, y, 0.9))
                    if active {
                        context.setFillColor(ink)
                        context.fillEllipse(in: pilaCircle(x, y, 1.75))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct PilaDotStampText: View {
    let text: String
    var accessibilityText: String?
    var height: CGFloat = 15
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let layout = PilaDotStampFont.glyphPoints(for: text)
        let pitch = height / 7
        let width = CGFloat(layout.width) * pitch + CGFloat(layout.width / 6) * (2.5 - pitch)
        Canvas { context, _ in
            var dots = Path()
            for point in layout.points {
                let x = (CGFloat(point.col) + 0.5) * pitch + CGFloat(point.col / 6) * (2.5 - pitch)
                let y = (CGFloat(point.row) + 0.5) * pitch
                dots.addEllipse(in: pilaCircle(x, y, pitch * 0.68))
            }
            context.fill(dots, with: .color(theme.pila.inkSecondary))
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText ?? text))
    }
}

struct PilaSlashTrack: View {
    var progress: Double = 0
    var showsMarker = false
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let permille = pilaPermille(progress)
        let key = TelemetryArtKey("pila.slash", ints: [permille, showsMarker ? 1 : 0], theme: theme.cacheKey)
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: key, width: proxy.size.width, height: 7) { context, size in
                let boundary = size.width * CGFloat(permille) / 1000
                let dx = size.height / tan(62 * CGFloat.pi / 180)
                let count = Int(size.width / 5)
                let inset = (size.width - CGFloat(count) * 5) / 2 + 2.5
                let marker = showsMarker && permille > 0 && count > 0
                    ? min(count - 1, max(0, Int(((boundary - inset) / 5).rounded()))) : nil
                let filled = CGMutablePath(), unfilled = CGMutablePath()
                for i in 0..<count where i != marker {
                    let x = inset + CGFloat(i) * 5
                    let path = x < boundary ? filled : unfilled
                    path.move(to: CGPoint(x: x - dx / 2, y: size.height))
                    path.addLine(to: CGPoint(x: x + dx / 2, y: 0))
                }
                context.setLineWidth(0.9)
                context.setStrokeColor(resolveCGColor(theme.pila.decorativeInk, isDark: theme.isDark))
                context.addPath(unfilled)
                context.strokePath()
                context.setStrokeColor(resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark))
                context.addPath(filled)
                context.strokePath()
                if let marker {
                    let x = inset + CGFloat(marker) * 5
                    context.setLineWidth(2)
                    context.move(to: CGPoint(x: x - dx / 2, y: size.height))
                    context.addLine(to: CGPoint(x: x + dx / 2, y: 0))
                    context.strokePath()
                }
            }
        }
        .frame(height: 7)
    }
}

private func pilaPermille(_ fraction: Double) -> Int {
    fraction.isFinite ? Int((min(1, max(0, fraction)) * 1000).rounded()) : 0
}

struct PilaOvalBadge: View {
    let text: String
    var tone: PilaCardTone = .warm
    var accent: Color?
    var alert: AlertPillKind?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let style = alert.map(theme.alertPillStyle)
        let hairline = tone == .cool ? theme.pila.hairlineCool : theme.pila.hairlineWarm
        Text(verbatim: text.uppercased())
            .font(.system(size: 7.5, weight: .medium, design: .monospaced))
            .tracking(0.4)
            .lineLimit(1)
            .foregroundStyle(style?.fg ?? accent ?? theme.pila.inkSecondary)
            .padding(.horizontal, 5)
            .frame(height: 13)
            .background(Capsule().fill(style?.bg ?? .clear))
            .overlay(Capsule().strokeBorder(style == nil ? accent ?? hairline : .clear, lineWidth: 0.75))
    }
}

// MARK: - Shared state surfaces

struct PilaStateCard: View {
    var glyph: PilaDotGlyphKind = .directory
    let title: String
    var description: String?
    var onRetry: (() -> Void)?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender

    var body: some View {
        PilaCard(tone: .cool) {
            HStack(spacing: 12) {
                PilaDotMatrixGlyph(kind: glyph)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(theme.pila.inkPrimary)
                    if let description {
                        Text(description).font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(theme.pila.readableMetaInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let onRetry {
                    Button(action: onRetry) {
                        Text(loc("retry")).font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.pila.inkSecondary)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(theme.pila.cardElevated, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(!staticRender)
                }
            }
            .padding(16)
        }
    }
}

struct PilaSkeletonCard: View {
    var title: String? = nil
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaCard(tone: .cool) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PilaDotMatrixGlyph(kind: .hourglass)
                    Text(title ?? loc("pilaLoading")).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.pila.inkPrimary)
                }
                ForEach([CGFloat(0.87), 0.65, 0.74], id: \.self) { fraction in
                    GeometryReader { proxy in
                        Capsule().fill(theme.pila.hairlineCool)
                            .frame(width: proxy.size.width * fraction, height: 6)
                    }
                    .frame(height: 6)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Calendar barcode

struct PilaPillBarcodeView: View {
    let bars: [PilaBarcodeBar]
    var focusedDayKey: String?
    var onHoverDay: ((String?) -> Void)?
    var onSelectDay: ((String) -> Void)?
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @State private var hoveredDay: String?

    private let geometryDigest: UInt64

    init(bars: [PilaBarcodeBar], focusedDayKey: String? = nil,
         onHoverDay: ((String?) -> Void)? = nil, onSelectDay: ((String) -> Void)? = nil) {
        self.bars = bars
        self.focusedDayKey = focusedDayKey
        self.onHoverDay = onHoverDay
        self.onSelectDay = onSelectDay
        var digest = PilaGeometryDigest()
        digest.combine(bars.last?.hitMaxX ?? 0)
        for bar in bars {
            digest.combine(bar.x)
            digest.combine(bar.width)
            digest.combine(bar.alpha)
            digest.combine(bar.isToday)
            digest.combine(bar.isFuture)
        }
        geometryDigest = digest.value
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let width = bars.last?.hitMaxX ?? 0
            let scale = width > 0 ? size.width / width : 1
            let focused = bars.first { $0.dayKey == (staticRender ? focusedDayKey : hoveredDay ?? focusedDayKey) }
            let key = PilaArtworkKey(kind: .barcode, digest: geometryDigest, theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height) { context, size in
                let ink = resolveCGColor(theme.pila.barcodeFill, isDark: theme.isDark)
                let marker = resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark)
                for bar in bars {
                    context.setFillColor(cgColorWithAlphaScale(ink, bar.alpha))
                    context.addPath(capsule(bar, height: size.height, scale: scale))
                    context.fillPath()
                    if bar.isToday {
                        context.setFillColor(marker)
                        context.fillEllipse(in: pilaCircle((bar.x + bar.width / 2) * scale, size.height - 1, 2))
                    }
                }
            }
            .opacity(focused == nil ? 1 : theme.isDark ? 0.32 : 0.35)
            .overlay {
                if let focused {
                    Canvas { context, size in
                        let ink = GraphicsContext.Shading.color(theme.pila.inkPrimary)
                        context.fill(Path(capsule(focused, height: size.height, scale: scale)), with: ink)
                        if focused.isToday {
                            let x = (focused.x + focused.width / 2) * scale
                            context.fill(Path(ellipseIn: pilaCircle(x, size.height - 1, 2)), with: ink)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard !staticRender else { return }
                if case .active(let point) = phase {
                    updateHover(PilaBarcodeLayout.hitTest(x: point.x / scale, bars: bars)?.dayKey)
                } else {
                    updateHover(nil)
                }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                guard !staticRender, let bar = PilaBarcodeLayout.hitTest(x: point.x / scale, bars: bars) else { return }
                onSelectDay?(bar.dayKey)
            }
            .allowsHitTesting(!staticRender)
            .onDisappear { if !staticRender { updateHover(nil) } }
        }
    }

    private func updateHover(_ key: String?) {
        guard key != hoveredDay else { return }
        hoveredDay = key
        onHoverDay?(key)
    }

    private func capsule(_ bar: PilaBarcodeBar, height: CGFloat, scale: CGFloat) -> CGPath {
        let baseline = max(0, height - 4)
        let h = bar.isFuture ? min(1.5, baseline) : baseline
        let rect = CGRect(x: bar.x * scale, y: baseline - h, width: bar.width * scale, height: h)
        let radius = min(h, rect.width) / 2
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

/// Decorative sixteen-pill rhythm, never used as a substitute for a measured month.
struct PilaLedgerBarcode: View {
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Canvas { context, size in
            let widths: [CGFloat] = [8, 12, 12, 7, 12, 12, 11, 8, 15, 12, 17, 8, 8, 12, 17, 12]
            let starts: [CGFloat] = [0, 17, 34, 52, 69, 85, 107, 123, 140, 165, 186, 211, 224, 241, 258, 283]
            for (start, width) in zip(starts, widths) {
                let rect = CGRect(x: size.width * start / 295, y: 0, width: size.width * width / 295, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: rect.width / 2), with: .color(theme.pila.barcodeFill))
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

// MARK: - Halftone fields

/// A week may bind multiple hour cells to one day. Missing coordinates are padding.
struct PilaCalendarField: Hashable {
    struct Cell: Hashable {
        let col, row: Int
        let dayKey: String
        let intensity: Double
        var isToday = false
    }

    let columns, rows: Int
    let cells: [Cell]
    let trail: [PilaGridCoord]
    let geometryDigest: UInt64
    private let indices: [PilaGridCoord: Int]

    func hash(into hasher: inout Hasher) {
        hasher.combine(geometryDigest)
    }

    init(columns: Int, rows: Int, cells: [Cell], trail: [PilaGridCoord] = []) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        self.cells = cells
        self.trail = trail
        var lookup = [PilaGridCoord: Int]()
        var digest = PilaGeometryDigest()
        digest.combine(self.columns)
        digest.combine(self.rows)
        digest.combine(cells.count)
        for (index, cell) in cells.enumerated() {
            lookup[.init(col: cell.col, row: cell.row)] = index
            digest.combine(cell.col)
            digest.combine(cell.row)
            digest.combine(cell.intensity)
            digest.combine(cell.isToday)
        }
        for point in trail {
            digest.combine(point.col)
            digest.combine(point.row)
        }
        geometryDigest = digest.value
        indices = lookup
    }

    init(year: PilaYearHalftoneField) {
        self.init(columns: year.columnCount, rows: year.rowCount, cells: year.cells.compactMap { cell in
            guard cell.isInYear, let key = cell.dayKey else { return nil }
            return Cell(col: cell.col, row: cell.row, dayKey: key, intensity: cell.normalizedIntensity, isToday: cell.isToday)
        }, trail: year.peakPathPoints)
    }

    func cell(at point: CGPoint, size: CGSize) -> Cell? {
        guard CGRect(origin: .zero, size: size).contains(point) else { return nil }
        let col = Int(point.x / size.width * CGFloat(columns))
        let row = Int(point.y / size.height * CGFloat(rows))
        return indices[.init(col: col, row: row)].map { cells[$0] }
    }

    func center(col: Int, row: Int, size: CGSize) -> CGPoint {
        CGPoint(x: size.width * (CGFloat(col) + 0.5) / CGFloat(columns),
                y: size.height * (CGFloat(row) + 0.5) / CGFloat(rows))
    }

    func pitch(in size: CGSize) -> CGFloat {
        min(size.width / CGFloat(columns), size.height / CGFloat(rows))
    }
}

struct PilaHalftoneFieldView: View {
    enum Field: Hashable {
        case live(PilaLivePathLayout)
        case calendar(PilaCalendarField)
    }

    let field: Field
    var cornerRadius: CGFloat = 13
    var onHoverDay: ((String?) -> Void)?
    var onSelectDay: ((String) -> Void)?
    var onHoverRow: ((LiveRowKey?) -> Void)?
    var onSelectRow: ((LiveRowKey) -> Void)?
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @State private var hovered: Target?

    private enum Target: Equatable {
        case row(LiveRowKey)
        case day(PilaCalendarField.Cell)
    }

    private var artworkKey: PilaArtworkKey {
        switch field {
        case .calendar(let grid):
            return .init(kind: .calendar, digest: grid.geometryDigest, theme: theme.cacheKey)
        case .live(let layout):
            // Legacy path has at most five anchors. Titles and hover never affect this bitmap.
            var digest = PilaGeometryDigest()
            for node in layout.visibleNodes {
                digest.combine(node.xNorm)
                digest.combine(node.yNorm)
                digest.combine(node.isPrimaryAccent)
            }
            return .init(kind: .live, digest: digest.value, theme: theme.cacheKey)
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            CachedCGTelemetryArtwork(key: artworkKey, width: size.width, height: size.height, draw: draw)
                .overlay {
                    if case .live(let layout) = field,
                       let node = layout.visibleNodes.first(where: \.isPrimaryAccent) {
                        PilaGlowDot(color: node.statusTone.glow(theme.pila), size: 12, breathing: node.statusTone.breathes)
                            .position(x: node.xNorm * size.width, y: node.yNorm * size.height)
                    }
                }
                .overlay {
                    if !staticRender, let hovered {
                        hoverRing(hovered, size: size)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onContinuousHover { phase in
                    guard !staticRender else { return }
                    if case .active(let point) = phase {
                        updateHover(target(at: point, size: size))
                    } else {
                        updateHover(nil)
                    }
                }
                .onTapGesture(coordinateSpace: .local) { point in
                    guard !staticRender else { return }
                    switch target(at: point, size: size) {
                    case .day(let cell): onSelectDay?(cell.dayKey)
                    case .row(let key): onSelectRow?(key)
                    case nil: break
                    }
                }
                .allowsHitTesting(!staticRender)
                .onDisappear { if !staticRender { updateHover(nil) } }
        }
    }

    private func target(at point: CGPoint, size: CGSize) -> Target? {
        switch field {
        case .calendar(let calendar):
            return calendar.cell(at: point, size: size).map(Target.day)
        case .live(let layout):
            func distance(_ node: PilaLivePathNode) -> CGFloat {
                hypot(point.x - node.xNorm * size.width, point.y - node.yNorm * size.height)
            }
            guard let node = layout.visibleNodes.min(by: { distance($0) < distance($1) }),
                  distance(node) <= 10 else { return nil }
            return .row(node.rowKey)
        }
    }

    private func updateHover(_ target: Target?) {
        guard hovered != target else { return }
        hovered = target
        switch target {
        case .day(let cell): onHoverDay?(cell.dayKey)
        case .row(let key): onHoverRow?(key)
        case nil:
            onHoverRow?(nil)
            onHoverDay?(nil)
        }
    }

    @ViewBuilder private func hoverRing(_ target: Target, size: CGSize) -> some View {
        let ring = Circle().strokeBorder(theme.pila.inkSecondary, lineWidth: 0.9)
        switch (field, target) {
        case (.live(let layout), .row(let key)):
            if let node = layout.visibleNodes.first(where: { $0.rowKey == key }) {
                ring.frame(width: 14, height: 14).position(x: node.xNorm * size.width, y: node.yNorm * size.height)
            }
        case (.calendar(let grid), .day(let cell)):
            let pitch = grid.pitch(in: size)
            ring.frame(width: pitch, height: pitch).position(grid.center(col: cell.col, row: cell.row, size: size))
        default: EmptyView()
        }
    }

    private func draw(_ context: CGContext, size: CGSize) {
        let colors = theme.pila
        let sparse = resolveCGColor(colors.halftoneSparse, isDark: theme.isDark)
        let dense = resolveCGColor(colors.halftoneDense, isDark: theme.isDark)
        // Keep a graphite center against the light path ring in both appearances.
        let nodeInk = resolveCGColor(theme.isDark ? colors.cardCool : colors.inkPrimary, isDark: theme.isDark)
        let ink = resolveCGColor(colors.inkPrimary, isDark: theme.isDark)
        let stroke = resolveCGColor(colors.pathStroke, isDark: theme.isDark)

        func dot(_ point: CGPoint, _ diameter: CGFloat, _ color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: pilaCircle(point.x, point.y, diameter))
        }

        func route(_ points: [CGPoint], width: CGFloat) {
            guard points.count > 1 else { return }
            context.setLineCap(.round)
            context.setLineJoin(.round)
            let edge = theme.isDark ? Color.black : Color(rgb: 0x8F959E)
            context.setStrokeColor(resolveCGColor(edge.opacity(0.18), isDark: theme.isDark))
            context.setLineWidth(width + 1)
            context.addLines(between: points)
            context.strokePath()
            context.setStrokeColor(stroke)
            context.setLineWidth(width)
            context.addLines(between: points)
            context.strokePath()
        }

        switch field {
        case .live(let path):
            let cols = max(2, Int((size.width / 5.5).rounded()) + 1)
            let rows = max(2, Int((size.height / 5.5).rounded()) + 1)
            for sample in path.halftoneGrid(cols: cols, rows: rows) {
                let center = CGPoint(x: size.width * sample.xNorm, y: size.height * sample.yNorm)
                dot(center, sample.radiusNorm * 11, sample.density > 0.18 ? dense : sparse)
            }
            let points = path.visibleNodes.map { CGPoint(x: $0.xNorm * size.width, y: $0.yNorm * size.height) }
            route(points, width: 3.2)
            for (point, node) in zip(points, path.visibleNodes) {
                dot(point, 10, stroke)
                if !node.isPrimaryAccent { dot(point, 3.2, nodeInk) }
            }
        case .calendar(let grid):
            let pitch = grid.pitch(in: size)
            for cell in grid.cells {
                let p = grid.center(col: cell.col, row: cell.row, size: size)
                let level = cell.intensity.isFinite ? max(0, min(1, cell.intensity)) : 0
                let diameter = min(pitch, 10) * (0.22 + 0.64 * sqrt(level))
                dot(p, diameter, cell.isToday ? ink : level > 0 ? dense : sparse)
            }
            let points = grid.trail.map { grid.center(col: $0.col, row: $0.row, size: size) }
            route(points, width: 2.4)
            for point in points {
                dot(point, min(7, pitch), stroke)
                dot(point, min(3, pitch * 0.45), nodeInk)
            }
        }
    }
}

// MARK: - Motion and local interaction

enum PilaMotion {
    static let microContact: Animation = .spring(response: 0.287, dampingFraction: 0.62)
    static let surfaceMove: Animation = .spring(response: 0.20, dampingFraction: 0.90)
    static let dataSettle: Animation = .easeOut(duration: 0.16)

    static func gated(_ animation: Animation, gate: PilaMotionGate, active: Bool = true) -> Animation? {
        gate.allows(active) ? animation : nil
    }
}

struct PilaSegmentedTrack<Option: Hashable, Label: View>: View {
    let options: [Option]
    let selection: Option
    var tone: PilaCardTone = .warm
    var compact = false
    var disabledOptions: Set<Option> = []
    var locked = false
    let onSelect: (Option) -> Void
    @ViewBuilder let label: (Option, Bool) -> Label

    @Namespace private var ns
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    private var gate = PilaMotionGate()

    init(options: [Option], selection: Option, tone: PilaCardTone = .warm, compact: Bool = false,
         disabledOptions: Set<Option> = [], locked: Bool = false, onSelect: @escaping (Option) -> Void,
         @ViewBuilder label: @escaping (Option, Bool) -> Label) {
        self.options = options
        self.selection = selection
        self.tone = tone
        self.compact = compact
        self.disabledOptions = disabledOptions
        self.locked = locked
        self.onSelect = onSelect
        self.label = label
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                let item = label(option, selected)
                    .foregroundStyle(selected ? theme.pila.inkPrimary : (locked ? theme.pila.readableMetaInk : theme.pila.inkSecondary))
                    .frame(maxWidth: .infinity, minHeight: compact ? 18 : 24)
                    .contentShape(Capsule())
                    .background {
                        if selected {
                            Capsule().fill(theme.isDark ? theme.pila.cardElevated : theme.pila.canvas)
                                .matchedGeometryEffect(id: "pila.segment.pill", in: ns)
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                if staticRender || locked {
                    item
                } else {
                    Button {
                        if !selected { onSelect(option) }
                    } label: { item }
                    .buttonStyle(.plain)
                    .disabled(disabledOptions.contains(option))
                }
            }
        }
        .padding(2)
        .background(theme.isDark && tone == .elevated ? theme.pila.cardWarm : tone.fill(theme.pila), in: Capsule())
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: gate), value: selection)
        .allowsHitTesting(!staticRender)
    }
}

@MainActor final class PilaChartHoverChannel<Target: Equatable>: ObservableObject {
    @Published private(set) var target: Target?

    func update(_ next: Target?) {
        guard next != target else { return }
        target = next
    }

    func clear() { update(nil) }
}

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

struct PilaProportionalDotScale: View, Equatable {
    let fraction: Double
    var dotCount = 20
    var activeDiameter: CGFloat = 3.2
    var emptyDiameter: CGFloat = 1.6
    var width: CGFloat = 90
    var height: CGFloat = 8
    @Environment(\.agyTheme) private var theme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fraction == rhs.fraction && lhs.dotCount == rhs.dotCount &&
        lhs.activeDiameter == rhs.activeDiameter && lhs.emptyDiameter == rhs.emptyDiameter &&
        lhs.width == rhs.width && lhs.height == rhs.height
    }

    var body: some View {
        let colors = theme.pila
        Canvas { context, size in
            guard dotCount > 0 else { return }
            let step = size.width / CGFloat(dotCount)
            let amount = min(1, max(0, fraction)) * Double(dotCount)
            for j in 0..<dotCount {
                let weight = min(1, max(0, amount - Double(j)))
                let x = step * (CGFloat(j) + 0.5)
                let d = weight > 0 ? activeDiameter * sqrt(weight) : emptyDiameter
                context.fill(Path(ellipseIn: pilaCircle(x, size.height / 2, d)),
                             with: .color(weight > 0 ? colors.dotScaleActive : colors.dotScaleEmpty))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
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

struct PilaWaitPaperChip: View {
    let text: String
    @Environment(\.agyTheme) private var theme

    var body: some View {
        monoText(text, 8.5, weight: .semibold, color: theme.pila.waitChipFg, tabular: true)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(theme.pila.waitChipBg, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.pila.waitChipBorder, lineWidth: 0.55))
    }
}

struct PilaCompactArcRowView: View {
    enum Direction { case remaining, spent }
    let label: String
    let value: String
    /// Supply the actual quantity named by direction (spent / limit for extra usage).
    let fraction: Double
    var direction: Direction = .remaining
    var expectedFraction: Double?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let amount = pilaPermille(fraction)
        let tick = expectedFraction.flatMap { $0.isFinite ? pilaPermille($0) : nil } ?? -1
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: label).font(.system(size: 11, weight: .medium))
                Spacer(minLength: 4)
                Text(verbatim: value).font(.system(size: 14, weight: .medium)).monospacedDigit()
            }
            .foregroundStyle(theme.pila.inkPrimary)
            PilaArcArtwork(amount: amount, direction: direction, themeKey: theme.cacheKey)
                .equatable()
                .overlay {
                    if tick >= 0 {
                        GeometryReader { proxy in
                            theme.pila.inkPrimary.frame(width: 1)
                                .offset(x: (proxy.size.width - 1) * CGFloat(tick) / 1000)
                        }
                        .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .frame(height: 10)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PilaArcArtwork: View, Equatable {
    let amount: Int
    let direction: PilaCompactArcRowView.Direction
    let themeKey: AGYTheme.CacheKey
    @Environment(\.agyTheme) private var theme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.amount == rhs.amount && lhs.direction == rhs.direction && lhs.themeKey == rhs.themeKey
    }

    var body: some View {
        let key = TelemetryArtKey("pila.compactArc", ints: [amount, direction == .spent ? 1 : 0], theme: themeKey)
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: key, width: proxy.size.width, height: 10) { context, size in
                let rect = CGRect(x: 0, y: 3, width: size.width, height: 4)
                context.setFillColor(resolveCGColor(theme.pila.decorativeInk.opacity(0.28), isDark: theme.isDark))
                context.addPath(pilaCapsule(rect))
                context.fillPath()
                let ink = direction == .spent ? theme.pila.inkSecondary : theme.pila.inkPrimary
                if amount > 0 {
                    context.setFillColor(resolveCGColor(ink, isDark: theme.isDark))
                    context.addPath(pilaCapsule(CGRect(x: 0, y: 3, width: size.width * CGFloat(amount) / 1000, height: 4)))
                    context.fillPath()
                }
            }
        }
    }
}

// MARK: - Fixed-scale usage columns

struct PilaDailyColumnChartView: View {
    let layout: PilaDailyColumnLayout
    var cliffDayKeys: Set<String> = []
    var showsPeak = true
    var showsHoverReadout = true
    var allowsZeroSelection = false
    var formatValue: (Double) -> String = formatCost
    var onSelectDay: ((String) -> Void)?
    var hoverChannel: PilaChartHoverChannel<String>?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let height = max(0, size.height - 16)
            VStack(spacing: 0) {
                ZStack(alignment: .trailing) {
                    if showsPeak, let peak = layout.peakColumn {
                        Text(verbatim: String(format: loc("pilaPeakShortFmt"), peak.dayOfMonth, formatValue(peak.value)))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(theme.pila.inkSecondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16, alignment: .trailing)
                CachedCGTelemetryArtwork(key: PilaArtworkKey(kind: .daily, digest: layout.geometryDigest,
                    theme: theme.cacheKey), width: size.width, height: height, draw: draw)
                    .opacity(layout.hasFocusedOverlay ? 0.25 : 1)
                    .overlay {
                        if layout.hasFocusedOverlay && layout.availableWidth > 0 {
                            Canvas { context, size in
                                let baseline = max(0, size.height - 8)
                                let scale = size.width / layout.availableWidth
                                for column in layout.columns where column.focusedHeightFraction > 0 {
                                    let height = baseline * column.focusedHeightFraction
                                    let rect = CGRect(x: column.x * scale, y: baseline - height,
                                                      width: column.width * scale, height: height)
                                    context.fill(Path(pilaCapsule(rect)), with: .color(theme.pila.inkPrimary))
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        // Reference marks retain their contrast while the total bars recede.
                        Canvas { context, size in
                            guard layout.availableWidth > 0 else { return }
                            let baseline = max(0, size.height - 8)
                            if let today = layout.columns.first(where: { $0.isToday && $0.state != .future }) {
                                let x = (today.x + today.width / 2) * size.width / layout.availableWidth
                                context.fill(Path(ellipseIn: pilaCircle(x, baseline + 4, 2)), with: .color(theme.pila.inkPrimary))
                            }
                            if layout.activeAverageFraction > 0 {
                                let y = baseline * (1 - layout.activeAverageFraction)
                                var line = Path()
                                line.move(to: CGPoint(x: 0, y: y))
                                line.addLine(to: CGPoint(x: size.width, y: y))
                                context.stroke(line, with: .color(theme.pila.readableMetaInk.opacity(0.65)),
                                               style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottomLeading) {
                        ForEach(layout.columns.filter { $0.state == .value && cliffDayKeys.contains($0.dayKey) },
                                id: \.dayKey) { column in
                            Capsule().fill(theme.pila.signalTextAmber).frame(width: 2, height: 4)
                                .offset(x: (column.x + column.width / 2) * size.width / layout.availableWidth - 1
                                    + (column.isToday ? 3.5 : 0))
                        }
                    }
            }
            if !staticRender && visible {
                PilaDailyColumnInteraction(layout: layout, size: size, formatValue: formatValue,
                                           onSelectDay: onSelectDay, external: hoverChannel,
                                           showsHoverReadout: showsHoverReadout, allowsZeroSelection: allowsZeroSelection)
                    .id(layout.geometryDigest)
            }
        }
    }

    private func draw(_ context: CGContext, size: CGSize) {
        guard layout.availableWidth > 0 else { return }
        let scale = size.width / layout.availableWidth
        let baseline = max(0, size.height - 8)
        let ink = resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark)
        let meta = resolveCGColor(theme.pila.readableMetaInk, isDark: theme.isDark)
        context.setStrokeColor(meta)
        context.setLineWidth(1)
        for column in layout.columns where column.state != .future {
            let x = column.x * scale, width = column.width * scale
            let center = x + width / 2
            switch column.state {
            case .value:
                let height = baseline * column.heightFraction
                let rect = CGRect(x: x, y: baseline - height, width: width, height: height)
                context.setFillColor(ink)
                context.addPath(pilaCapsule(rect))
                context.fillPath()
                // Cut a short fade into the ink without assuming a paper tone.
                context.saveGState()
                context.addPath(pilaCapsule(rect))
                context.clip()
                context.setBlendMode(.destinationOut)
                for row in 0..<4 {
                    context.setFillColor(cgColorWithAlphaScale(ink, 0.42 - 0.09 * Double(row)))
                    for dx in stride(from: 1.5, to: width, by: 3) {
                        context.fillEllipse(in: pilaCircle(x + dx, baseline - 2 - CGFloat(row) * 3, 1.2))
                    }
                }
                context.restoreGState()
            case .zero:
                context.setFillColor(meta)
                context.fillEllipse(in: pilaCircle(center, baseline, 2))
            case .missing:
                context.strokeEllipse(in: pilaCircle(center, baseline, 3.5))
            case .future: break
            }
        }
    }
}

private struct PilaDailyColumnInteraction: View {
    let layout: PilaDailyColumnLayout
    let size: CGSize
    let formatValue: (Double) -> String
    let onSelectDay: ((String) -> Void)?
    let external: PilaChartHoverChannel<String>?
    let showsHoverReadout, allowsZeroSelection: Bool
    @StateObject private var hover = PilaChartHoverChannel<String>()
    @Environment(\.agyTheme) private var theme

    private func hit(_ point: CGPoint) -> PilaDailyColumn? {
        guard size.width > 0, point.y >= 16,
              let column = layout.hitTest(x: point.x * layout.availableWidth / size.width),
              column.state != .future else { return nil }
        return column
    }

    private func update(_ key: String?) {
        guard key != hover.target else { return }
        hover.update(key)
        external?.update(key)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let key = hover.target, let column = layout.column(dayKey: key) {
                let scale = size.width / layout.availableWidth
                if showsHoverReadout {
                    let value = column.state == .missing ? "—" : formatValue(column.value)
                    Text(verbatim: "\(key)  \(value)").font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(theme.pila.inkSecondary).frame(height: 16)
                }
                RoundedRectangle(cornerRadius: 5).fill(theme.pila.inkPrimary.opacity(0.08))
                    .frame(width: (column.hitMaxX - column.hitMinX) * scale, height: max(0, size.height - 16))
                    .offset(x: column.hitMinX * scale, y: 16)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let point) = phase { update(hit(point)?.dayKey) }
            else { update(nil) }
        }
        .onTapGesture(coordinateSpace: .local) { point in
            if let column = hit(point), column.state == .value || (allowsZeroSelection && column.state == .zero) {
                onSelectDay?(column.dayKey)
            }
        }
        .onDisappear { update(nil) }
    }
}

// MARK: - Token matrix

enum PilaTokenMatrixHoverTarget: Equatable {
    case row(Int)
    case column(Int)
    case cell(row: Int, col: Int)
}

private struct PilaMatrixMetrics {
    let width: CGFloat
    let count: Int
    let rowHeight: CGFloat = 28
    let header: CGFloat = 20
    let footer: CGFloat = 32
    var labelWidth: CGFloat { width * 0.25 }
    var totalWidth: CGFloat { width * 0.14 }
    var pitch: CGFloat { (width - labelWidth - totalWidth) / 4 }
    var height: CGFloat { rowHeight * CGFloat(count) }
    var maxRadius: CGFloat { min(rowHeight, pitch) * 0.41 }

    func hit(_ point: CGPoint) -> PilaTokenMatrixHoverTarget? {
        guard width > 0, CGRect(x: 0, y: 0, width: width, height: header + height + footer).contains(point) else { return nil }
        let inRows = point.y >= header && point.y < header + height
        let row = Int((point.y - header) / rowHeight)
        guard point.x >= labelWidth, point.x < width - totalWidth else { return inRows ? .row(row) : nil }
        let col = min(3, Int((point.x - labelWidth) / pitch))
        return inRows ? .cell(row: row, col: col) : .column(col)
    }

    func highlight(_ target: PilaTokenMatrixHoverTarget) -> CGRect {
        switch target {
        case .row(let row):
            return CGRect(x: 0, y: header + CGFloat(row) * rowHeight, width: width, height: rowHeight)
        case .column(let col):
            return CGRect(x: labelWidth + CGFloat(col) * pitch, y: 0, width: pitch, height: header + height + footer)
        case .cell(let row, let col):
            return CGRect(x: labelWidth + CGFloat(col) * pitch, y: header + CGFloat(row) * rowHeight,
                          width: pitch, height: rowHeight)
        }
    }
}

struct PilaTokenMatrixView: View {
    let layout: PilaTokenMatrixLayout
    let focusedModelId: String?
    @Environment(\.localizer) private var loc
    var hoverChannel: PilaChartHoverChannel<PilaTokenMatrixHoverTarget>?
    var onSelect: ((PilaTokenMatrixHoverTarget) -> Void)?
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    var body: some View {
        GeometryReader { proxy in
            let metrics = PilaMatrixMetrics(width: proxy.size.width, count: layout.rows.count)
            ZStack(alignment: .topLeading) {
                if let row = layout.rows.first(where: { $0.focusTarget.rowId == focusedModelId }) {
                    let rect = metrics.highlight(.row(row.index))
                    RoundedRectangle(cornerRadius: 6).fill(theme.pila.cardElevated)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(layout.columns, id: \.index) { column in
                            Text(verbatim: loc.pilaChannel(column.channel)).frame(width: metrics.pitch)
                        }
                    }
                    .padding(.leading, metrics.labelWidth)
                    .frame(height: metrics.header)
                    .foregroundStyle(theme.pila.readableMetaInk)
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(layout.rows, id: \.index) { row in
                                Text(verbatim: row.label).font(.system(size: 10, weight: .medium))
                                    .frame(width: metrics.labelWidth, height: metrics.rowHeight, alignment: .leading)
                            }
                        }
                        dots(metrics)
                        VStack(spacing: 0) {
                            ForEach(layout.rows, id: \.index) { row in
                                Text(verbatim: formatTokensShort(row.totalTokens))
                                    .frame(width: metrics.totalWidth, height: metrics.rowHeight, alignment: .trailing)
                            }
                        }
                    }
                    .foregroundStyle(theme.pila.inkPrimary)
                    HStack(spacing: 0) {
                        ForEach(layout.columns, id: \.index) { column in
                            VStack(spacing: 2) {
                                Text(verbatim: formatTokensShort(column.totalTokens)).foregroundStyle(theme.pila.inkPrimary)
                                Text(verbatim: String(format: "%.1f%%", column.shareOfTotal * 100))
                                    .foregroundStyle(theme.pila.readableMetaInk)
                            }
                            .frame(width: metrics.pitch)
                        }
                    }
                    .padding(.leading, metrics.labelWidth)
                    .frame(height: metrics.footer)
                }
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                if visible && !staticRender {
                    PilaMatrixInteraction(layout: layout, metrics: metrics, external: hoverChannel, onSelect: onSelect)
                        .id(layout.geometryDigest)
                }
            }
        }
        .frame(height: PilaMatrixMetrics(width: 0, count: layout.rows.count).height + 72)
    }

    private func dots(_ metrics: PilaMatrixMetrics) -> some View {
        let key = PilaArtworkKey(kind: .matrix, digest: layout.geometryDigest, theme: theme.cacheKey)
        return CachedCGTelemetryArtwork(key: key, width: metrics.pitch * 4, height: metrics.height) { context, _ in
            let ink = resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark)
            context.setFillColor(ink)
            context.setStrokeColor(ink)
            context.setLineWidth(0.9)
            for row in layout.rows {
                let y = metrics.rowHeight * (CGFloat(row.index) + 0.5)
                for cell in row.cells where !cell.isZero {
                    let x = metrics.pitch * (CGFloat(cell.colIndex) + 0.5)
                    if cell.isTinyNonZero {
                        context.strokeEllipse(in: pilaCircle(x, y, 3.2))
                    } else {
                        context.fillEllipse(in: pilaCircle(x, y, 2 * metrics.maxRadius * cell.radiusNorm))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PilaMatrixInteraction: View {
    let layout: PilaTokenMatrixLayout
    let metrics: PilaMatrixMetrics
    let external: PilaChartHoverChannel<PilaTokenMatrixHoverTarget>?
    let onSelect: ((PilaTokenMatrixHoverTarget) -> Void)?
    @StateObject private var hover = PilaChartHoverChannel<PilaTokenMatrixHoverTarget>()
    @Environment(\.agyTheme) private var theme

    private func update(_ target: PilaTokenMatrixHoverTarget?) {
        guard target != hover.target else { return }
        hover.update(target)
        external?.update(target)
    }

    private func readout(_ target: PilaTokenMatrixHoverTarget) -> String {
        func percent(_ share: Double) -> String { String(format: "%.1f%%", share * 100) }
        switch target {
        case .row(let row):
            return layout.rows[row].cells.map { percent($0.shareOfRow) }.joined(separator: "  ·  ")
        case .column(let col):
            return layout.rows.map { "\($0.shortCode) \(percent($0.cells[col].shareOfColumn))" }.joined(separator: "  ")
        case .cell(let row, let col):
            guard let cell = layout.cell(row: row, col: col) else { return "" }
            return "\(layout.rows[row].label)  ·  \(formatNumber(cell.value))"
        }
    }

    var body: some View {
        let height = metrics.header + metrics.height + metrics.footer
        ZStack(alignment: .topLeading) {
            Color.clear
            if let target = hover.target {
                let rect = metrics.highlight(target)
                RoundedRectangle(cornerRadius: 6).fill(theme.pila.inkPrimary.opacity(0.075))
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                Text(verbatim: readout(target))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(theme.pila.inkSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: metrics.width, height: 20)
                    .offset(y: height)
            }
        }
        .frame(width: metrics.width, height: height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active(let point) = phase { update(metrics.hit(point)) }
            else { update(nil) }
        }
        .onTapGesture(coordinateSpace: .local) { point in
            if let target = metrics.hit(point) { onSelect?(target) }
        }
        .onDisappear { update(nil) }
    }
}

// MARK: - Throughput and day timeline

struct PilaThroughputBarsView: View {
    let layout: PilaThroughputBarsLayout
    @Environment(\.agyTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let pitch = size.width / CGFloat(layout.capacity)
            let baseline = max(0, size.height - 2)
            let amplitude = max(0, baseline - 6)
            let start = CGFloat(layout.capacity - layout.bars.count) + 0.5
            let key = PilaArtworkKey(kind: .throughput, digest: layout.geometryDigest, theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height) { context, size in
                context.setFillColor(resolveCGColor(theme.pila.decorativeInk.opacity(0.35), isDark: theme.isDark))
                context.fill(CGRect(x: 0, y: baseline, width: size.width, height: 0.75))
                context.setFillColor(resolveCGColor(theme.pila.inkSecondary, isDark: theme.isDark))
                let width = min(8, pitch * 0.56)
                for bar in layout.bars where bar.heightFraction > 0 {
                    let x = (start + CGFloat(bar.index)) * pitch
                    let h = amplitude * bar.heightFraction
                    context.addPath(pilaCapsule(CGRect(x: x - width / 2, y: baseline - h, width: width, height: h)))
                }
                context.fillPath()
            }
            .opacity(layout.frontierIndex == nil ? 0.6 : 1)
            if let index = layout.frontierIndex {
                PilaGlowDot(color: theme.pila.glowBlue, size: 14, breathing: true)
                    .position(x: (start + CGFloat(index)) * pitch, y: baseline - amplitude * layout.bars[index].heightFraction)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The only observer of the high-frequency channel. The list only needs the projection.
struct PilaLiveThroughputStrip: View {
    @ObservedObject var channel: PilaLiveTPSChannel
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let layout = PilaThroughputBarsLayout.build(snapshot: channel.snapshot, isFilteredScope: channel.isFilteredScope)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                monoText(loc(layout.isFilteredScope ? "pilaScopedTPSLabel" : "pilaGlobalTPSLabel"),
                         9, color: theme.pila.readableMetaInk)
                Text(verbatim: rate(layout)).font(.system(size: 19, weight: .medium)).monospacedDigit()
                    .foregroundStyle(theme.pila.inkPrimary).lineLimit(1).minimumScaleFactor(0.72)
            }
            .frame(width: 94, alignment: .leading)
            // The cached bars use physical x coordinates. Keep the SwiftUI
            // frontier in the same coordinate space when the card mirrors.
            PilaThroughputBarsView(layout: layout)
                .environment(\.layoutDirection, .leftToRight)
                .frame(height: 40)
        }
    }

    private func rate(_ layout: PilaThroughputBarsLayout) -> String {
        if layout.isPrefillThinking { return "THINK" }
        guard layout.isWorking, layout.currentTPS > 0 else { return layout.isObserved ? "0 t/s" : "—" }
        if layout.currentTPS < 0.1 { return "<0.1 t/s" }
        if layout.currentTPS < 100 { return String(format: "%.1f t/s", layout.currentTPS) }
        return LiveTPSTracker.formatCompactTPS(layout.currentTPS)
    }
}

struct PilaDayTimelineView: View {
    let layout: PilaDayTimelineLayout
    var highlightedHour: Int?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { proxy in
                let size = proxy.size
                let key = PilaArtworkKey(kind: .timeline, digest: layout.geometryDigest, theme: theme.cacheKey)
                CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height) { context, size in
                    context.setFillColor(resolveCGColor(theme.pila.decorativeInk.opacity(0.4), isDark: theme.isDark))
                    for tick in 0...4 {
                        let x = (size.width - 1) * CGFloat(tick) / 4
                        context.fill(CGRect(x: x, y: 0, width: 1, height: size.height))
                    }
                    context.setFillColor(resolveCGColor(theme.pila.inkPrimary, isDark: theme.isDark))
                    for segment in layout.segments {
                        let rect = CGRect(x: segment.startFraction * size.width, y: 2,
                            width: (segment.endFraction - segment.startFraction) * size.width, height: max(0, size.height - 4))
                        context.addPath(pilaCapsule(rect))
                    }
                    context.fillPath()
                }
                if let hour = highlightedHour, (0..<24).contains(hour) {
                    RoundedRectangle(cornerRadius: 3).fill(theme.pila.signalTextBlue.opacity(0.2))
                        .frame(width: size.width / 24, height: size.height)
                        .offset(x: size.width * CGFloat(hour) / 24)
                }
            }
            .frame(height: 16)
            GeometryReader { proxy in
                ForEach(0...4, id: \.self) { tick in
                    let width = proxy.size.width
                    let tickX = width * CGFloat(tick) / 4
                    let labelX = max(6, min(width - 6, tickX))
                    Text(verbatim: String(format: "%02d", tick * 6))
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(theme.pila.readableMetaInk)
                        .position(x: labelX, y: 6)
                }
            }
            .frame(height: 12)
        }
    }
}
