import AppKit
import QuartzCore
import SwiftUI

// MARK: - Paper and bridge tickets

enum PilaCardTone {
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
        let f = min(metrics.bridgeFilletRadius, gap / 2, a)
        var paper = Path()
        paper.addRoundedRect(in: CGRect(x: 0, y: 0, width: w, height: top),
                             cornerSize: CGSize(width: r, height: r), style: .continuous)
        paper.addRoundedRect(in: CGRect(x: 0, y: bottom, width: w, height: h - bottom),
                             cornerSize: CGSize(width: r, height: r), style: .continuous)
        // Each inner quarter arc is tangent to the pane and the solid central web.
        paper.move(to: CGPoint(x: a - f, y: top))
        paper.addLine(to: CGPoint(x: b + f, y: top))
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
            let first = split - half, last = depth - split - half
            let colors = theme.pila
            let other = secondaryTone ?? tone
            let shape = PilaBridgeTicketShape(splitOffset: split, metrics: metrics)
            ZStack {
                LinearGradient(stops: [
                    .init(color: tone.fill(colors), location: first / max(1, depth)),
                    .init(color: other.fill(colors), location: (split + half) / max(1, depth))
                ], startPoint: horizontal ? .top : .leading, endPoint: horizontal ? .bottom : .trailing)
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
                Canvas { context, size in
                    let dots = PilaBridgeTicketGeometry.dotSegments(inWidth: size.width, height: size.height,
                                                                    splitOffset: split, metrics: metrics)
                    let ink = tone == .cool ? colors.perforationCool : colors.perforationWarm
                    for segment in [dots.leadingDots, dots.trailingDots] {
                        for dot in segment {
                            context.fill(Path(ellipseIn: pilaCircle(dot.x, dot.y, metrics.dotDiameter)), with: .color(ink))
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }
}

private func pilaCircle(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat) -> CGRect {
    CGRect(x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter)
}

// MARK: - GPU breathing and static artwork

private struct PilaMotionGate: DynamicProperty {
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
            if gate.allows(breathing) {
                PilaPulseLayer(color: color, radial: true)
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
    let radial: Bool

    func makeNSView(context: Context) -> PilaGlowDotNSView {
        let view = PilaGlowDotNSView(frame: .zero)
        view.configure(color: color, radial: radial)
        return view
    }

    func updateNSView(_ view: PilaGlowDotNSView, context: Context) {
        view.configure(color: color, radial: radial)
    }

    static func dismantleNSView(_ view: PilaGlowDotNSView, coordinator: ()) {
        view.stopAllAnimations()
    }
}

final class PilaGlowDotNSView: NSView {
    private let gradient = CAGradientLayer()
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

    func configure(color: Color, radial: Bool = true) {
        let ink = NSColor(color)
        gradient.type = radial ? .radial : .axial
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.locations = radial ? PilaGlowDot.stops.map { NSNumber(value: Double($0.location)) } : nil
        gradient.colors = radial ? PilaGlowDot.stops.map { ink.withAlphaComponent($0.alpha).cgColor }
                                 : [ink.cgColor, ink.cgColor]
        syncGeometry()
        updateAnimations()
    }

    override func layout() {
        super.layout()
        syncGeometry()
        updateAnimations()
    }

    private func syncGeometry() {
        gradient.frame = bounds
        gradient.cornerRadius = gradient.type == .radial ? 0 : bounds.height / 2
        gradient.contentsScale = window?.backingScaleFactor ?? 2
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
        Canvas { context, size in
            let boundary = size.width * (progress.isFinite ? min(1, max(0, progress)) : 0)
            let dx = size.height / tan(62 * CGFloat.pi / 180)
            let count = Int(size.width / 5)
            let inset = (size.width - CGFloat(count) * 5) / 2 + 2.5
            for i in 0..<count {
                let x = inset + CGFloat(i) * 5
                var slash = Path()
                slash.move(to: CGPoint(x: x - dx / 2, y: size.height))
                slash.addLine(to: CGPoint(x: x + dx / 2, y: 0))
                let color = x < boundary ? theme.pila.inkPrimary : theme.pila.decorativeInk
                context.stroke(slash, with: .color(color), lineWidth: 0.9)
            }
            if showsMarker, size.width >= 2 {
                let x = min(size.width - 1, max(1, boundary))
                context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(theme.pila.inkPrimary))
            }
        }
        .frame(height: 7)
    }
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

struct PilaMetaballBridgeView: View {
    var spec = PilaMetaballSpec()
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Canvas { context, size in
            let g = PilaMetaballGeometry.solve(spec)
            func point(_ p: PilaPoint2D) -> CGPoint {
                CGPoint(x: size.width / 2 + p.x, y: size.height / 2 + p.y)
            }
            let ink = GraphicsContext.Shading.color(theme.pila.inkPrimary)
            if let top = g.upper, let bottom = g.lower {
                var path = Path()
                path.move(to: point(top.start))
                path.addCurve(to: point(top.end), control1: point(top.control1), control2: point(top.control2))
                path.addLine(to: point(bottom.end))
                path.addCurve(to: point(bottom.start), control1: point(bottom.control2), control2: point(bottom.control1))
                path.closeSubpath()
                context.fill(path, with: ink)
            }
            let circles = [(point(g.center1), g.r1, g.holeRadius1), (point(g.center2), g.r2, g.holeRadius2)]
            for (p, radius, _) in circles {
                context.fill(Path(ellipseIn: pilaCircle(p.x, p.y, radius * 2)), with: ink)
            }
            for (p, _, hole) in circles {
                context.fill(Path(ellipseIn: pilaCircle(p.x, p.y, hole * 2)), with: .color(theme.isDark ? theme.pila.cardCool : theme.pila.pathStroke))
            }
        }
        .frame(width: 40, height: 26)
        .accessibilityHidden(true)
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
    var title: String?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    private var gate = PilaMotionGate()

    init(title: String? = nil) { self.title = title }

    var body: some View {
        let animate = gate.allows(true)
        PilaCard(tone: .cool) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    PilaDotMatrixGlyph(kind: .hourglass)
                    Text(title ?? loc("pilaLoading")).font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.pila.inkPrimary)
                }
                ForEach([CGFloat(0.87), 0.65, 0.74], id: \.self) { fraction in
                    GeometryReader { proxy in
                        Group {
                            if animate {
                                PilaPulseLayer(color: theme.pila.hairlineCool, radial: false)
                            } else {
                                Capsule().fill(theme.pila.hairlineCool)
                            }
                        }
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

    private struct Artwork: Hashable {
        let bars: [PilaBarcodeBar]
        let theme: AGYTheme.CacheKey
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let width = bars.last?.hitMaxX ?? 0
            let scale = width > 0 ? size.width / width : 1
            let focused = bars.first { $0.dayKey == (staticRender ? focusedDayKey : hoveredDay ?? focusedDayKey) }
            let key = Artwork(bars: bars, theme: theme.cacheKey)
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

    init(columns: Int, rows: Int, cells: [Cell], trail: [PilaGridCoord] = []) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        self.cells = cells
        self.trail = trail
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
        return cells.first { $0.col == col && $0.row == row }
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

    private struct Artwork: Hashable {
        let field: Field
        let theme: AGYTheme.CacheKey
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let key = Artwork(field: field, theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height, draw: draw)
                .overlay {
                    if case .live(let layout) = field,
                       let node = layout.visibleNodes.first(where: \.isPrimaryAccent) {
                        PilaGlowDot(color: glow(node.statusTone), size: 12)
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

    private func glow(_ tone: PilaLiveStatusTone) -> Color {
        switch tone {
        case .error: return theme.pila.glowRose
        case .waiting: return theme.pila.glowCoral
        case .running: return theme.pila.glowBlue
        case .done: return theme.pila.glowMint
        case .idle: return .clear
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
