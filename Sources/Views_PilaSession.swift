import SwiftUI

// The shared render contract still carries a strip for compatibility.
// Neither Live host renders it. Keep it out of projection work and equality.
extension PilaTopologyStripLayout {
    static let omitted = Self(tracks: [], attentionCount: 0, totalActiveRoots: 0, geometryDigest: 0)
}

extension PilaLiveRenderSnapshot {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.context == rhs.context && lhs.projection == rhs.projection &&
        lhs.titlesByKey == rhs.titlesByKey && lhs.instructionsByKey == rhs.instructionsByKey &&
        lhs.contextSnapshotsByKey == rhs.contextSnapshotsByKey && lhs.sourceAuthEpoch == rhs.sourceAuthEpoch &&
        lhs.selectedRowKey == rhs.selectedRowKey && lhs.expandedParentKeys == rhs.expandedParentKeys &&
        lhs.filter == rhs.filter && lhs.deckMode == rhs.deckMode &&
        lhs.expandedDetailKey == rhs.expandedDetailKey && lhs.expandedOrphanKey == rhs.expandedOrphanKey &&
        lhs.showSourceBadges == rhs.showSourceBadges && lhs.codexAvailable == rhs.codexAvailable
    }
}

struct PilaSessionView: View {
    let input: PilaLiveDeckInput

    var body: some View { PilaLiveDeckView(input: input) }
}

// The legacy host supplies SessionStore.liveTPS across enabled sources. Its
// projection can be filtered independently and cannot establish a scoped rate.
struct PilaLiveDeckView: View {
    let input: PilaLiveDeckInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @State private var host: SnapshotHost
    @State private var channel: PilaLiveTPSChannel

    // A retained action from the snapshot-only host must check its latest
    // input too. Only forward the key after checking the complete request.
    @MainActor private final class SnapshotHost {
        let router: PilaLiveRouter
        var latest: PilaLiveDeckInput {
            didSet { router.actions = latest.actions }
        }

        init(_ input: PilaLiveDeckInput) {
            latest = input
            router = PilaLiveRouter(actions: input.actions)
        }

        func reveal(_ request: PilaPreviewReveal) {
            let live = latest.snapshot
            let visibility = LiveSourceVisibility(active: live.enabledSources)
            guard latest.deckMode == .live, latest.filter == request.filter,
                  request.event(in: latest.pathInput.projection, resolution: live.resolution,
                                enabled: live.enabledSources, epoch: live.sourceAuthEpoch,
                                current: visibility) != nil else { return }
            latest.actions.onRevealDelegation(request.fingerprint.key, request.parent)
        }
    }

    init(input: PilaLiveDeckInput) {
        self.input = input
        _host = State(initialValue: SnapshotHost(input))
        // ImageRenderer doesn't run onAppear.
        _channel = State(initialValue: PilaLiveTPSChannel(snapshot: input.pathInput.liveTPS))
    }

    var body: some View {
        let path = input.pathInput
        let live = input.snapshot
        let context = PilaRenderContext(revision: live.revision, effectiveUsageSources: live.enabledSources,
            usageFilter: .all, deviceScopeRevision: 0, theme: theme.cacheKey, language: loc.language)
        let snapshot = PilaLiveRenderSnapshot(
            context: context, projection: path.projection,
            topology: .omitted,
            titlesByKey: path.titlesByKey, instructionsByKey: live.instructionsByKey,
            contextSnapshotsByKey: live.contextSnapshotsByKey, sourceAuthEpoch: live.sourceAuthEpoch,
            selectedRowKey: path.selectedRowKey, expandedParentKeys: path.expandedParentKeys,
            filter: input.filter, deckMode: input.deckMode, expandedDetailKey: input.expandedDetailKey,
            expandedOrphanKey: input.expandedOrphanKey, showSourceBadges: input.showSourceBadges,
            codexAvailable: input.codexHandlerAvailable && live.enabledSources.contains(.codex))
        host.latest = input
        return PilaLiveRenderedView(snapshot: snapshot, router: host.router, tpsChannel: channel,
                                    hoverBox: input.hoverBox, copyFeedbackBox: input.copyFeedbackBox,
                                    onPreviewReveal: host.reveal)
            .equatable()
            .onChange(of: path.liveTPS) { channel.update($0, isFilteredScope: false) }
    }
}

private struct PilaLiveRows {
    let visibility: LiveSourceVisibility
    let onPreviewReveal: (PilaPreviewReveal) -> Void
    let snapshot: PilaLiveRenderSnapshot
    let router: PilaLiveRouter
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?

    // Reuse the core title and activity fallback rules without a TPS dependency.
    var labels: PilaLivePathInput {
        .init(projection: snapshot.projection, titlesByKey: snapshot.titlesByKey)
    }
}

struct PilaLiveRenderedView: View, Equatable {
    let visibility: LiveSourceVisibility
    let onPreviewReveal: (PilaPreviewReveal) -> Void
    let snapshot: PilaLiveRenderSnapshot
    let router: PilaLiveRouter
    let tpsChannel: PilaLiveTPSChannel
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible

