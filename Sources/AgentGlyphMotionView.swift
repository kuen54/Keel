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
         "contents", "contentsScale", "mask", "sublayers", "backgroundColor", "onOrderIn", "onOrderOut"].map { ($0, NSNull() as CAAction) })

    private func withoutImplicitActions(_ update: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        update()
    }

    private let container = CALayer()
    private let base = CAShapeLayer()
    private let armsBase = CAShapeLayer()
    private let revealLayer = CAShapeLayer()
    private let revealMask = CALayer()
    private let radialMask = CAShapeLayer()
    private var layers: [CALayer] { [container, base, armsBase, revealLayer, revealMask, radialMask] }
    private var glyphSize: CGFloat
    private var kind: GlyphVisualKind?
    private var appliedMode: GlyphMotionMode = .idle
    private var dimmed = false
    private var ink = Color.primary
    private var animationsInstalled = false

    var activeAnimationCount: Int { layers.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) } }
    var allInstalledAnimationsPersistOnCompletion: Bool {
        layers.allSatisfy { layer in
            (layer.animationKeys() ?? []).allSatisfy { layer.animation(forKey: $0)?.isRemovedOnCompletion == false }
        }
    }
    var isRevealLayerVisible: Bool { !revealLayer.isHidden }
    var revealMaskAnchorPoint: CGPoint? { revealLayer.mask?.anchorPoint }
    var armsAnchorPoint: CGPoint { armsBase.anchorPoint }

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
            layer?.addSublayer(container)
            container.addSublayer(base)
            container.addSublayer(armsBase)
            container.addSublayer(revealLayer)
            revealMask.backgroundColor = NSColor.white.cgColor
            radialMask.fillColor = NSColor.white.cgColor
            revealLayer.isHidden = true
            armsBase.isHidden = true
        }
        syncScale()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    deinit { stopAllAnimations() }

    func stopAllAnimations() {
        withoutImplicitActions {
            revealLayer.isHidden = true
            revealLayer.mask = nil
            let full = CGRect(x: 0, y: 0, width: glyphSize, height: glyphSize)
            for item in layers {
                item.removeAllAnimations()
                item.bounds = full
                item.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                item.position = CGPoint(x: full.midX, y: full.midY)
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
                stopAllAnimations()
                let full = base.bounds
                armsBase.isHidden = kind != .keel
                switch kind {
                case .keel:
                    base.path = KeelLogo.spineCGPath(in: full, flippedForCoreAnimation: true)
                    armsBase.path = KeelLogo.armsCGPath(in: full, flippedForCoreAnimation: true)
                case .agent(let source):
                    base.path = AgentSourceGlyph.cgPath(for: source, in: full, flippedForCoreAnimation: true)
                }
                revealLayer.path = base.path
                if appliedMode == .claudeRadiate {
                    radialMask.path = CGPath(ellipseIn: full, transform: nil)
                }
            }
            updateColors()
        }
        updateAnimations()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            base.fillColor = NSColor(ink).cgColor
            armsBase.fillColor = base.fillColor
            revealLayer.fillColor = base.fillColor
        }
    }

    private func updateAnimations() {
        guard glyphSize > 0, window != nil, !isHiddenOrHasHiddenAncestor, appliedMode != .idle else {
            stopAllAnimations()
            return
        }
        withoutImplicitActions {
            if !animationsInstalled {
                installAnimations()
                animationsInstalled = true
            }
            // Selection can change without restarting the running reveal.
            if isRevealLayerVisible { base.opacity = dimmed ? 0.16 : 0.24 }
        }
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
            let pivot = CGPoint(x: 0.45, y: 1 - KeelLogo.fulcrumYRatio)
            armsBase.anchorPoint = pivot
            armsBase.position = CGPoint(x: pivot.x * size, y: pivot.y * size)
            let times = (0...32).map { NSNumber(value: Double($0) / 32) }
            let angles = times.map { 2 * CGFloat.pi * CGFloat($0.doubleValue) }
            let sine = angles.map { sin($0) }
            track(base, "transform.translation.y", sine.map { 0.016 * size * $0 }, times)
            track(armsBase, "transform.translation.x", angles.map { -0.042 * size * (0.5 - 0.5 * cos($0)) }, times)
            track(armsBase, "transform.rotation.z", sine.map { 0.044 * $0 }, times)
        case .agySheen, .claudeRadiate:
            revealLayer.isHidden = false
            let times: [NSNumber] = [0, 0.62, 0.82, 1]
            if appliedMode == .agySheen {
                // The top edge in this unflipped view is at y = size.
                revealMask.anchorPoint = CGPoint(x: 0.5, y: 1)
                revealMask.position = CGPoint(x: size * 0.5, y: size)
                revealLayer.mask = revealMask
                track(revealMask, "transform.scale.y", [0, 1, 1, 1], times, duration: 1.9, timing: smooth)
            } else {
                revealLayer.mask = radialMask
                track(radialMask, "transform.scale", [0.08, 1.45, 1.45, 1.45], times,
                      duration: 1.9, timing: CAMediaTimingFunction(name: .easeOut))
            }
            track(revealLayer, "opacity", [1, 1, 1, 0], times, duration: 1.9, timing: smooth)
        case .codexSpin:
            track(base, "transform.rotation.z", [0, -2 * .pi], [0, 1], duration: 4.6)
        case .reducedBreathe:
            track(container, "opacity", [0.62, 1, 0.62], [0, 0.5, 1], duration: 2.6, timing: smooth)
        }
    }
}
