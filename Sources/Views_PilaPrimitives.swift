import AppKit
import QuartzCore
import SwiftUI

// MARK: - Paper and bridge tickets

enum PilaCardTone: String, Hashable, Codable {
    case warm, cool

    func fill(_ tokens: PilaSurfaceTokens) -> Color {
        self == .warm ? tokens.paperWarm : tokens.paperCool
    }
}

private struct PilaFace: ViewModifier {
    let id: String
    let tone: PilaCardTone
    let kind: PilaFaceKind
    @Environment(\.agyTheme) private var theme

    @Environment(\.telemetryStaticRender) private var isStatic

    func body(content: Content) -> some View {
        if isStatic {
            content.backgroundPreferenceValue(PilaFirstLineKey.self) { line in
                let paper = NSColor(tone.fill(theme.pila)).usingColorSpace(.sRGB) ?? .clear
                let rgb = [paper.redComponent, paper.greenComponent, paper.blueComponent]
                    .reduce(0) { ($0 << 8) | Int(($1 * 255).rounded()) }
                GeometryReader { proxy in
                    Color.clear.preference(key: PilaFaceRegistry.self, value: [
                        .init(id: id, frame: proxy.frame(in: .global), kind: kind, tone: tone,
                              paperRGB: rgb, firstLineTopY: line?.y)
                    ])
                }
            }
        } else {
            content
        }
    }
}

private struct PilaFirstLine: ViewModifier {
    let explicit: Bool
    @Environment(\.telemetryStaticRender) private var isStatic