    init(snapshot: PilaLiveRenderSnapshot, router: PilaLiveRouter, tpsChannel: PilaLiveTPSChannel,
         hoverBox: SessionHoverBox? = nil, copyFeedbackBox: LiveCopyFeedbackBox? = nil,
         visibility: LiveSourceVisibility? = nil,
         onPreviewReveal: @escaping (PilaPreviewReveal) -> Void) {
        self.visibility = visibility ?? LiveSourceVisibility(active: snapshot.context.effectiveUsageSources)
        self.onPreviewReveal = onPreviewReveal
        self.snapshot = snapshot
        self.router = router
        self.tpsChannel = tpsChannel
        self.hoverBox = hoverBox
        self.copyFeedbackBox = copyFeedbackBox
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.tpsChannel === rhs.tpsChannel &&
            lhs.hoverBox === rhs.hoverBox && lhs.copyFeedbackBox === rhs.copyFeedbackBox &&
            lhs.visibility == rhs.visibility && lhs.snapshot == rhs.snapshot
    }

    private var input: PilaLiveRows {
        .init(visibility: visibility, onPreviewReveal: onPreviewReveal, snapshot: snapshot,
              router: router, hoverBox: hoverBox, copyFeedbackBox: copyFeedbackBox)
    }

    var body: some View {
        let projection = snapshot.projection
        let empty = projection.filteredLiveCount == 0 || projection.orderedRowKeys.isEmpty
        VStack(spacing: PilaLiveGeometry.spacing) {
            filterBar
            if projection.filteredLiveCount == 0 {
                PilaStateCard(glyph: .directory, title: loc("pilaNoSessions"),
                              description: loc(snapshot.showSourceBadges ? "sessionEmptyMulti" : "sessionEmpty"))
            } else if projection.orderedRowKeys.isEmpty {
                PilaStateCard(glyph: .signal, title: loc("pilaStateEmptyFilter"),
                              description: "→ \(filterLabel(.all))")
                    .modifier(PilaLiveTap(label: "\(loc("pilaStateEmptyFilter")) · \(filterLabel(.all))") {
                        router.actions.onSelectFilter(.all)
                    })
            } else {
                overview
                if !projection.attentionGroups.isEmpty || !projection.attentionPassthroughRows.isEmpty {
                    section(loc("needsAttention"), groups: projection.attentionGroups,
                            relays: projection.attentionPassthroughRows)
                }
                ForEach(projection.workspaceSections) { workspace in
                    section(workspace.label, cwd: workspace.cwd, groups: workspace.groups,
                            relays: workspace.passthroughRows)
                }
            }
            monoText(loc(!empty && projection.hasAnyDelegation ? "navKeyHintLive" : "navKeyHint"),
                     8, color: theme.pila.readableMetaInk)
                .frame(height: PilaLiveGeometry.hintHeight)
        }
        .padding(.horizontal, 12)
        .frame(width: 420)
        .allowsHitTesting(panelVisible && !isStaticRender)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var overview: some View {
        PilaSplitTicketCard(metrics: .init(axis: .verticalSeam), splitFraction: 0.58, tone: .cool) {
            PilaLiveHalftoneMistView(channel: tpsChannel)
        } secondary: {
            VStack(alignment: .leading, spacing: 0) {
                PilaThroughputReadout(channel: tpsChannel)
                theme.pila.hairlineCool.frame(height: 0.5).padding(.vertical, 12)
                PilaPrimarySessionPreview(input: input)
            }
            .padding(.horizontal, 13)
        }
        .frame(height: PilaLiveGeometry.metrics.topDeckPt)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            if snapshot.projection.filteredLiveCount > 0 {
                segments(SessionStatusFilter.allCases, selected: snapshot.filter, tone: .warm,
                         select: { router.actions.onSelectFilter($0) }, title: filterLabel)
            } else {
                monoText(String(format: loc("liveTagFmt"), 0), 9, color: theme.pila.readableMetaInk)
                Spacer()
            }
            PilaDeckModeTrack(selection: snapshot.deckMode, onSelect: { router.actions.onSelectDeckMode($0) })
        }
        .frame(height: PilaLiveGeometry.metrics.filterStripPt - PilaLiveGeometry.spacing)
    }

    private func filterLabel(_ filter: SessionStatusFilter) -> String {
        let counts = snapshot.projection.filterCounts
        switch filter {
        case .all: return "\(loc("filterAll")) \(counts.all)"
        case .running: return "\(loc("filterRunning")) \(counts.running)"
        case .waiting: return "\(loc("filterWaiting")) \(counts.waiting)"
        case .done: return "\(loc("filterDone")) \(counts.done)"
        }
    }

    @ViewBuilder
    private func segments<Option: Hashable>(_ options: [Option], selected: Option, tone: PilaCardTone,
                                            select: @escaping (Option) -> Void,
                                            title: @escaping (Option) -> String) -> some View {
        let label = { (option: Option, active: Bool) in
            Text(verbatim: title(option))
                .font(.system(size: 8.5, weight: active ? .semibold : .regular, design: .monospaced))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        PilaSegmentedTrack(options: options, selection: selected, tone: tone, compact: true,
                           onSelect: select, label: label)
    }

    private func section(_ title: String, cwd: String? = nil, groups: [LiveRootGroupProjection],
                         relays: [LiveRelayPassthroughRow]) -> some View {
        let count = String(format: "%02d", groups.count + relays.count)
        let header = monoText("\(title.uppercased()) · \(count)", 8.5, weight: .medium,
                              color: theme.pila.readableMetaInk, tracking: 0.8, tabular: true)
            .lineLimit(1).truncationMode(.middle)
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: PilaLiveGeometry.metrics.sectionHeaderPt)

        return VStack(spacing: PilaLiveGeometry.spacing) {
            if !isStaticRender, let cwd { header.help(cwd) } else { header }
            ForEach(groups) { group in
                PilaSendingCard(input: input, group: group, attention: cwd == nil)
            }
            ForEach(relays) { row in
                PilaCard(tone: .warm) {
                    PilaRelayRow(input: input, item: row.item, parentSource: row.viaSource, viaSource: row.viaSource)
                        .padding(.horizontal, 14).padding(.vertical, PilaLiveGeometry.relayInset)
                }
            }
        }
    }
}

