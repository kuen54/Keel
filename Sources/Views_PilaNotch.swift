import SwiftUI

struct PilaNotchEmpty: View {
    let title: String
    let reason: String?
    let action: (() -> Void)?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaCard(tone: .cool, faceId: "notch.empty") {
            HStack(spacing: 22) {
                PilaCrosshairField()
                VStack(alignment: .leading, spacing: 6) {
                    PilaType.title.text(title, language: loc.language).lineLimit(2)
                    if let reason {
                        PilaType.quiet.text(reason, language: loc.language)
                            .foregroundStyle(theme.pila.inkQuiet).fixedSize(horizontal: false, vertical: true)
                    }
                    if let action { PilaLink(title: loc("retry"), action: action) }
                }
            }
            .foregroundStyle(theme.pila.ink)
        }
    }
}

struct PilaCompactReading: View {
    let scope: CollapsedScopeBadge
    let value: String
    @Environment(\.agyTheme) private var theme

    private var code: String? {
        switch scope {
        case .none: nil
        case .icons(let sources): sources.map(\.badgeCode).joined(separator: "+")
        case .fraction(let selected, let total): "\(selected)/\(total)"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if let code { PilaType.label.text(code).foregroundStyle(theme.pila.inkMuted) }
            PilaType.value.text(value).foregroundStyle(theme.pila.ink)
        }.fixedSize()
    }
}

struct PilaCompactNotch: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var sessions: SessionStore
    @ObservedObject var vm: NotchViewModel
    let notchWidth, notchHeight: CGFloat
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic

    var body: some View {
        let tps = sessions.liveTPS.pilaPresentation
        let mode = NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: vm.activePresentation, liveTPS: tps)
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                PilaMarkedGlyph(kind: .keel, busy: sessions.keelLiveStatus.anyBusy)
                if let workspace = mode.leftWorkspace {
                    PilaType.value.text(workspace, language: loc.language)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 108, alignment: .leading)
                }
            }
            .padding(.leading, 8).padding(.trailing, 7)
            .background(GeometryReader { Color.clear.preference(key: NotchWingWidthsKey.self, value: [true: $0.size.width]) })
            Color.clear.frame(width: max(8, notchWidth))
            right(mode, tps: tps)
                .padding(.leading, 10).padding(.trailing, 14)
                .background(GeometryReader { Color.clear.preference(key: NotchWingWidthsKey.self, value: [false: $0.size.width]) })
        }
        .foregroundStyle(theme.pila.ink)
        .frame(height: max(24, notchHeight)).fixedSize()
    }

    @ViewBuilder private func right(_ mode: NotchCompactWingPresentation, tps: LiveTPSSnapshot) -> some View {
        switch mode {
        case .alert(let p, let tool):
            let fault = p.reason.isError || p.reason == .childStalled || p.reason == .parentStalled
            jump(p, label: loc.alertBadgeText(presentation: p, abbreviatedTool: tool),
                 orb: .init(id: "notch.alert", priority: .p1, semantic: fault ? .coral : .rose,
                            faceId: "notch.compact.right", dedupKey: "live.alert"))
        case .streaming(let currentTPS):
            let rate = PilaType.uppercase(LiveTPSTracker.formatCompactTPS(currentTPS))
            let waiting = sessions.keelLiveStatus.anyWaiting
            HStack(spacing: 5) {
                PilaNotchWave(tps: tps).equatable()
                PilaType.emphasis.text(rate + (waiting ? " ·W" : ""))
                    .accessibilityLabel(Text(verbatim: waiting ? "\(rate), \(loc("sourceWaiting"))" : rate))
            }
            .help(loc("liveTpsHelp"))
        case .thinking(let count):
            HStack(spacing: 4) {
                ForEach(0..<3) { _ in Circle().fill(theme.pila.ink).frame(width: 3, height: 3) }
                PilaType.emphasis.text(count > 1 ? "THINK ×\(count)" : "THINK")
            }
        case .done(let p):
            jump(p, label: loc.alertBadgeText(presentation: p, abbreviatedTool: nil),
                 orb: .init(id: "notch.done", priority: .p4, semantic: .mint, faceId: "notch.compact.right"))
        case .fallbackValue:
            PilaCompactReading(scope: .resolve(activeSources: store.dataSources.activeSources,
                                                enabledSources: store.dataSources.enabledSources,
                                                sourcesWithData: store.collapsedBadgeSourcesWithData),
                               value: store.menuBarValue)
        }
    }

    @ViewBuilder private func jump(_ p: NotchWingPresentation, label: String, orb: PilaOrbCandidate) -> some View {
        let content = HStack(spacing: 4) {
            PilaOrb(candidate: orb, size: .micro)
            if !p.isDone || p.triggerSource != .antigravity || store.dataSources.hasMultipleSources {
                PilaDotGlyph(kind: p.triggerSource.pilaShellGlyph, size: 12)
            }
            PilaType.emphasis.text(PilaType.uppercase(label, language: loc.language), language: loc.language)
            PilaArrowGlyph("↗")
        }.frame(height: 24).contentShape(Rectangle())

        if isStatic { content }
        else {
            content
                .help(p.isDelegatedReveal ? loc("notchDelegatedRevealHelp") : label)
                .onTapGesture {
                    if let handler = vm.onTapWingPresentation { handler(p) }
                    else { vm.onTapWing?(p.ownerSessionKey.rawId) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(p.triggerSource.displayName) \(label)"))
                .accessibilityAddTraits(.isButton)
        }
    }
}

private struct PilaNotchWave: View, Equatable {
    let tps: LiveTPSSnapshot
    @Environment(\.agyTheme) private var theme

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.tps == rhs.tps }

    var body: some View {
        let layout = PilaHalftonePathLayout.build(snapshot: tps, width: 28, height: 12, bleed: false)
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for dot in layout.dots {
                    context.fillCircle(at: CGPoint(x: dot.x, y: dot.y), radius: dot.diameter * 0.35,
                                       color: theme.pila.halftoneSparse)
                }
                var crest = Path()
                crest.addLines(layout.nodes.map { CGPoint(x: $0.x, y: $0.y) })
                context.stroke(crest, with: .color(theme.pila.pathWhite),
                               style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            }
            // The streaming state can precede the first sparkline sample.
            // Anchor the indicator at the edge without synthesizing a crest.
            PilaOrb(candidate: .init(id: "notch.stream", priority: .p2, semantic: .blue,
                                     faceId: "notch.compact.right"), size: .micro)
                .position(x: layout.nodes.last?.x ?? 24, y: layout.nodes.last?.y ?? 6)
        }.frame(width: 28, height: 12).accessibilityHidden(true)
    }
}
