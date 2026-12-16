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
                AgentGlyphMotionRepresentable(kind: kind, state: state, size: size, ink: ink)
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

    func makeNSView(context: Context) -> AgentGlyphMotionNSView {
        let view = AgentGlyphMotionNSView(size: size)
        view.configure(kind: kind, state: state, size: size, ink: ink)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AgentGlyphMotionNSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    func updateNSView(_ view: AgentGlyphMotionNSView, context: Context) {
        view.configure(kind: kind, state: state, size: size, ink: ink)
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

    private let shadowLayer = CAShapeLayer()
    private let container = CALayer()
    private let base = CAShapeLayer()
    private let armsBase = CAShapeLayer()
    private let overlay = CALayer()
    private let stencil = CAShapeLayer()
    private let wave = CAGradientLayer()
    private let armsOverlay = CALayer()
    private let armsStencil = CAShapeLayer()
    private let armsWave = CAGradientLayer()
    private var layers: [CALayer] {
        [shadowLayer, container, base, armsBase, overlay, stencil, wave, armsOverlay, armsStencil, armsWave]
    }
    private var glyphSize: CGFloat
    private var kind: GlyphVisualKind?
    private var appliedMode: GlyphMotionMode = .idle
    private var dimmed = false
    private var ink = Color.primary
    private var animationsInstalled = false

    var activeAnimationCount: Int { layers.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) } }
    var isOverlayVisible: Bool { !overlay.isHidden || !armsOverlay.isHidden }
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
            layer?.masksToBounds = false
            container.masksToBounds = false
            layer?.addSublayer(shadowLayer)
            layer?.addSublayer(container)
            container.addSublayer(base)
            container.addSublayer(armsBase)
            for (host, mask, gradient) in [(overlay, stencil, wave), (armsOverlay, armsStencil, armsWave)] {
                host.mask = mask
                host.addSublayer(gradient)
                host.isHidden = true
                container.addSublayer(host)
            }
            shadowLayer.isHidden = true
            armsBase.isHidden = true
        }
        syncScale()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { stopAllAnimations() }

    func stopAllAnimations() {
        withoutImplicitActions {
            overlay.isHidden = true
            armsOverlay.isHidden = true
            shadowLayer.isHidden = true
            for item in layers {
                item.removeAllAnimations()
                item.transform = CATransform3DIdentity
                item.opacity = 1
            }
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

    func configure(kind: GlyphVisualKind, state: GlyphVisualState, size: CGFloat, ink: Color) {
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
        withoutImplicitActions {
            if geometryChanged || modeChanged {
                let full = CGRect(x: 0, y: 0, width: glyphSize, height: glyphSize)
                for item in layers {
                    item.bounds = full
                    item.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                    item.position = CGPoint(x: full.midX, y: full.midY)
                }
                armsBase.isHidden = kind != .keel
                switch kind {
                case .keel:
                    base.path = KeelLogo.spineCGPath(in: full, flippedForCoreAnimation: true)
                    armsBase.path = KeelLogo.armsCGPath(in: full, flippedForCoreAnimation: true)
                    armsStencil.path = armsBase.path
                case .agent(let source):
                    base.path = AgentSourceGlyph.cgPath(for: source, in: full, flippedForCoreAnimation: true)
                }
                stencil.path = base.path
                configureWave()
            }
            updateColors()
        }
        updateAnimations()
    }

    private func configureWave() {
        wave.type = .axial
        wave.startPoint = CGPoint(x: 0.5, y: 0)
        wave.endPoint = CGPoint(x: 0.5, y: 1)
        switch appliedMode {
        case .keelRelayPulse:
            wave.locations = [0.29, 0.43, 0.5, 0.57, 0.71]
            armsWave.locations = wave.locations
            armsWave.startPoint = CGPoint(x: 0, y: 0.5)
            armsWave.endPoint = CGPoint(x: 1, y: 0.5)
        case .agySheen:
            wave.locations = [0, 0.35, 0.5, 0.65, 1]
            wave.bounds.size.height = glyphSize * 0.76
            let height = max(1.3, glyphSize * 0.085)
            let rect = CGRect(x: 0, y: 0, width: glyphSize * 0.28, height: height)
            shadowLayer.bounds = rect
            shadowLayer.position = CGPoint(x: glyphSize * 0.5, y: glyphSize * 0.22)
            shadowLayer.path = CGPath(roundedRect: rect, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
        case .claudeRadiate:
            wave.type = .radial
            wave.startPoint = CGPoint(x: 0.5, y: 0.5)
            wave.endPoint = CGPoint(x: 1, y: 1)
            wave.locations = [0.32, 0.5, 0.64, 0.78, 0.98]
        default: break
        }
    }

    private static func highlight(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat,
                                  _ alpha: CGFloat, peak: CGFloat) -> [CGColor] {
        let edge = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0).cgColor
        let shoulder = NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha).cgColor
        let center = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: peak).cgColor
        return [edge, shoulder, center, shoulder, edge]
    }

    private static let ice = highlight(0.55, 0.92, 1, 0.82, peak: 0.98)
    private static let cyan = highlight(0.45, 0.88, 1, 0.85, peak: 0.95)
    private static let silver = highlight(0.85, 0.92, 1, 0.35, peak: 0.50)
    private static let warm = highlight(1, 0.84, 0.68, 0.80, peak: 0.96)
    private static let pale = highlight(0.85, 0.92, 1, 0.30, peak: 0.45)

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            base.fillColor = NSColor(ink).cgColor
            armsBase.fillColor = base.fillColor
            shadowLayer.fillColor = base.fillColor
            switch appliedMode {
            case .keelRelayPulse:
                wave.colors = Self.ice
                armsWave.colors = Self.ice
            case .agySheen: wave.colors = dimmed ? Self.silver : Self.cyan
            case .claudeRadiate: wave.colors = dimmed ? Self.pale : Self.warm
            default: break
            }
        }
    }

    private func updateAnimations() {
        guard glyphSize > 0, window != nil, !isHiddenOrHasHiddenAncestor, appliedMode != .idle else {
            stopAllAnimations()
            return
        }
        guard !animationsInstalled else { return }
        withoutImplicitActions { installAnimations() }
        animationsInstalled = true
    }

    private func installAnimations() {
        let size = glyphSize
        let smooth = CAMediaTimingFunction(name: .easeInEaseOut)
        let linear = CAMediaTimingFunction(name: .linear)

        // Install all tracks in one transaction so their phase boundaries agree.
        func track(_ target: CALayer, _ key: String, _ values: [CGFloat], _ times: [NSNumber],
                   duration: Double = 1.8, timing: CAMediaTimingFunction? = nil) {
            let animation = CAKeyframeAnimation(keyPath: key)
            animation.values = values
            animation.keyTimes = times
            animation.timingFunctions = Array(repeating: timing ?? linear, count: values.count - 1)
            animation.duration = duration
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            target.add(animation, forKey: key)
        }

        switch appliedMode {
        case .idle: return
        case .keelRelayPulse:
            // Fixed silhouettes keep the relay gap clear. Only the masked
            // gradients move, with a shared rest from 78% until the next cycle.
            base.opacity = 0.76
            armsBase.opacity = 0.76
            overlay.isHidden = false
            armsOverlay.isHidden = false
            let shoulder = size * (1 - KeelLogo.fulcrumYRatio)
            track(wave, "position.y", [size * 0.07, shoulder, shoulder], [0, 0.42, 1])
            track(wave, "opacity", [0, 1, 1, 0, 0], [0, 0.04, 0.36, 0.42, 1])
            track(armsWave, "position.x", [0.45, 0.45, 0.91, 0.91].map { size * $0 }, [0, 0.35, 0.78, 1])
            track(armsWave, "opacity", [0, 0, 1, 1, 0, 0], [0, 0.35, 0.41, 0.71, 0.78, 1])
            track(armsBase, "opacity", [0.76, 0.76, 1, 0.76, 0.76], [0, 0.35, 0.54, 0.78, 1], timing: smooth)
        case .agySheen:
            base.opacity = 0.84
            overlay.isHidden = false
            shadowLayer.isHidden = false
            let period = 2.2
            let times = (0...32).map { NSNumber(value: Double($0) / 32) }
            let phases = times.map { CGFloat(sin(2 * Double.pi * $0.doubleValue)) }
            track(container, "transform.translation.y", phases.map { size * 0.08 * $0 }, times, duration: period)
            track(container, "transform.scale", phases.map { 1 + 0.04 * $0 }, times, duration: period)
            track(shadowLayer, "transform.scale.x", [1, 0.65], [0, 1], duration: period)
            track(shadowLayer, "transform.translation.y", [0, -size * 0.16], [0, 1], duration: period)
            track(shadowLayer, "opacity", [0.75, 0], [0, 1], duration: period)
            track(wave, "position.y", [-size * 0.35, size * 1.35], [0, 1], duration: period)
        case .codexSpin:
            track(base, "transform.rotation.z", [0, -2 * .pi], [0, 1], duration: 4.6)
        case .claudeRadiate:
            base.opacity = 0.80
            overlay.isHidden = false
            track(wave, "transform.scale", [0.18, 1.42], [0, 1], timing: CAMediaTimingFunction(name: .easeOut))
            track(wave, "opacity", [0, 1, 0.95, 0], [0, 0.1, 0.65, 1])
            track(container, "transform.scale", [1, 1.055, 1], [0, 0.5, 1], timing: smooth)
        case .reducedBreathe:
            track(container, "opacity", [0.62, 1, 0.62], [0, 0.5, 1], duration: 2.6, timing: smooth)
        }
    }
}