// MARK: - Row-local interactions

/// A control owns only its pointer highlight. The shared shell owns keyboard selection and all actions.
private struct PilaLiveTap: ViewModifier {
    let label: String
    var help: String = ""
    var selected = false
    var highlightsRow = false
    var onHover: ((Bool) -> Void)?
    let action: () -> Void
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.agyTheme) private var theme
    @State private var cursorToken = UUID().uuidString
    @State private var hovering = false

    func body(content: Content) -> some View {
        content.background {
            if highlightsRow && hovering && !isStaticRender {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.pila.cardElevated)
            }
        }
        .modifier(TelemetryStaticSafeActionModifier(
            isStaticRender: isStaticRender, cursorToken: cursorToken, enabled: true,
            helpText: help, a11yLabel: label, isSelected: selected,
            onHoverChanged: { active in
                // Cursor cleanup also runs for controls that were never hovered.
                guard hovering != active else { return }
                hovering = active
                onHover?(active)
            }, onActivate: action
        ))
    }
}

private struct PilaLivePill: View {
    let text: String
    var help = ""
    var onHover: ((Bool) -> Void)?
    let action: () -> Void
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var hovering = false

    var body: some View {
        let fill = hovering && !isStaticRender ? theme.pila.cardCool : theme.pila.cardElevated
        monoText(text, 8.5, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 21)
            .background(fill, in: Capsule())
            .modifier(PilaLiveTap(label: text, help: help, onHover: { value in
                hovering = value
                onHover?(value)
            }, action: action))
    }
}

private struct PilaRowHighlight: View {
    let input: PilaLiveRows
    let rowKey: LiveRowKey
    var expanded = false
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.agyTheme) private var theme

    var body: some View {
        if input.snapshot.selectedRowKey == rowKey || expanded {
            fill
        } else if !isStaticRender, let state = input.hoverBox?.observable.rowState(for: rowKey) {
            HoverFill(state: state, fill: fill)
        }
    }

    private var fill: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.pila.cardElevated)
    }

    private struct HoverFill<Fill: View>: View {
        @ObservedObject var state: LiveRowHoverState
        let fill: Fill

        var body: some View {
            if state.isRadarHovered { fill }
        }
    }
}

private struct PilaReplayControl: View {
    let input: PilaLiveRows
    let rowKey: LiveRowKey
    let item: DelegationItem?
    var showLabel = false
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var hovering = false

    var body: some View {
        let label = loc("delegationReplayShort")
        if showLabel {
            PilaLivePill(text: label, action: replay)
        } else {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.pila.inkSecondary)
                .frame(width: 23, height: 23)
                .background(hovering && !isStaticRender ? theme.pila.cardCool : theme.pila.cardElevated, in: Circle())
                .modifier(PilaLiveTap(label: label, help: label, onHover: { hovering = $0 }, action: replay))
        }
    }

    private func replay() {
        input.router.actions.onOpenReplay(rowKey, item.map { input.snapshot.fingerprint(for: $0) })
    }
}

extension PilaLiveStatusTone {
    func glow(_ colors: PilaSurfaceTokens) -> Color {
        switch self {
        case .error: return colors.glowRose
        case .waiting: return colors.glowCoral
        case .running: return colors.glowBlue
        case .done: return colors.glowMint
        case .idle: return .clear
        }
    }
}

// MARK: - Throughput

private struct PilaLiveHalftoneMistView: View {
    @ObservedObject var channel: PilaLiveTPSChannel
    @Environment(\.agyTheme) private var theme

    private enum Key: Hashable {
        case mist(UInt64, AGYTheme.CacheKey)
    }

