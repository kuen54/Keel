import AppKit
import CoreGraphics
import QuartzCore
import SwiftUI

struct GlyphVectorShape: Shape {
    let kind: GlyphVisualKind

    func path(in rect: CGRect) -> SwiftUI.Path {
        switch kind {
        case .keel: return KeelLogo.swiftUIPath(in: rect)
        case .agent(let source): return AgentSourceGlyph.swiftUIPath(for: source, in: rect)
        }
    }
}

struct AgentGlyphMotionView: View {
    let kind: GlyphVisualKind
    let isBusy: Bool
    var dot: LogoStatusDot = .none
    var isActive = true
    var size: CGFloat = 14
    var color: Color?
    var glowColor: Color?
    var dotSize: CGFloat = 4.5
    var isVisible = true
    var reduceMotion: Bool?

    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var isPanelVisible
    @Environment(\.telemetryReduceMotion) private var envReduceMotion
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion

    private func dotColor(_ dot: LogoStatusDot) -> Color? {
        switch dot {
        case .none: return nil
        case .errorRed: return theme.signalRed
        case .waitingAmber: return theme.signalAmber
        case .doneUnseenGreen: return theme.signalGreen
        }
    }

    var body: some View {
        let visible = isVisible && isPanelVisible && !isStaticRender
        let reduced = reduceMotion ?? (envReduceMotion || accessibilityReduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let state = GlyphVisualState.resolve(kind: kind, isBusy: isBusy && visible, dot: dot,
                                             reduceMotion: reduced || isStaticRender, isActive: isActive)
        let ink = color ?? (state.isDimmed ? theme.inkMuted.opacity(0.42) : theme.inkPrimary)
        Group {
            if visible && state.mode != .idle {
                AgentGlyphMotionRepresentable(kind: kind, state: state, size: size, ink: ink,
                                              glow: glowColor ?? theme.accent)
            } else {
                GlyphVectorShape(kind: kind).fill(ink)
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .topTrailing) {
            if let tint = dotColor(state.dot) {
                Circle().fill(tint)
                    .frame(width: dotSize, height: dotSize)
                    .overlay(Circle().stroke(Color.black.opacity(theme.isDark ? 0.65 : 0.45), lineWidth: 0.75))
                    .offset(x: dotSize * 0.30, y: -dotSize * 0.30)
            }
        }
    }
}

private struct AgentGlyphMotionRepresentable: NSViewRepresentable {
    let kind: GlyphVisualKind
    let state: GlyphVisualState
    let size: CGFloat
    let ink: Color
    let glow: Color

    func makeNSView(context: Context) -> AgentGlyphMotionNSView {
        let view = AgentGlyphMotionNSView(size: size)
        view.configure(kind: kind, state: state, size: size, ink: ink, glow: glow)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AgentGlyphMotionNSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    func updateNSView(_ view: AgentGlyphMotionNSView, context: Context) {
        view.configure(kind: kind, state: state, size: size, ink: ink, glow: glow)
    }

    static func dismantleNSView(_ view: AgentGlyphMotionNSView, coordinator: ()) {
        view.stopAllAnimations()
    }
}

final class AgentGlyphMotionNSView: NSView {
    private static let noActions: [String: CAAction] = Dictionary(uniqueKeysWithValues:
        ["bounds", "position", "anchorPoint", "path", "fillColor", "opacity", "transform", "hidden",
         "contents", "contentsScale", "mask", "sublayers", "colors", "locations", "startPoint",
         "endPoint", "type", "onOrderIn", "onOrderOut"].map { ($0, NSNull() as CAAction) })

    private func withoutImplicitActions(_ update: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        update()
    }

    private let base = CAShapeLayer()
    private let overlay = CALayer()
    private let stencil = CAShapeLayer()
    private let wave = CAGradientLayer()
    private var layers: [CALayer] { [layer, base, overlay, stencil, wave].compactMap { $0 } }
    private var glyphSize: CGFloat
    private var kind: GlyphVisualKind?
    private var appliedMode: GlyphMotionMode = .idle
    private var dimmed = false
    private var ink = Color.primary
    private var glow = Color.accentColor
    private var animationsInstalled = false

    var activeAnimationCount: Int { layers.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) } }
    var isOverlayVisible: Bool { !overlay.isHidden }
    override var isFlipped: Bool { false }
    override var intrinsicContentSize: NSSize { NSSize(width: glyphSize, height: glyphSize) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(size: CGFloat) {
        glyphSize = size
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        withoutImplicitActions {
            for item in layers { item.actions = Self.noActions }
            layer?.addSublayer(base)
            layer?.addSublayer(overlay)
            overlay.mask = stencil
            overlay.addSublayer(wave)
            overlay.isHidden = true
        }
        syncScale()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { stopAllAnimations() }

    func stopAllAnimations() {
        withoutImplicitActions {
            overlay.isHidden = true
            for item in layers { item.removeAllAnimations() }
        }
        animationsInstalled = false
    }

    override func removeFromSuperview() {
        stopAllAnimations()
        super.removeFromSuperview()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stopAllAnimations() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncScale()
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

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncScale()
    }

    private func syncScale() {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        withoutImplicitActions { for item in layers { item.contentsScale = scale } }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        withoutImplicitActions { updateColors() }
    }

    func configure(kind: GlyphVisualKind, state: GlyphVisualState, size: CGFloat, ink: Color, glow: Color) {
        let sizeChanged = abs(glyphSize - size) > 0.01 || (glyphSize > 0) != (size > 0)
        let geometryChanged = self.kind != kind || sizeChanged
        let modeChanged = appliedMode != state.mode
        if geometryChanged || modeChanged { stopAllAnimations() }
        if sizeChanged {
            glyphSize = size
            invalidateIntrinsicContentSize()
        }
        self.kind = kind
        appliedMode = state.mode
        dimmed = state.isDimmed
        self.ink = ink
        self.glow = glow
        withoutImplicitActions {
            if geometryChanged {
                let full = CGRect(x: 0, y: 0, width: glyphSize, height: glyphSize)
                for item in [base, overlay, stencil, wave] {
                    item.bounds = full
                    item.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                    item.position = CGPoint(x: full.midX, y: full.midY)
                }
                switch kind {
                case .keel: base.path = KeelLogo.cgPath(in: full, flippedForCoreAnimation: true)
                case .agent(let source):
                    base.path = AgentSourceGlyph.cgPath(for: source, in: full, flippedForCoreAnimation: true)
                }
                // Only the gradient moves. Its parent mask stays in glyph coordinates.
                stencil.path = base.path
            }
            if modeChanged { configureWave() }
            updateColors()
        }
        updateAnimations()
    }

    private func configureWave() {
        wave.type = .axial
        switch appliedMode {
        case .keelRelayPulse:
            wave.startPoint = CGPoint(x: 0, y: 0.5)
            wave.endPoint = CGPoint(x: 1, y: 0.5)
            wave.locations = [0.38, 0.46, 0.5, 0.54, 0.62]
        case .agySheen:
            wave.startPoint = CGPoint(x: 0.35, y: 0)
            wave.endPoint = CGPoint(x: 0.65, y: 1)
            wave.locations = [0.29, 0.44, 0.5, 0.56, 0.71]
        case .claudeRadiate:
            wave.type = .radial
            wave.startPoint = CGPoint(x: 0.5, y: 0.5)
            wave.endPoint = CGPoint(x: 1, y: 1)
            wave.locations = [0.32, 0.48, 0.62, 0.75, 0.96]
        default: break
        }
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            base.fillColor = NSColor(ink).cgColor
            let radial = appliedMode == .claudeRadiate
            let tint = dimmed ? NSColor(white: radial ? 0.83 : 0.96, alpha: radial ? 0.40 : 0.42) : NSColor(glow)
            let peak = tint.usingColorSpace(.sRGB)?.cgColor ?? tint.cgColor
            let edge = peak.copy(alpha: 0)!
            let shoulder = peak.copy(alpha: peak.alpha * 0.45)!
            wave.colors = [edge, shoulder, peak, shoulder, edge]
        }
    }

    private func updateAnimations() {
        guard glyphSize > 0, window != nil, !isHiddenOrHasHiddenAncestor, appliedMode != .idle else {
            stopAllAnimations()
            return
        }
        guard !animationsInstalled else { return }
        let size = glyphSize
        let smooth = CAMediaTimingFunction(name: .easeInEaseOut)
        let linear = CAMediaTimingFunction(name: .linear)

        func install(_ animation: CAAnimation, on target: CALayer, duration: Double, timing: CAMediaTimingFunction) {
            if let group = animation as? CAAnimationGroup {
                for child in group.animations ?? [] { child.duration = duration }
            }
            animation.duration = duration
            animation.timingFunction = timing
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            withoutImplicitActions {
                overlay.isHidden = target !== wave
                target.add(animation, forKey: "glyphMotion")
            }
        }

        switch appliedMode {
        case .idle: return
        case .keelRelayPulse:
            let travel = CAKeyframeAnimation(keyPath: "position.x")
            travel.values = [size * 0.30, size * 0.47, size * 0.96, size * 0.96]
            // First 9% of the two-second cycle hands off across the gap.
            travel.keyTimes = [0, 0.09, 0.38, 1]
            travel.timingFunctions = [smooth, smooth, linear]
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 0.6, 0.55, 0, 0]
            fade.keyTimes = [0, 0.045, 0.23, 0.38, 1]
            let pulse = CAAnimationGroup()
            pulse.animations = [travel, fade]
            install(pulse, on: wave, duration: 2, timing: linear)
        case .agySheen:
            let sheen = CABasicAnimation(keyPath: "position.y")
            sheen.fromValue = -size * 0.45
            sheen.toValue = size * 1.45
            install(sheen, on: wave, duration: 1.8, timing: linear)
        case .codexSpin:
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            install(spin, on: base, duration: 5.2, timing: linear)
        case .claudeRadiate:
            let expand = CABasicAnimation(keyPath: "transform.scale")
            expand.fromValue = 0.15
            expand.toValue = 1.45
            expand.timingFunction = CAMediaTimingFunction(name: .easeOut)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 0.90, 0]
            fade.keyTimes = [0, 0.12, 0.62, 1]
            let ring = CAAnimationGroup()
            ring.animations = [expand, fade]
            install(ring, on: wave, duration: 2, timing: linear)
        case .reducedBreathe:
            let breathe = CABasicAnimation(keyPath: "opacity")
            breathe.fromValue = 0.62
            breathe.toValue = 1
            breathe.autoreverses = true
            install(breathe, on: base, duration: 1.3, timing: smooth)
        }
        animationsInstalled = true
    }
}