    func body(content: Content) -> some View {
        if isStatic {
            content.background {
                GeometryReader { proxy in
                    Color.clear.preference(key: PilaFirstLineKey.self,
                                           value: .init(y: proxy.frame(in: .global).minY, explicit: explicit))
                }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Apply directly to a 17/24pt line box when it sits inside another layout frame.
    func pilaFirstLine() -> some View { modifier(PilaFirstLine(explicit: true)) }

    func pilaFace(id: String, tone: PilaCardTone, kind: PilaFaceKind = .register) -> some View {
        modifier(PilaFace(id: id, tone: tone, kind: kind))
    }
}

struct PilaCard<Content: View>: View {
    let tone: PilaCardTone
    let faceId: String
    let kind: PilaFaceKind
    let content: Content
    @Environment(\.agyTheme) private var theme

    init(tone: PilaCardTone = .warm, faceId: String, kind: PilaFaceKind = .register,
         @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.faceId = faceId
        self.kind = kind
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
            .background(tone.fill(theme.pila))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .pilaFace(id: faceId, tone: tone, kind: kind)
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
struct PilaDuplexCard<Primary: View, Secondary: View>: View {
    enum Axis { case stacked, sideBySide }
    let metrics: PilaBridgeTicketMetrics
    let splitFraction: CGFloat
    let tone, secondaryTone: PilaCardTone
    let primaryId, secondaryId: String
    let primaryKind, secondaryKind: PilaFaceKind
    let primary: Primary
    let secondary: Secondary
    @Environment(\.agyTheme) private var theme

    init(axis: Axis, splitFraction: CGFloat = 0.5, tone: PilaCardTone = .warm,
         secondaryTone: PilaCardTone? = nil, bleed: PilaBleed = .none,
         primaryId: String, secondaryId: String,
         primaryKind: PilaFaceKind = .register, secondaryKind: PilaFaceKind = .register,
         @ViewBuilder primary: () -> Primary, @ViewBuilder secondary: () -> Secondary) {
        metrics = .init(axis: axis == .stacked ? .horizontalSeam : .verticalSeam, bleed: bleed)
        self.splitFraction = splitFraction
        self.tone = tone
        self.secondaryTone = secondaryTone ?? tone
        self.primaryId = primaryId
        self.secondaryId = secondaryId
        self.primaryKind = primaryKind
        self.secondaryKind = secondaryKind
        self.primary = primary()
        self.secondary = secondary()
    }

    private func face(_ view: some View, leading: Bool, depth: CGFloat, size: CGSize) -> some View {
        let horizontal = metrics.axis == .horizontalSeam
        let padded = !(leading && metrics.bleed == .leading)
        return Group {
            if padded { view.modifier(PilaFirstLine(explicit: false)) }
            else { view }
        }
        .padding(.horizontal, padded ? 22 : 0)
        .padding(.vertical, padded ? 20 : 0)
        .frame(width: horizontal ? size.width : depth, height: horizontal ? depth : size.height,
               alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: metrics.outerCornerRadius, style: .continuous))
        .pilaFace(id: leading ? primaryId : secondaryId, tone: leading ? tone : secondaryTone,
                  kind: leading ? primaryKind : secondaryKind)
    }

    var body: some View {
        GeometryReader { proxy in
            let horizontal = metrics.axis == .horizontalSeam
            let size = proxy.size
            let depth = horizontal ? size.height : size.width
            let half = min(depth, metrics.seamGap) / 2
            let split = min(depth - half, max(half, depth * splitFraction))
            let first = max(0, split - half), last = max(0, depth - split - half)
            let colors = theme.pila
            let shape = PilaBridgeTicketShape(splitOffset: split, metrics: metrics)
            let layout = horizontal ? AnyLayout(VStackLayout(spacing: 2 * half)) : AnyLayout(HStackLayout(spacing: 2 * half))
            layout {
                face(primary, leading: true, depth: first, size: size)
                face(secondary, leading: false, depth: last, size: size)
            }
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    secondaryTone.fill(colors)
                    tone.fill(colors).frame(width: horizontal ? size.width : split, height: horizontal ? split : size.height)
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
                        context.setFillColor(resolveCGColor(colors.inkWhisper, isDark: theme.isDark))
                        for dot in dots {
                            context.fillEllipse(in: pilaCircle(dot.x, dot.y, metrics.dotDiameter))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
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
    let role: PilaOrbRole
    let breathing: Bool
    var gate = PilaMotionGate()

    fileprivate static func stops(for role: PilaOrbRole) -> [(location: CGFloat, alpha: Double)] {
        switch role {
        case .lamp, .focalLamp:
            [(0, 1), (role == .lamp ? 0.24 : 0.22, 1), (0.45, 0.62), (0.68, 0.24), (0.86, 0.07), (1, 0)]
        case .inline:
            [(0, 1), (0.27, 1), (0.50, 0.58), (0.74, 0.22), (1, 0)]
        case .micro:
            [(0, 1), (0.29, 1), (0.55, 0.55), (0.80, 0.18), (1, 0)]
        }
    }

    var body: some View {
        Group {
            if role == .focalLamp && breathing && gate.allows(true) {
                PilaPulseLayer(color: color)
            } else {
                RadialGradient(stops: Self.stops(for: role).map { .init(color: color.opacity($0.alpha), location: $0.location) },
                               center: .center, startRadius: 0, endRadius: role.outerDiameter / 2)
            }
        }
        .frame(width: role.outerDiameter, height: role.outerDiameter)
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
            gradient.locations = PilaGlowDot.stops(for: .focalLamp).map { NSNumber(value: Double($0.location)) }
            gradient.colors = PilaGlowDot.stops(for: .focalLamp).map { ink.withAlphaComponent($0.alpha).cgColor }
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
        guard gradient.animation(forKey: "transform.scale") == nil else { return }
        let pulse = CABasicAnimation(keyPath: "transform.scale")
        pulse.fromValue = 1
        pulse.toValue = 0.94
        pulse.duration = 1.2
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Preserve phase when a window is uncovered.
        let now = CACurrentMediaTime()
        pulse.beginTime = gradient.convertTime(now - now.truncatingRemainder(dividingBy: 2 * pulse.duration), from: nil)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        pulse.isRemovedOnCompletion = false
        gradient.add(pulse, forKey: "transform.scale")
    }
}

// MARK: - Motion and local interaction

enum PilaMotion {
    static let surfaceMove: Animation = .spring(response: 0.20, dampingFraction: 0.90)
    static let dataSettle: Animation = .easeOut(duration: 0.16)

    static func gated(_ animation: Animation, gate: PilaMotionGate, active: Bool = true) -> Animation? {
        gate.allows(active) ? animation : nil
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

// MARK: - Layer ② and the global color budget

private struct PilaEscapeEntry: ViewModifier {
    let id, ownerTrack: String
    let active: Bool
    let dismiss: () -> Void
    @Environment(\.pilaEscape) private var stack
    @Environment(\.telemetryStaticRender) private var isStatic
    @State private var registration = Registration()

    private final class Registration {
        weak var stack: PilaEscapeStackBox?
        var id: String?
        var action: (() -> Void)?

        func remove() {
            if let id { stack?.remove(id: id) }
            id = nil
            stack = nil
        }
    }

    private struct Key: Equatable {
        let id, ownerTrack: String
        let active: Bool
        let stack: ObjectIdentifier?
    }

    private func sync(_ key: Key) {
        registration.remove()
        guard key.active, let stack else { return }
        registration.stack = stack
        registration.id = id
        stack.push(id: id, ownerTrack: ownerTrack) { [weak registration] in registration?.action?() }
    }

    func body(content: Content) -> some View {
        let key = Key(id: id, ownerTrack: ownerTrack, active: active && !isStatic, stack: stack.map(ObjectIdentifier.init))
        // Refresh the callback without reordering an already active stack.
        registration.action = dismiss
        return content.onAppear {
            registration.action = dismiss
            sync(key)
        }
            .onChange(of: key) { sync($0) }
            .onDisappear {
                registration.remove()
                registration.action = nil
            }
    }
}

extension View {
    func pilaEscapeEntry(id: String, active: Bool, ownerTrack: String = "",
                         dismiss: @escaping () -> Void) -> some View {
        modifier(PilaEscapeEntry(id: id, ownerTrack: ownerTrack, active: active, dismiss: dismiss))
    }
}

struct PilaOrb: View {
    enum Size { case card, inline, micro }
    let candidate: PilaOrbCandidate
    let cardWidth: CGFloat

    init(candidate: PilaOrbCandidate, role: PilaOrbRole? = nil, cardWidth: CGFloat = 396) {
        // The budget must see the same role as the drawn and registered light.
        if let role, role != candidate.role {
            self.candidate = .init(id: candidate.id, role: role, priority: candidate.priority,
                                   semantic: candidate.semantic, faceId: candidate.faceId, cardId: candidate.cardId,
                                   dedupKey: candidate.dedupKey, specificity: candidate.specificity, rank: candidate.rank)
        } else {
            self.candidate = candidate
        }
        self.cardWidth = cardWidth
    }

    init(candidate: PilaOrbCandidate, size: Size) {
        self.init(candidate: candidate, role: size == .card ? .lamp : size == .inline ? .inline : .micro)
    }

    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.pilaOrbGrants) private var grants
    @Environment(\.agyTheme) private var theme

    private var color: Color {
        switch candidate.semantic {
        case .coral: return theme.pila.orbCoral
        case .rose: return theme.pila.orbRose
        case .blue: return theme.pila.orbBlue
        case .indigo: return theme.pila.orbIndigo
        case .mint: return theme.pila.orbMint
        }
    }

    var body: some View {
        let role = candidate.role
        let d = role.layoutSize
        Color.clear.frame(width: d, height: d)
            .preference(key: PilaOrbCandidatesKey.self, value: [candidate])
            .overlay {
                if grants.contains(candidate.id) {
                    PilaGlowDot(color: color, role: role, breathing: candidate.priority == .p2)
                        .overlay {
                            if theme.isIncreasedContrast {
                                Circle().stroke(theme.pila.ink, lineWidth: 0.75)
                                    .frame(width: role.coreDiameter, height: role.coreDiameter)
                            }
                        }
                        .background {
                            if isStatic {
                                GeometryReader { proxy in
                                    Color.clear.preference(key: PilaOrbRegistry.self, value: [
                                        .init(id: candidate.id, faceId: candidate.faceId,
                                              semantic: candidate.semantic.rawValue, role: role,
                                              outerFrame: proxy.frame(in: .global), cardWidth: cardWidth)
                                    ])
                                }
                            }
                        }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Type-only controls

extension PilaTabLayout {
    @MainActor private static var fixedLayouts: [AppLanguage: [Int: PilaTabLayout]] = [:]

    /// Canonical four/five-tab orders. Pass the localized abbreviation without
    /// a count or status. The full LIVE reservation is measured exactly once.
    @MainActor static func fixed(tabs: [DisplayTab], loc: Localizer,
                                 abbreviation: (DisplayTab) -> String) -> Self {
        if let layout = fixedLayouts[loc.language]?[tabs.count] { return layout }
        func width(_ text: String) -> Double {
            PilaType.emphasis.measuredWidth(text, language: loc.language)
        }
        let layout = PilaTabLayout(tabs.map { tab in
            Width(label: width(tab.shortLabel(loc)), short: width(abbreviation(tab)),
                  liveSuffix: tab == .session ? width(liveReservation) : 0)
        })
        fixedLayouts[loc.language, default: [:]][tabs.count] = layout
        return layout
    }
}

/// Wrap whole controls, never fragments of an action or number.
struct PilaFlowLayout: Layout {
    var spacing: CGFloat = 16

    private func positions(_ width: CGFloat, subviews: Subviews) -> ([CGPoint], CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, maxWidth: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += line
                x = 0
                line = 0
            }
            points.append(CGPoint(x: x, y: y))
            line = max(line, size.height)
            maxWidth = max(maxWidth, x + size.width)
            x += size.width + spacing
        }
        return (points, CGSize(width: maxWidth, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        positions(proposal.width ?? .infinity, subviews: subviews).1
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = positions(bounds.width, subviews: subviews).0
        for (view, point) in zip(subviews, points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }
}

struct PilaTypeSelector<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    var counts: [Option: Int] = [:]
    var alerts: [Option: String] = [:]
    var fixedCountWidth = false
    var disabledOptions: Set<Option> = []
    let onSelect: (Option) -> Void
    let label: (Option) -> String
    @State private var hovered: Option?
    @FocusState private var focused: Option?
    @Namespace private var dot
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    var gate = PilaMotionGate()

    private func move(_ direction: MoveCommandDirection) {
        let enabled = options.filter { !disabledOptions.contains($0) }
        guard let i = enabled.firstIndex(of: focused ?? selection),
              direction == .left || direction == .right else { return }
        let next = i + (direction == .left ? -1 : 1)
        guard enabled.indices.contains(next) else { return }
        focused = enabled[next]
        onSelect(enabled[next])
    }

    private func item(_ option: Option) -> some View {
        let selected = option == selection
        let type: PilaType = selected ? .emphasis : .quiet
        let ink = disabledOptions.contains(option) ? theme.pila.inkMuted :
            (selected || hovered == option || focused == option ? theme.pila.ink : theme.pila.inkQuiet)
        return HStack(spacing: 6) {
            let name = PilaType.uppercase(label(option), language: loc.language)
            type.text(name, language: loc.language)
                .frame(width: PilaType.emphasis.measuredWidth(name, language: loc.language), alignment: .leading)
            if let count = counts[option] {
                let text = fixedCountWidth && count > 99 ? "99+" : String(count)
                let quiet = count == 0 && hovered != option && focused != option && !disabledOptions.contains(option)
                (count == 0 ? PilaType.quiet : type).text(text, language: loc.language)
                    .foregroundStyle(quiet ? theme.pila.inkQuiet : ink)
                    .frame(width: fixedCountWidth ? PilaType.emphasis.measuredWidth("99+", language: loc.language) : nil,
                           alignment: .leading)
            }
            if let alert = alerts[option] { PilaAlertKey(text: alert) }
        }
        .foregroundStyle(ink)
        .frame(height: 28)
        .overlay(alignment: .leading) {
            if selected {
                Circle().fill(theme.pila.ink).frame(width: 4, height: 4)
                    .matchedGeometryEffect(id: "selection", in: dot)
                    .offset(x: -10)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        PilaFlowLayout(spacing: 18) {
            ForEach(options, id: \.self) { option in
                if isStatic {
                    item(option)
                } else {
                    Button { if selection != option { onSelect(option) } } label: { item(option) }
                        .buttonStyle(.plain)
                        .disabled(disabledOptions.contains(option))
                        .focused($focused, equals: option)
                        .focusedValue(\.telemetryAction, true)
                        .onHover { hovered = $0 ? option : (hovered == option ? nil : hovered) }
                        .onMoveCommand(perform: move)
                        .onExitCommand { focused = nil }
                }
            }
        }
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: gate), value: selection)
    }
}

private struct PilaLinkStyle: ButtonStyle {
    let animate: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(animate && configuration.isPressed ? 0.97 : 1)
    }
}

struct PilaLink: View {
    let title: String
    var arrow = "→"
    var disabledReason: String?
    let action: () -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    @FocusState private var focused: Bool
    var gate = PilaMotionGate()

    private var label: some View {
        let active = disabledReason == nil && enabled
        return HStack(spacing: 5) {
            PilaArrowGlyph(arrow).offset(x: hovered && active && gate.allows(true) ? 2 : 0)
                .animation(PilaMotion.gated(.easeOut(duration: 0.12), gate: gate), value: hovered)
            PilaType.value.text(PilaType.uppercase(title, language: loc.language), language: loc.language)
        }
        .fixedSize()
        .frame(minHeight: 24)
        .overlay {
            if focused && !isStatic {
                HStack {
                    PilaType.value.text("[")
                    Spacer()
                    PilaType.value.text("]")
                }.padding(.horizontal, -7)
            }
        }
        .foregroundStyle(active ? theme.pila.ink : theme.pila.inkMuted)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isStatic { label }
            else {
                Button(action: action) { label }
                    .buttonStyle(PilaLinkStyle(animate: gate.allows(true)))
                    .disabled(disabledReason != nil)
                    .onHover { hovered = $0 }
                    .focused($focused)
                    .focusedValue(\.telemetryAction, true)
                    .onExitCommand { focused = false }
            }
            if let disabledReason {
                PilaType.label.text(PilaType.uppercase(disabledReason, language: loc.language), language: loc.language)
                    .foregroundStyle(theme.pila.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Registers

struct PilaBadgeKey: View {
    let text: String
    var textLimit: CGFloat?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    var body: some View {
        PilaType.micro.text(PilaType.uppercase(text, language: loc.language), language: loc.language)
            .foregroundStyle(theme.pila.ink)
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: textLimit)
            .padding(.horizontal, 4).frame(height: 13)
            .overlay(Capsule().strokeBorder(theme.pila.inkMuted, lineWidth: 0.75))
            .fixedSize()
    }
}

struct PilaAlertKey: View {
    let text: String
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    var body: some View {
        PilaType.emphasis.text(PilaType.uppercase(text, language: loc.language), language: loc.language)
            .foregroundStyle(theme.pila.ink)
            .padding(.horizontal, 5).frame(height: 17)
            .overlay(Capsule().strokeBorder(theme.pila.ink, lineWidth: 0.75))
            .fixedSize()
    }
}

struct PilaRegister: View {
    enum Style { case kv, colon, list, pillKey }

    struct Row {
        let key, value: String
        var detail: String?
        var index: Int?
        var selected = false
        var quiet = false
        var entityValue = false
        var action: (() -> Void)?
    }

    let style: Style
    let rows: [Row]
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStatic
    @State private var hovered: Int?

    private var keyWidth: CGFloat {
        guard style == .kv else { return 104 }
        let longest = rows.reduce(CGFloat.zero) { width, item in
            let key = PilaType.uppercase(item.key, language: loc.language)
            return max(width, PilaType.label.measuredWidth(key, language: loc.language))
        }
        return min(152, max(104, longest + 12))
    }

    private func row(_ item: Row, at i: Int, keyWidth: CGFloat) -> some View {
        let ink = theme.pila
        let type: PilaType = item.selected ? .emphasis : (item.quiet ? .quiet : .value)
        let label: PilaType = item.selected ? .emphasis : .label
        let color = item.quiet && !item.selected && hovered != i ? ink.inkQuiet : ink.ink
        let key = PilaType.uppercase(item.key, language: loc.language)
        return HStack(spacing: 0) {
            switch style {
            case .list:
                label.text(String(format: "%02d", item.index ?? i + 1), language: loc.language)
                    .foregroundStyle(item.selected ? ink.ink : ink.inkMuted).frame(width: 22, alignment: .leading)
                type.text(item.key, language: loc.language)
                    .lineLimit(1).truncationMode(.middle).help(item.key)
                Spacer(minLength: 6)
            case .pillKey:
                PilaBadgeKey(text: item.key).frame(width: 104, alignment: .leading)
            case .kv, .colon:
                label.text(key, language: loc.language)
                    .foregroundStyle(item.selected ? ink.ink : ink.inkMuted)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: keyWidth - 12, alignment: .leading)
                if style == .kv { Spacer().frame(width: 12) }
                if style == .colon { type.text(":").frame(width: 12, alignment: .leading) }
            }
            VStack(alignment: style == .list ? .trailing : .leading, spacing: 0) {
                if item.entityValue {
                    type.text(item.value, language: loc.language)
                        .lineLimit(1).truncationMode(.middle).help(item.value).frame(height: 17)
                } else {
                    type.text(item.value, language: loc.language).fixedSize().frame(height: 17)
                }
                if let detail = item.detail {
                    PilaType.quiet.text(detail, language: loc.language)
                        .foregroundStyle(hovered == i ? ink.ink : ink.inkQuiet).frame(height: 17)
                }
            }
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, minHeight: item.detail != nil ? 34 : (item.action == nil ? 17 : 24), alignment: .leading)
        .overlay(alignment: .leading) {
            if item.selected { Circle().fill(ink.ink).frame(width: 4, height: 4).offset(x: -10) }
        }
        .background {
            if hovered == i && !isStatic { RoundedRectangle(cornerRadius: 6).fill(ink.hoverWash) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(item.selected ? .isSelected : [])
    }

    var body: some View {
        let width = keyWidth
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                if let action = rows[i].action, !isStatic {
                    Button(action: action) { row(rows[i], at: i, keyWidth: width) }
                        .buttonStyle(.plain)
                        .modifier(PilaActionFocus())
                        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                } else { row(rows[i], at: i, keyWidth: width) }
            }
        }
    }
}

// MARK: - S1–S4

private extension PilaPoint2D {
    var point: CGPoint { CGPoint(x: x, y: y) }
}

private func pilaRGBA(_ color: CGColor) -> [Int] {
    (color.components ?? []).map { Int(truncatingIfNeeded: Double($0).bitPattern) }
}

struct PilaBrandGlyphView: View {
    let source: AgentSource
    var size: CGFloat = 18
    var tint: Color? = nil
    var useMonochromeFallback = false
    @Environment(\.agyTheme) private var theme

    private var kind: PilaDotGlyphKind {
        switch source {
        case .antigravity: .brandAntigravity
        case .codex: .brandCodex
        case .claudeCode: .brandClaude
        }
    }

    var body: some View {
        if useMonochromeFallback {
            // pila-lint: allow brandFallback
            AgentSourceIcon(source: source, size: size, color: tint ?? theme.pila.ink)
        } else {
            PilaDotGlyph(kind: kind, size: size, tint: tint)
        }
    }
}

struct PilaDotGlyph: View {
    let kind: PilaDotGlyphKind
    var size: CGFloat = 18
    var tint: Color? = nil
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let ink = resolveCGColor(tint ?? theme.pila.ink, isDark: theme.isDark)
        let key = TelemetryArtKey("pila.glyph.v41", ints: pilaRGBA(ink), strings: [kind.rawValue], theme: theme.cacheKey)
        CachedCGTelemetryArtwork(key: key, width: size, height: size) { context, size in
            let pitch = size.width / CGFloat(PilaDotGlyphCatalog.gridSize(for: kind))
            let base = resolveCGColor(theme.pila.inkWhisper, isDark: theme.isDark)
            for (row, line) in PilaDotGlyphCatalog.grid(for: kind).enumerated() {
                for (col, active) in line.enumerated() {
                    let x = ((CGFloat(col) + 0.5) * pitch * 2).rounded() / 2
                    let y = ((CGFloat(row) + 0.5) * pitch * 2).rounded() / 2
                    context.setFillColor(active ? ink : base)
                    context.fillEllipse(in: pilaCircle(x, y, pitch * (active ? 0.78 : 0.24)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct PilaCrosshairField: View {
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let grid = PilaCrosshairFieldLayout()
        Path { path in
            for p in grid.centers {
                path.move(to: CGPoint(x: p.x - grid.arm, y: p.y))
                path.addLine(to: CGPoint(x: p.x + grid.arm, y: p.y))
                path.move(to: CGPoint(x: p.x, y: p.y - grid.arm))
                path.addLine(to: CGPoint(x: p.x, y: p.y + grid.arm))
            }
        }
        .stroke(theme.pila.ink, lineWidth: 1)
        .frame(width: grid.size, height: grid.size)
        .accessibilityHidden(true)
    }
}

struct PilaContactBlob: View {
    var tone: PilaCardTone = .warm
    @Environment(\.agyTheme) private var theme
    var gate = PilaMotionGate()

    var body: some View {
        let shape = PilaContactBlobGeometry()
        Canvas { context, _ in
            var neck = Path()
            for (index, segment) in shape.neck.enumerated() {
                if index == 0 { neck.move(to: segment.start.point) }
                else { neck.addLine(to: segment.start.point) }
                neck.addCurve(to: segment.end.point, control1: segment.control1.point, control2: segment.control2.point)
            }
            neck.closeSubpath()
            context.fill(neck, with: .color(theme.pila.inkSolid))
            for (p, r) in [(shape.parent, shape.parentRadius), (shape.child, shape.childRadius)] {
                context.fill(Path(ellipseIn: pilaCircle(p.x, p.y, 2 * r)), with: .color(theme.pila.inkSolid))
                context.fill(Path(ellipseIn: pilaCircle(p.x, p.y, shape.pinDiameter)), with: .color(tone.fill(theme.pila)))
            }
        }
        .frame(width: shape.width, height: shape.height)
        .transition(gate.allows(true) ? .scale(scale: 0.75).animation(.easeOut(duration: 0.24)) : .identity)
        .accessibilityHidden(true)
    }
}

struct PilaHalftonePath: View {
    let snapshot: LiveTPSSnapshot
    var bleed = true
    var candidate: PilaOrbCandidate?
    @Environment(\.agyTheme) private var theme
    @Environment(\.pilaOrbGrants) private var grants

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let layout = PilaHalftonePathLayout.build(snapshot: snapshot, width: size.width, height: size.height, bleed: bleed)
            let showOrb = candidate.map { grants.contains($0.id) } ?? false
            let key = TelemetryArtKey("pila.path", ints: [Int(truncatingIfNeeded: layout.geometryDigest), showOrb ? 1 : 0],
                                      theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height) { context, _ in
                draw(layout, in: context, orb: showOrb)
            }
            if let candidate, let last = layout.nodes.last {
                PilaOrb(candidate: candidate, role: .focalLamp).position(last.point)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func draw(_ layout: PilaHalftonePathLayout, in context: CGContext, orb: Bool) {
        let p = theme.pila
        func ink(_ color: Color) -> CGColor { resolveCGColor(color, isDark: theme.isDark) }
        let background = ink(p.inkWhisper)
        let sparse = NSColor(p.halftoneSparse).usingColorSpace(.sRGB)!
        let dense = NSColor(p.halftoneDense).usingColorSpace(.sRGB)!
        context.setFillColorSpace(agySRGBColorSpace)
        let frontier = orb ? layout.nodes.last : nil
        for dot in layout.dots {
            // Let the paper show through beneath the focal light. Dense blue-grey
            // dots otherwise join its low-opacity fringe and distort the silhouette.
            if let frontier {
                let underLamp = hypot(dot.x - frontier.x, dot.y - frontier.y) <= PilaOrbRole.focalLamp.outerDiameter / 2
                context.setAlpha(underLamp ? 0.35 : 1)
            }
            let t = dot.density
            if dot.diameter == 1 {
                context.setFillColor(background)
            } else {
                context.setFillColor(red: sparse.redComponent * (1 - t) + dense.redComponent * t,
                                     green: sparse.greenComponent * (1 - t) + dense.greenComponent * t,
                                     blue: sparse.blueComponent * (1 - t) + dense.blueComponent * t, alpha: 1)
            }
            context.fillEllipse(in: pilaCircle(dot.x, dot.y, dot.diameter))
        }
        context.setAlpha(1)
        guard let first = layout.nodes.first else { return }
        context.setLineWidth(2.5)
        context.setLineJoin(.round)
        context.setStrokeColor(ink(p.pathWhite))
        context.move(to: first.point)
        for node in layout.nodes.dropFirst() { context.addLine(to: node.point) }
        context.strokePath()
        for node in layout.nodes.dropLast(orb ? 1 : 0) {
            context.setFillColor(ink(p.pathWhite))
            context.fillEllipse(in: pilaCircle(node.x, node.y, 7))
            context.setFillColor(ink(p.inkSolid))
            context.fillEllipse(in: pilaCircle(node.x, node.y, 2.5))
        }
    }
}

// MARK: - S5 · Daily inspection

struct PilaBarcode: View {
    let layout: PilaBarcodeLayout
    var candidate: PilaOrbCandidate?
    var accentIndex: Int? = nil
    var accentColor: Color? = nil
    var accentFaceId: String? = nil
    var accentSemantic: String? = nil
    var showsAverage = false
    var activeKeys: Set<String> = []
    var selectedDayKey: String?
    var onInspect: ((PilaBarcodeLayout.Slot?) -> Void)?
    var onSelect: ((PilaBarcodeLayout.Slot) -> Void)?
    var readout: ((PilaBarcodeLayout.Slot) -> String)?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStatic
    @FocusState private var focused: Bool
    @State private var inspection = PilaBarcodeInspection()

    /// Measure the same string and face used by the SwiftUI axis. Also covers
    /// first and last slots inserted by a sparse calendar projection.
    static func labelWidths(for inputs: [PilaCalendarBarInput], language: AppLanguage) -> [String: Double] {
        let font = PilaType.label.nsFont(language: language)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: PilaType.label.tracking]
        var widths = [String: Double]()
        for input in inputs {
            widths[input.dayKey] = ceil((PilaBarcodeLayout.dayLabel(input.dayOfMonth) as NSString).size(withAttributes: attrs).width)
        }
        return widths
    }

    private var current: PilaBarcodeLayout.Slot? {
        for key in [inspection.target, selectedDayKey].compactMap({ $0 }) {
            if let slot = layout.slot(dayKey: key), slot.state != .future { return slot }
        }
        return layout.todaySlot ?? layout.peakSlot ?? layout.slots.first { $0.state != .future }
    }

    private func update(_ change: (inout PilaBarcodeInspection) -> Void) {
        var next = inspection
        change(&next)
        guard next != inspection else { return }
        inspection = next
        onInspect?(next.target.flatMap { layout.slot(dayKey: $0) })
    }

    private func step(_ direction: Int) {
        guard let current else { return }
        var index = current.index + direction
        while layout.slots.indices.contains(index) {
            let slot = layout.slots[index]
            if slot.state != .future {
                update { $0.inspect(slot.dayKey) }
                return
            }
            index += direction
        }
    }

    private var accessibilityText: String {
        guard let current else { return loc("noData") }
        if let readout { return readout(current) }
        let value = current.state == .missing ? loc("pilaMissing") : String(current.value)
        let cliff = current.cliffY == nil ? "" : " · " + loc("pilaCliff")
        return current.dayKey + " · " + value + cliff
    }

    var body: some View {
        if isStatic {
            artwork.accessibilityHidden(true)
        } else {
            Button {
                if let current { onSelect?(current) }
            } label: { artwork }
                .buttonStyle(.plain)
                .focused($focused)
                .focusedValue(\.pilaChartFocus, .barcode)
                .overlay {
                    // Pointer selection uses a cell, keyboard activation uses the current day.
                    Color.clear.contentShape(Rectangle()).onTapGesture { point in
                        guard let slot = layout.hitTest(x: point.x) else { return }
                        focused = true
                        update { $0.hover(slot.dayKey) }
                        onSelect?(slot)
                    }
                }
                .onContinuousHover { phase in
                    switch phase {
                    case let .active(point): update { $0.hover(layout.hitTest(x: point.x)?.dayKey) }
                    case .ended: update { $0.hover(nil) }
                    }
                }
                .onMoveCommand { direction in
                    if direction == .left { step(-1) }
                    if direction == .right { step(1) }
                }
                .onExitCommand { focused = false }
                .onChange(of: focused) { if !$0 { update { $0.inspect(nil) } } }
                .accessibilityAction { if let current { onSelect?(current) } }
                .onDisappear { update { $0 = .init() } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: accessibilityText))
                .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
        }
    }

    private var highlight: PilaBarcodeLayout.Slot? {
        guard let day = inspection.target ?? selectedDayKey, let slot = layout.slot(dayKey: day),
              slot.state != .future else { return nil }
        return slot
    }

    private struct Accent {
        let slot: PilaBarcodeLayout.Slot
        let color: CGColor
        let rect: CGRect
    }

    private var accent: Accent? {
        guard let accentIndex, let accentColor, let slot = layout.solidSlot(at: accentIndex) else { return nil }
        let focus = layout.hasFocusedOverlay
        let rect = CGRect(x: slot.centerX - slot.width / 2, y: focus ? slot.focusedTopY : slot.topY,
                          width: slot.width, height: focus ? slot.focusedHeight : slot.height)
        return Accent(slot: slot, color: resolveCGColor(accentColor, isDark: theme.isDark),
                      rect: focus ? rect.insetBy(dx: 0.75, dy: 0.75) : rect)
    }

    private var artwork: some View {
        let band = layout.plotHeight + layout.markerBandHeight
        let accent = self.accent
        let accentKey = accent.map { [$0.slot.index] + pilaRGBA($0.color) } ?? []
        let key = TelemetryArtKey("pila.barcode", ints: [Int(truncatingIfNeeded: layout.geometryDigest),
            Int(truncatingIfNeeded: layout.focusDigest), layout.hasFocusedOverlay ? 1 : 0, showsAverage ? 1 : 0] + accentKey,
            strings: activeKeys.sorted(), theme: theme.cacheKey)
        return ZStack(alignment: .topLeading) {
            CachedCGTelemetryArtwork(key: key, width: layout.availableWidth, height: band) { context, _ in
                if showsAverage {
                    context.setFillColor(resolveCGColor(theme.pila.inkWhisper, isDark: theme.isDark))
                    for y in layout.averageYs {
                        for x in stride(from: 0.5, to: layout.activeSpanMaxX, by: 3) {
                            context.fillEllipse(in: pilaCircle(x, y, 0.9))
                        }
                    }
                }
                for slot in layout.slots {
                    context.setAlpha(activeKeys.isEmpty || activeKeys.contains(slot.dayKey) ? 1 : 0.35)
                    draw(slot, context: context, accent: accent)
                }
            }
            .opacity(highlight == nil ? 1 : 0.35)
            if let slot = highlight {
                Canvas { context, _ in
                    context.withCGContext { draw(slot, context: $0, accent: accent) }
                }
                .frame(width: layout.availableWidth, height: band)
            }
            ForEach(layout.labels, id: \.index) { label in
                PilaType.label.text(PilaBarcodeLayout.dayLabel(layout.slots[label.index].dayOfMonth), language: loc.language)
                    .foregroundStyle(theme.pila.inkMuted).fixedSize().position(x: label.centerX, y: band + 8.5)
            }
            if isStatic, let accent {
                GeometryReader { proxy in
                    let origin = proxy.frame(in: .global).origin
                    let face = accentFaceId ?? candidate?.faceId ?? "barcode"
                    Color.clear.preference(key: PilaAccentRegistry.self, value: [
                        .init(id: face + "." + accent.slot.dayKey, faceId: face, semantic: accentSemantic ?? "barcode",
                              rect: accent.rect.offsetBy(dx: origin.x, dy: origin.y))
                    ])
                }
            }
            if let candidate, let peak = layout.peakSlot {
                PilaOrb(candidate: candidate, size: .inline).position(x: peak.centerX, y: peak.topY)
            }
        }
        .frame(width: layout.availableWidth, height: band + (layout.labels.isEmpty ? 0 : 17), alignment: .topLeading)
    }

    private func draw(_ slot: PilaBarcodeLayout.Slot, context: CGContext, accent: Accent?) {
        let p = theme.pila
        func color(_ color: Color) -> CGColor { resolveCGColor(color, isDark: theme.isDark) }
        func bar(_ y: Double, _ height: Double, inset: Double = 0, outline: Bool = false) {
            guard height > 2 * inset else { return }
            let rect = CGRect(x: slot.centerX - slot.width / 2, y: y, width: slot.width, height: height)
                .insetBy(dx: inset, dy: inset)
            let r = min(rect.width, rect.height) / 2
            if !outline, let accent, accent.slot.index == slot.index {
                context.setFillColor(accent.color)
            } else {
                context.setFillColor(color(p.inkSolid))
            }
            context.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
            context.drawPath(using: outline ? .stroke : .fill)
        }
        context.setLineWidth(0.75)
        context.setStrokeColor(color(p.inkFaint))
        context.setFillColor(color(p.ink))
        switch slot.state {
        case .value:
            bar(slot.topY, slot.height, outline: layout.hasFocusedOverlay)
            if layout.hasFocusedOverlay { bar(slot.focusedTopY, slot.focusedHeight, inset: 0.75) }
        case .zero: context.fillEllipse(in: pilaCircle(slot.centerX, layout.axisY, 2))
        case .missing: context.strokeEllipse(in: pilaCircle(slot.centerX, layout.axisY, 3))
        case .future:
            context.setFillColor(color(p.inkWhisper))
            context.fillEllipse(in: pilaCircle(slot.centerX, layout.axisY, 1.2))
        }
        if let y = slot.todayY {
            context.setFillColor(color(p.ink))
            context.fillEllipse(in: pilaCircle(slot.centerX, y, 3))
        }
        if let y = slot.cliffY { context.strokeEllipse(in: pilaCircle(slot.centerX, y, 4)) }
    }
}

// MARK: - S6–S9

struct PilaHatchTrack: View {
    var fraction: Double?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Canvas { context, size in
            let layout = PilaHatchTrackLayout.build(width: size.width, fraction: fraction)
            var strokes = Path()
            for line in layout.lines {
                strokes.move(to: line.start.point)
                strokes.addLine(to: line.end.point)
            }
            context.stroke(strokes, with: .color(theme.pila.inkWhisper), lineWidth: 0.9)
            if let x = layout.boundaryX {
                var mask = context
                mask.clip(to: Path(CGRect(x: 0, y: 0, width: x, height: size.height)))
                mask.stroke(strokes, with: .color(theme.pila.inkSolid), lineWidth: 0.9)
                let edge = min(max(x, 0.375), max(0.375, size.width - 0.375))
                context.fill(Path(CGRect(x: edge - 0.375, y: 0, width: 0.75, height: size.height)),
                             with: .color(theme.pila.ink))
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}

struct PilaDotNumerals: View {
    private let text: String
    private let unit: String?
    private let dial: PilaDotNumeralLayout?
    private let stamp: PilaDotStampFont.Layout?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    init(_ text: String, unit: String? = nil) {
        self.text = text.replacingOccurrences(of: "-", with: "−")
        self.unit = unit
        dial = nil
        stamp = nil
    }

    init(stamp: String) {
        text = stamp
        unit = nil
        dial = nil
        self.stamp = PilaDotStampFont.glyphPoints(for: stamp)
    }

    init(layout: PilaDotNumeralLayout) {
        text = String(layout.value) + (layout.percentDots.isEmpty ? "" : "%")
        unit = nil
        dial = layout
        stamp = nil
    }

    var body: some View {
        Group {
            if let dial {
                Canvas { context, _ in
                    for dot in dial.digitDots {
                        context.fill(Path(ellipseIn: pilaCircle(dot.x, dot.y, dot.diameter)), with: .color(theme.pila.ink))
                    }
                    for dot in dial.percentDots {
                        context.fill(Path(ellipseIn: pilaCircle(dot.x, dot.y, dot.diameter)), with: .color(theme.pila.inkFaint))
                    }
                }.frame(width: dial.dialDiameter, height: dial.dialDiameter)
            } else if let stamp {
                Canvas { context, _ in
                    for point in stamp.points {
                        let x = (Double(point.col) + 0.5) * 1.6
                        let y = (Double(point.row) + 0.5) * 1.6
                        context.fill(Path(ellipseIn: pilaCircle(x, y, 1.1)), with: .color(theme.pila.inkFaint))
                    }
                }.frame(width: Double(stamp.width) * 1.6, height: 11.2)
            } else {
                let layout = PilaDotStampFont.kpiLayout(for: text)
                HStack(alignment: .bottom, spacing: 5) {
                    Canvas { context, _ in
                        for point in layout.points {
                            context.fill(Path(ellipseIn: pilaCircle(point.x, point.y, layout.dotDiameter)),
                                         with: .color(theme.pila.ink))
                        }
                    }.frame(width: layout.width, height: layout.height)
                    if let unit {
                        PilaType.kpiUnit.text(PilaType.uppercase(unit, language: loc.language), language: loc.language)
                            .foregroundStyle(theme.pila.ink).fixedSize()
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text + (unit.map { " " + $0 } ?? "")))
    }
}

struct PilaDotRing: View {
    let layout: PilaDotRingDialLayout
    var diameter: CGFloat = 128
    var candidate: PilaOrbCandidate?
    var showsNumeral = true
    @Environment(\.agyTheme) private var theme

    var body: some View {
        ZStack {
            Canvas { context, _ in
                let metrics = PilaDotRingDialLayout.Metrics(dialDiameter: diameter)
                for dot in layout.dots {
                    let filled = dot.fillFraction > 0
                    let d = metrics.dotDiameter(fillFraction: dot.fillFraction)
                    let rect = pilaCircle(dot.xNorm * diameter, dot.yNorm * diameter, d)
                    context.fill(Path(ellipseIn: rect), with: .color(filled ? theme.pila.ink : theme.pila.inkWhisper))
                }
                if let expected = layout.expectedMarkerPoint {
                    let rect = pilaCircle(expected.x * diameter, expected.y * diameter, metrics.markerDiameter)
                    context.stroke(Path(ellipseIn: rect), with: .color(theme.pila.inkMuted), lineWidth: metrics.markerStroke)
                }
            }
            if showsNumeral { PilaDotNumerals(layout: layout.numeralLayout(dialDiameter: diameter)) }
            if let candidate, let index = layout.lastFilledDotIndex {
                let dot = layout.dots[index]
                PilaOrb(candidate: candidate, role: .focalLamp).position(x: dot.xNorm * diameter, y: dot.yNorm * diameter)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

struct PilaDotScale: View {
    let fraction: Double
    var dotCount = 20
    var tick: Double?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        Canvas { context, size in
            let count = dotCount == 40 ? 40 : 20
            let amount = min(1, max(0, fraction)) * Double(count)
            let step = (size.width - 4) / CGFloat(count - 1)
            for i in 0..<count {
                let part = min(1, max(0, amount - Double(i)))
                let d = part > 0 ? (count == 40 ? 2.7 : 3.2) * sqrt(part) : (count == 40 ? 2.5 : 1.6)
                let circle = pilaCircle(2 + CGFloat(i) * step, size.height / 2, d)
                context.fill(Path(ellipseIn: circle), with: .color(part > 0 ? theme.pila.ink : theme.pila.inkWhisper))
            }
            if let tick, tick.isFinite {
                let x = 2 + max(0, size.width - 4) * min(1, max(0, tick))
                context.fill(Path(CGRect(x: x - 0.45, y: 0, width: 0.9, height: size.height)), with: .color(theme.pila.ink))
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

// MARK: - State cards. Pass the clock sample from the owning business clock.

struct PilaStateCard: View {
    enum State {
        case empty, filtered, signedOut, stale, network, cooldown(retryAt: Date?, now: Date), unobserved
        case legacy(PilaDotGlyphKind)

        var glyph: PilaDotGlyphKind {
            switch self {
            case .empty, .filtered: return .directory
            case .signedOut, .stale: return .flag
            case .network, .unobserved: return .signal
            case .cooldown: return .hourglass
            case .legacy(let glyph): return glyph
            }
        }
    }

    let state: State
    let title: String
    let description: String?
    let actionTitle: String?
    let action: (() -> Void)?
    let candidate: PilaOrbCandidate?
    let faceId: String
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    init(state: State, title: String, description: String? = nil, actionTitle: String? = nil,
         candidate: PilaOrbCandidate? = nil, faceId: String = "state", action: (() -> Void)? = nil) {
        self.state = state
        self.title = title
        self.description = description
        self.actionTitle = actionTitle
        self.candidate = candidate
        self.faceId = candidate?.faceId ?? faceId
        self.action = action
    }

    init(glyph: PilaDotGlyphKind = .directory, title: String, description: String? = nil,
         onRetry: (() -> Void)? = nil) {
        self.init(state: .legacy(glyph), title: title, description: description, action: onRetry)
    }

    private var remainingMinutes: Int? {
        guard case .cooldown(let retryAt?, let now) = state, retryAt > now else { return nil }
        return Int(ceil(retryAt.timeIntervalSince(now) / 60))
    }

    private var linkTitle: String {
        if let actionTitle { return actionTitle }
        switch state {
        case .signedOut: return loc("pilaLoginInfo")
        case .stale: return loc("pilaRefresh")
        default: return loc("retry")
        }
    }

    private var reason: PilaType {
        switch state {
        case .empty, .filtered, .legacy: return .quiet
        case .unobserved: return .label
        default: return .value
        }
    }

    var body: some View {
        PilaCard(tone: .cool, faceId: faceId) {
            HStack(alignment: .top, spacing: 12) {
                PilaDotGlyph(kind: state.glyph, size: 24)
                VStack(alignment: .leading, spacing: 6) {
                    if case .unobserved = state {
                        PilaType.value.text(loc("pilaAwaitingTurn"), language: loc.language)
                    } else {
                        PilaType.title.text(title, language: loc.language)
                            .lineLimit(2).truncationMode(.middle).help(title)
                    }
                    if let description {
                        reason.text(reason == .label ? PilaType.uppercase(description, language: loc.language) : description,
                                    language: loc.language)
                            .foregroundStyle(reason == .label ? theme.pila.inkMuted :
                                (reason == .quiet ? theme.pila.inkQuiet : theme.pila.ink))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    switch state {
                    case .network: PilaAlertKey(text: loc("pilaNetworkAlert"))
                    case .cooldown:
                        PilaAlertKey(text: remainingMinutes.map { String(format: loc("pilaRateMinutes"), $0) }
                                     ?? loc("pilaRateLimited"))
                    default: EmptyView()
                    }
                    if let action, remainingMinutes == nil {
                        PilaLink(title: linkTitle, action: action)
                    }
                }
                Spacer(minLength: 0)
                if let candidate {
                    switch state {
                    case .network, .cooldown: PilaOrb(candidate: candidate)
                    default: EmptyView()
                    }
                }
            }
            .foregroundStyle(theme.pila.ink)
        }
    }
}

struct PilaSkeletonCard: View {
    var title: String?
    var labels: [String] = []
    var faceId = "loading"
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaCard(tone: .cool, faceId: faceId) {
            VStack(alignment: .leading, spacing: 12) {
                PilaType.label.text(loc("pilaLoadingLabel"), language: loc.language)
                    .foregroundStyle(theme.pila.inkMuted)
                    .accessibilityLabel(Text(verbatim: title ?? loc("pilaLoading")))
                VStack(spacing: 0) {
                    ForEach(0..<(labels.isEmpty ? 3 : labels.count), id: \.self) { i in
                        HStack(spacing: 0) {
                            if !labels.isEmpty {
                                PilaType.label.text(PilaType.uppercase(labels[i], language: loc.language), language: loc.language)
                                    .foregroundStyle(theme.pila.inkMuted).frame(width: 104, alignment: .leading)
                            }
                            PilaHatchTrack()
                                .frame(maxWidth: labels.isEmpty ? 248 : .infinity)
                        }.frame(height: 17)
                    }
                }
            }
        }
    }
}