    var body: some View {
        let layout = PilaLiveHalftoneMistLayout.build(snapshot: channel.snapshot)
        GeometryReader { proxy in
            // The 58% split yields 224.18pt. Match the cache's rounded pixel width
            // so the bead rings are not resampled on presentation.
            let width = (proxy.size.width * 2).rounded() / 2
            CachedCGTelemetryArtwork(key: Key.mist(layout.geometryDigest, theme.cacheKey),
                                     width: width, height: proxy.size.height) { context, size in
                draw(layout, in: context, size: size)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ layout: PilaLiveHalftoneMistLayout, in context: CGContext, size: CGSize) {
        let colors = theme.pila
        // Optical inks are fixed sRGB. Avoid AppKit appearance resolution for every sample.
        func ink(_ color: Color) -> CGColor {
            color.cgColor ?? resolveCGColor(color, isDark: theme.isDark)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat, _ color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: x - diameter / 2, y: y - diameter / 2,
                                           width: diameter, height: diameter))
        }

        let mint = ink(colors.opticalMintSpill)
        for point in layout.sampleGrid(width: Double(size.width), height: Double(size.height), pitch: 5.2) {
            dot(point.x, point.y, point.diameter, ink(colors.mistGray(density: point.density)))
            if point.chromaticOpacity > 0 {
                let ceramic = ink(colors.ceramicInk(mix: point.rampMix))
                dot(point.x, point.y, point.diameter, cgColorWithAlphaScale(ceramic, point.chromaticOpacity))
            }
            if point.mintSpillOpacity > 0 {
                dot(point.x, point.y, point.diameter, cgColorWithAlphaScale(mint, point.mintSpillOpacity))
            }
        }
        guard layout.isActive else { return }
        for bead in layout.frontierBeads {
            let x = 4 + bead.xNorm * (size.width - 16)
            let y = size.height * (0.91 - 0.77 * bead.valueNorm)
            dot(x, y, bead.isLatest ? 8 : 6.3, ink(colors.canvas))
            dot(x, y, bead.isLatest ? 5 : 4, ink(colors.ceramicInk(mix: bead.rampMix)))
        }
    }
}

private struct PilaThroughputReadout: View {
    @ObservedObject var channel: PilaLiveTPSChannel
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let colors = theme.pila
        let scope = loc(channel.isFilteredScope ? "pilaScopedTPSLabel" : "pilaGlobalTPSLabel")
        let rate = formattedRate(channel.snapshot.pilaPresentation)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                monoText(loc.language == .en ? "THROUGHPUT" : "TPS", 8.5, weight: .medium,
                         color: colors.readableMetaInk, tracking: 0.8)
                Spacer(minLength: 0)
                monoText(scope.replacingOccurrences(of: " TPS", with: ""), 8, color: colors.readableMetaInk)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: rate.value)
                    .font(.system(size: 28, weight: .medium)).monospacedDigit().tracking(-0.5)
                    .foregroundStyle(colors.inkPrimary)
                    .minimumScaleFactor(0.7)
                if rate.showsUnit {
                    Text(verbatim: "t/s").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(colors.inkSecondary).fixedSize()
                }
            }
            .padding(.top, 8)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func formattedRate(_ snapshot: LiveTPSSnapshot) -> (value: String, showsUnit: Bool) {
        if snapshot.isPrefillThinking { return ("THINK", false) }
        let tps = snapshot.currentTPS
        guard snapshot.isWorking, tps.isFinite, tps > 0 else {
            return snapshot.sparkline.isEmpty ? ("—", false) : ("0", true)
        }
        if tps < 0.1 { return ("<0.1", true) }
        if tps < 100 { return (String(format: "%.1f", tps), true) }
        if tps < 1000 { return (String(Int(tps.rounded())), true) }
        // The compact formatter emits "1.2k/s". Keep the multiplier with the number.
        return (String(LiveTPSTracker.formatCompactTPS(tps).prefix { $0 != "/" }), true)
    }
}

private struct PilaPrimarySessionPreview: View {
    let input: PilaLiveRows
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var currentRoute: PilaPreviewTarget.Route?

    var body: some View {
        let snapshot = input.snapshot
        if let preview = input.labels.primaryPreview(
            sourceAuthEpoch: snapshot.sourceAuthEpoch, activeSources: snapshot.context.effectiveUsageSources,
            visibility: input.visibility, loc: loc.callAsFunction
        ) {
            let ink = theme.pila.waitChipFg
            let selected = snapshot.selectedRowKey == preview.route.key
            VStack(alignment: .leading, spacing: 3) {
                monoText(preview.status, 8.5, weight: .medium,
                         color: preview.urgent ? ink : theme.pila.inkSecondary, tracking: 0.45, tabular: true)
                    .minimumScaleFactor(0.78)
                Text(verbatim: preview.title).font(.system(size: 10.5))
                    .foregroundStyle(preview.urgent ? theme.pila.inkPrimary : theme.pila.inkSecondary)
            }
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if preview.urgent {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ink.opacity(0.06)).padding(-5)
                }
            }
            .modifier(PilaLiveTap(label: "\(preview.status) · \(preview.title)", help: preview.title,
                                  selected: selected, highlightsRow: true) {
                // A retained keyboard/AX callback must still match the latest
                // visible route, including its immutable round and auth epoch.
                guard currentRoute == preview.route else { return }
                let actions = input.router.actions
                switch preview.route {
                case .reveal(let fingerprint, let parent):
                    // The deck reducer selects, expands and scrolls atomically.
                    input.onPreviewReveal(.init(fingerprint: fingerprint, parent: parent,
                                                visibility: input.visibility, filter: snapshot.filter))
                case .activate(let fingerprint):
                    actions.onSelectRow(preview.route.key)
                    actions.onActivateDelegation(fingerprint)
                case .root(let key):
                    actions.onSelectRow(preview.route.key)
                    actions.onActivateRoot(key)
                }
            })
            .onAppear { if !isStaticRender { currentRoute = preview.route } }
            .onChange(of: preview.route) { if !isStaticRender { currentRoute = $0 } }
            .onDisappear { currentRoute = nil }
        }
    }
}

// MARK: - Sending

