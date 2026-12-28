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

func pilaCircle(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat) -> CGRect {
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
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        pulse.isRemovedOnCompletion = false
        gradient.add(pulse, forKey: "opacity")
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