/// A flexible frame would reserve the entire cap even for short workspace names.
private struct WorkspacePrefix: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let label = subviews.first else { return .zero }
        let size = label.sizeThatFits(.unspecified)
        return CGSize(width: min(size.width, 78, proposal.width ?? 78), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// One connector per actual row. A drawer occupies its own span in the trunk.
private struct PilaBranchRail: ViewModifier {
    let continues: Bool
    var isDetail = false
    @Environment(\.agyTheme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.leading, 25)
            .background(alignment: .leading) {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    let y = isDetail ? 18 : height / 2
                    Path { path in
                        path.move(to: CGPoint(x: 1, y: 0))
                        path.addLine(to: CGPoint(x: 1, y: y - 6))
                        path.addQuadCurve(to: CGPoint(x: 7, y: y), control: CGPoint(x: 1, y: y))
                        path.addLine(to: CGPoint(x: 18, y: y))
                        if continues {
                            path.move(to: CGPoint(x: 1, y: y - 6))
                            path.addLine(to: CGPoint(x: 1, y: height))
                        }
                    }
                    .stroke(theme.pila.branchRail, lineWidth: 0.8)
                }
                .frame(width: 18)
                .allowsHitTesting(false)
            }
    }
}

private struct PilaSendingCard: View {
    let input: PilaLiveRows
    let group: LiveRootGroupProjection
    let attention: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private var session: SessionInfo { group.session }
    private var sk: SessionKey { session.sessionKey }
    private var rowKey: LiveRowKey { .root(sk) }
    private var own: OriginalParentState { group.originalParentState }
    private var context: SessionContextSnapshot? { input.snapshot.contextSnapshotsByKey[sk] }
    private var hasChildren: Bool { !group.visibleChildren.isEmpty || group.hiddenOrdinaryCount > 0 }

    var body: some View {
        let orphan = input.snapshot.expandedOrphanKey == sk ? group.orphanDelegation : nil
        PilaCard(tone: .warm) {
            VStack(spacing: 0) {
                parent
                if hasChildren || orphan != nil {
                    VStack(spacing: 0) {
                        if let orphan {
                            PilaContactDetails(input: input, item: orphan, rowKey: rowKey)
                                .modifier(PilaBranchRail(continues: hasChildren, isDetail: true))
                        }
                        ForEach(group.visibleChildren, id: \.key) { child in
                            let continues = child.key != group.visibleChildren.last?.key || group.hiddenOrdinaryCount > 0
                            PilaRelayRow(input: input, item: child, parentSource: session.source, continues: continues)
                        }
                        if group.hiddenOrdinaryCount > 0 {
                            more.modifier(PilaBranchRail(continues: false))
                        }
                    }
                    .padding(.leading, 20).padding(.trailing, 14)
                    .padding(.bottom, PilaLiveGeometry.branchBottomInset)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var title: String {
        let title = input.labels.title(for: group)
        return title.isEmpty ? loc("sessionUntitled") : title
    }

    private var subtitle: String {
        let instruction = input.snapshot.instructionsByKey[sk] ?? ""
        let fallback = instruction.isEmpty ? loc("sessionNoPrompt") : instruction
        if own.status == .busy, let activity = own.liveActivity, !activity.isEmpty {
            return activity
        }
        return fallback
    }

    private var surfaceCode: String? {
        switch SessionSurfaceBadge.from(entrypoint: session.entrypoint, surface: session.surface) {
        case .cli: return "CLI"
        case .desktop: return "DESK"
        case .ide: return "IDE"
        case nil: return nil
        }
    }

    private var metadata: String {
        var tags = [String]()
        if let surfaceCode { tags.append(surfaceCode) }
        if session.swarmWorkerCount > 0 { tags.append("SWARM \(session.swarmWorkerCount)W") }
        if let context {
            tags.append("CTX \(context.remainingPercent)%")
            if let thermal = context.cacheThermal.badgeText { tags.append(thermal) }
        }
        return tags.joined(separator: " · ")
    }

    private var childCue: (text: String, ink: Color)? {
        guard let child = group.visibleChildren.first(where: { $0.urgency != .none }),
              let alert = PilaLiveAlert.child(child) else { return nil }
        let cue = alert == .input ? String(format: loc("pilaWaitingInputChildFmt"), child.round)
            : "R\(child.round) · \(alert.label(loc.callAsFunction))"
        return (cue, theme.pila.waitChipFg)
    }

    private var status: (text: String, alert: AlertPillKind?) {
        if let alert = PilaLiveAlert.own(own) {
            let label = alert.label(loc.callAsFunction, origin: input.visibility.origin(own.waitOrigin, for: group.id.source))
            return alert == .error ? (label, .error) : ("\(label) ↗", .waiting)
        }
        if let orphan = group.orphanDelegation {
            let tag = orphan.pilaStatus(loc, visibility: input.visibility)
            if tag.alert != nil { return tag }
        }
        if SessionLogic.dotKind(status: own.status, doneUnseen: group.isDoneUnseen) == .doneUnseen {
            return (loc("badgeDone"), .done)
        }
        if let updated = session.updatedAt {
            return (timeAgo(Date(timeIntervalSince1970: updated / 1000), loc), nil)
        }
        return ("", nil)
    }

    private var parent: some View {
        let selected = input.snapshot.selectedRowKey == rowKey || input.snapshot.expandedOrphanKey == sk
        let tag = status
        let cue = childCue
        let help = [title, own.waitingToolName ?? own.faultReason].compactMap { $0 }.joined(separator: "\n")
        let meta = metadata
        let label = [session.source.displayName, title, tag.text, subtitle, cue?.text ?? "", meta]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let tap = PilaLiveTap(label: label,
                              help: help, selected: selected, highlightsRow: true,
                              onHover: { input.router.actions.onHoverRow($0 ? rowKey : nil) }) {
            input.router.actions.onSelectRow(rowKey)
            input.router.actions.onActivateRoot(sk)
        }
        return HStack(alignment: .top, spacing: 9) {
            HStack(alignment: .top, spacing: 9) {
                AgentSourceIcon(source: session.source, size: 15, color: theme.pila.inkSecondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.system(size: 13, weight: .medium)).tracking(-0.15)
                        .foregroundStyle(theme.pila.inkPrimary)
                    HStack(spacing: 3) {
                        if let cue {
                            Text(verbatim: cue.text).foregroundStyle(cue.ink).fixedSize()
                            Text(verbatim: "·")
                        } else if attention, !group.workspaceLabel.isEmpty {
                            WorkspacePrefix {
                                Text(verbatim: group.workspaceLabel).truncationMode(.middle)
                            }
                            Text(verbatim: "·")
                        }
                        Text(verbatim: subtitle)
                    }
                    .font(.system(size: 10.5)).foregroundStyle(theme.pila.inkSecondary)
                    if !meta.isEmpty {
                        monoText(meta, 8, color: theme.pila.readableMetaInk, tracking: 0.22, tabular: true)
                    }
                }
                .lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 45, alignment: .topLeading)
            .modifier(tap)
            VStack(alignment: .trailing, spacing: 4) {
                if tag.alert == .waiting || tag.alert == .error {
                    PilaWaitPaperChip(text: tag.text)
                } else {
                    monoText(tag.text, 8.5, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
                        .frame(height: 18)
                }
                controls
            }
            .fixedSize()
        }
        .padding(5)
        .background(PilaRowHighlight(input: input, rowKey: rowKey, expanded: input.snapshot.expandedOrphanKey == sk))
        .padding(.horizontal, 9)
        .frame(height: PilaLiveGeometry.metrics.parentRowPt)
        .id(rowKey)
    }

    private var controls: some View {
        HStack(spacing: 5) {
            if context?.needsCompactHint == true {
                PilaCopyPill(input: input, rowKey: rowKey, action: .compact) {
                    input.router.actions.onCopyCompact(sk)
                }
            }
            if group.canCollapseMore {
                PilaLivePill(text: loc("pilaShowLess")) { input.router.actions.onCollapseMore(sk) }
            }
            if let orphan = group.orphanDelegation {
                let label = String(format: loc("delegationDetailExpandA11yFmt"), orphan.round, title)
                Image(systemName: input.snapshot.expandedOrphanKey == sk ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9, weight: .medium)).foregroundStyle(theme.pila.inkSecondary)
                    .frame(width: 23, height: 23).background(theme.pila.cardElevated, in: Circle())
                    .modifier(PilaLiveTap(label: label, help: label, selected: input.snapshot.expandedOrphanKey == sk) {
                        input.router.actions.onToggleOrphanDetail(sk)
                    })
            }
            PilaReplayControl(input: input, rowKey: rowKey, item: group.orphanDelegation)
        }
    }

    private var more: some View {
        let key = LiveRowKey.more(parentKey: sk)
        let label = String(format: loc("pilaMoreItemsFormat"), group.hiddenOrdinaryCount)
        return monoText("⌄  \(label)", 8.5, weight: .medium, color: theme.pila.inkPrimary)
            .frame(maxWidth: .infinity, minHeight: PilaLiveGeometry.metrics.moreRowPt)
            .background(PilaRowHighlight(input: input, rowKey: key))
            .modifier(PilaLiveTap(label: label, selected: input.snapshot.selectedRowKey == key, highlightsRow: true,
                                  onHover: { input.router.actions.onHoverRow($0 ? key : nil) }) {
                input.router.actions.onExpandMore(sk)
            })
            .id(key)
    }
}

// MARK: - Relay and actions

private extension DelegationItem {
    func pilaStatus(_ loc: Localizer, visibility: LiveSourceVisibility) -> (text: String, alert: AlertPillKind?) {
        guard let alert = PilaLiveAlert.child(self) else { return (pilaOrdinaryStatus(loc.callAsFunction), nil) }
        let origin = visibility.origin(waitOrigin, for: visibility.source(for: self))
        let label = alert.label(loc.callAsFunction, origin: origin)
        return (label, alert == .error ? .error : .waiting)
    }
}

private struct PilaRelayRow: View {
    let input: PilaLiveRows
    let item: DelegationItem
    let parentSource: AgentSource
    var viaSource: AgentSource?
    var continues = false
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    private var rowKey: LiveRowKey { .delegation(item.key) }
    private var expanded: Bool { input.snapshot.expandedDetailKey == item.key }
    private var detail: PilaContactDetails? {
        expanded ? PilaContactDetails(input: input, item: item, rowKey: rowKey) : nil
    }
    private var rowHeight: CGFloat { PilaLiveGeometry.childHeight(item) }

    var body: some View {
        let selected = input.snapshot.selectedRowKey == rowKey || expanded
        let tag = item.pilaStatus(loc, visibility: input.visibility)
        let via = viaSource.map { String(format: loc("pilaViaFormat"), $0.shortLabel) }
        let display = input.labels.delegationDisplay(for: item)
        let suffix = display.detail.map { " · \($0)" } ?? ""
        let summary = display.title + suffix
        let secondary = Text(verbatim: suffix).foregroundColor(theme.pila.inkSecondary)
        let label = String(format: loc("delegationDetailExpandA11yFmt"), item.round, summary)
        let row = HStack(spacing: 7) {
            HStack(spacing: 7) {
                monoText("R\(item.round)", 9, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
                    .fixedSize()
                if let via { PilaOvalBadge(text: via).fixedSize() }
                if viaSource != nil || item.childSource != parentSource {
                    PilaOvalBadge(text: item.childSource.shortLabel).fixedSize()
                }
                if tag.alert != nil {
                    PilaWaitPaperChip(text: tag.text).fixedSize()
                } else {
                    monoText(tag.text.uppercased(), 8, color: theme.pila.readableMetaInk).fixedSize()
                }
                ViewThatFits(in: .horizontal) {
                    if !suffix.isEmpty {
                        Text("\(display.title)\(secondary)").fixedSize()
                    }
                    Text(verbatim: display.title)
                }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.pila.inkPrimary)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8, weight: .medium)).foregroundStyle(theme.pila.readableMetaInk)
            }
            .frame(maxWidth: .infinity, minHeight: rowHeight - 6, alignment: .leading)
            .modifier(PilaLiveTap(label: [parentSource.displayName, item.childSource.displayName, label, tag.text].joined(separator: " · "),
                                  help: summary, selected: selected, highlightsRow: true,
                                  onHover: { input.router.actions.onHoverRow($0 ? rowKey : nil) }) {
                input.router.actions.onSelectRow(rowKey)
                input.router.actions.onToggleDetail(item.key)
            })
            PilaDelegationControl(input: input, item: item, rowKey: rowKey,
                                  action: item.rowAction(codexAvailable: input.snapshot.codexAvailable))
                .fixedSize()
            PilaReplayControl(input: input, rowKey: rowKey, item: item)
        }
        .frame(height: rowHeight - 4)
        .background(PilaRowHighlight(input: input, rowKey: rowKey, expanded: expanded))
        .frame(height: rowHeight)

        VStack(spacing: 0) {
            if viaSource == nil {
                row.modifier(PilaBranchRail(continues: continues || expanded))
                if let detail {
                    detail.modifier(PilaBranchRail(continues: continues, isDetail: true))
                }
            } else {
                row
                if let detail { detail }
            }
        }
        .id(rowKey)
    }
}

private struct PilaDelegationControl: View {
    let input: PilaLiveRows
    let item: DelegationItem
    let rowKey: LiveRowKey
    let action: DelegationRowAction
    var inDetail = false
    var preview: ((LiveCopyAction, Bool) -> Void)?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        switch action {
        case .parent:
            PilaLivePill(text: loc("delegationActionJumpParent"), help: loc("delegationDetailJumpParent")) {
                input.router.actions.onOpenDelegationAction(input.snapshot.fingerprint(for: item), .parent)
            }
        case .codex:
            PilaLivePill(text: loc("delegationCodex"), help: codexHelp) {
                input.router.actions.onOpenDelegationAction(input.snapshot.fingerprint(for: item), .codex)
            }
        case .copy(let copy):
            PilaCopyPill(input: input, rowKey: rowKey, action: copy, inDetail: inDetail,
                         onHover: { preview?(copy, $0) }) {
                let fingerprint = input.snapshot.fingerprint(for: item, copyAction: copy)
                input.router.actions.onOpenDelegationAction(fingerprint, action)
            }
        case .starting:
            PilaOvalBadge(text: loc("delegationActionStarting"), accent: theme.pila.readableMetaInk)
        case .none:
            EmptyView()
        }
    }

    private var codexHelp: String {
        guard item.state == .running else { return loc("delegationCodexHelp") }
        if case .copyTakeover = item.actionCapability { return loc("delegationCodexRisk") }
        return loc("delegationCodexViewOnly")
    }
}

private struct PilaCopyPill: View {
    let input: PilaLiveRows
    let rowKey: LiveRowKey
    let action: LiveCopyAction
    var inDetail = false
    var onHover: ((Bool) -> Void)?
    let activate: () -> Void
    @Environment(\.localizer) private var loc

    var body: some View {
        if let state = input.copyFeedbackBox?.observable.rowState(for: rowKey) {
            ObservedPill(state: state, action: action, content: pill)
        } else {
            pill(nil)
        }
    }

    private struct ObservedPill<Content: View>: View {
        @ObservedObject var state: LiveRowCopyFeedbackState
        let action: LiveCopyAction
        let content: (LiveCopyOutcome?) -> Content

        var body: some View {
            content(state.feedback?.action == action ? state.feedback?.outcome : nil)
        }
    }

    private func pill(_ outcome: LiveCopyOutcome?) -> some View {
        let compact = action == .compact
        let label: String
        switch outcome {
        case .copied: label = loc(compact ? "compactCopiedPill" : "delegationActionCopied")
        case .failed: label = loc(compact ? "compactCopyFailedPill" : "delegationActionCopyFailed")
        case .taskUpdated: label = compact ? loc("delegationActionUpdatedShort").uppercased() : loc("delegationActionUpdatedShort")
        case nil: label = loc(labelKey)
        }
        return PilaLivePill(text: label, help: loc(helpKey), onHover: onHover, action: activate)
    }

    private var labelKey: String {
        switch action {
        case .compact: return "contextCompactHint"
        case .watch: return "delegationCopyWatch"
        case .steer: return "delegationCopySteer"
        case .takeover: return inDetail ? "delegationCopyTakeover" : "delegationActionCopyTakeover"
        case .resume: return inDetail ? "delegationCopyResume" : "delegationActionCopyResume"
        case .handoffOnly: return inDetail ? "delegationCopyHandoff" : "delegationActionCopyHandoff"
        }
    }

    private var helpKey: String {
        switch action {
        case .compact: return "compactCopyTooltip"
        case .takeover: return "delegationRiskTakeover"
        case .resume: return "delegationRiskResume"
        case .handoffOnly: return "delegationRiskHandoffOnly"
        case .watch, .steer: return labelKey
        }
    }
}

// MARK: - Delegation detail

private struct PilaContactDetails: View {
    let input: PilaLiveRows
    let item: DelegationItem
    let rowKey: LiveRowKey
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @State private var previewAction: LiveCopyAction?

    private var model: String { item.pilaModelLabel }
    private var canOpenCodex: Bool { input.snapshot.codexAvailable && item.codexThreadURL != nil }
    private var copyActions: [LiveCopyAction] { item.pilaCopyActions }
    private var defaultCommand: String? {
        if case .copy(let action) = item.rowAction(codexAvailable: input.snapshot.codexAvailable) {
            return SessionLogic.resolvedCopyCommand(for: item, action: action)
        }
        return item.actionCapability.copyableCommand ?? item.handoffOnlyCommand ?? item.watchCommand
    }

    private var separateCopyRow: Bool { item.pilaSeparateCopyRow(codexAvailable: input.snapshot.codexAvailable) }
    private var height: CGFloat { item.pilaDetailHeight(codexAvailable: input.snapshot.codexAvailable) }

    var body: some View {
        let command = previewAction.flatMap { SessionLogic.resolvedCopyCommand(for: item, action: $0) } ?? defaultCommand
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                theme.pila.hairlineWarm.frame(height: 0.75)
                HStack(spacing: 8) {
                    let source = item.parentSessionKey?.source ?? input.snapshot.projection.parentKeyByRowKey[rowKey]?.source
                    let route = [source, item.childSource].compactMap { $0?.shortLabel }.joined(separator: " → ")
                    monoText("R\(item.round) · \(route)", 9, weight: .medium, color: theme.pila.inkSecondary)
                    Spacer(minLength: 0)
                    if let duration = item.timings?.pilaBootDuration {
                        monoText(String(format: loc("pilaBootLatencyFmt"), duration), 8.5, weight: .medium,
                                 color: theme.pila.inkSecondary, tabular: true)
                            .lineLimit(1).padding(.horizontal, 6).frame(height: 16)
                            .background(theme.pila.cardElevated, in: Capsule())
                    }
                }
                .frame(height: 36)
            }
            field("STATE") {
                monoText(item.pilaStatus(loc, visibility: input.visibility).text, 9, weight: .medium, color: theme.pila.inkPrimary)
                Spacer(minLength: 0)
                if item.isWorktree || item.managedWorktree { PilaOvalBadge(text: loc("delegationDetailWorktreeTag")) }
                if item.backend == "app-server" { PilaOvalBadge(text: loc("delegationServerTag")) }
            }
            if !model.isEmpty {
                field("MODEL") {
                    monoText(model, 9, color: theme.pila.inkSecondary).lineLimit(1).truncationMode(.middle)
                }
            }
            if let dir = item.workDir {
                field("DIR") {
                    monoText((dir as NSString).abbreviatingWithTildeInPath, 9, color: theme.pila.inkSecondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            if let command {
                field("CMD", height: 28) {
                    monoText(command, 8.5, color: theme.pila.inkPrimary)
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(theme.pila.cardElevated, in: Capsule())
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if item.parentSessionKey != nil { control(.parent) }
                    if canOpenCodex { control(.codex) }
                    PilaReplayControl(input: input, rowKey: rowKey, item: item, showLabel: true)
                    if !separateCopyRow { copies }
                }
                if separateCopyRow {
                    HStack(spacing: 4) { copies }
                }
            }
            .padding(.top, 8).padding(.bottom, 6)
        }
        .frame(height: height)
    }

    private func field<Value: View>(_ key: String, height: CGFloat = 17, @ViewBuilder value: () -> Value) -> some View {
        HStack(spacing: 6) {
            monoText(key, 8.5, color: theme.pila.readableMetaInk, tracking: 0.5)
                .frame(width: 58, alignment: .leading)
            monoText(":", 8.5, color: theme.pila.readableMetaInk)
            value()
        }
        .frame(height: height)
    }

    private var copies: some View {
        ForEach(copyActions, id: \.self) { action in control(.copy(action)) }
    }

    private func control(_ action: DelegationRowAction) -> some View {
        PilaDelegationControl(input: input, item: item, rowKey: rowKey, action: action, inDetail: true) { copy, active in
            if active { previewAction = copy }
            else if previewAction == copy { previewAction = nil }
        }
    }
}
