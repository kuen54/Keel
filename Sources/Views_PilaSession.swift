import SwiftUI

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
    @State private var router: PilaLiveRouter
    @State private var channel: PilaLiveTPSChannel

    init(input: PilaLiveDeckInput) {
        self.input = input
        _router = State(initialValue: PilaLiveRouter(actions: input.actions))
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
            topology: PilaTopologyStripLayout.build(projection: path.projection, titlesByKey: path.titlesByKey),
            titlesByKey: path.titlesByKey, instructionsByKey: live.instructionsByKey,
            contextSnapshotsByKey: live.contextSnapshotsByKey, sourceAuthEpoch: live.sourceAuthEpoch,
            selectedRowKey: path.selectedRowKey, expandedParentKeys: path.expandedParentKeys,
            filter: input.filter, deckMode: input.deckMode, expandedDetailKey: input.expandedDetailKey,
            expandedOrphanKey: input.expandedOrphanKey, showSourceBadges: input.showSourceBadges,
            codexAvailable: input.codexHandlerAvailable && live.enabledSources.contains(.codex))
        router.actions = input.actions
        return PilaLiveRenderedView(snapshot: snapshot, router: router, tpsChannel: channel,
                                    hoverBox: input.hoverBox, copyFeedbackBox: input.copyFeedbackBox)
            .equatable()
            .onChange(of: path.liveTPS) { channel.update($0, isFilteredScope: false) }
    }
}

private struct PilaLiveRows {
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
    let snapshot: PilaLiveRenderSnapshot
    let router: PilaLiveRouter
    let tpsChannel: PilaLiveTPSChannel
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender

    init(snapshot: PilaLiveRenderSnapshot, router: PilaLiveRouter, tpsChannel: PilaLiveTPSChannel,
         hoverBox: SessionHoverBox? = nil, copyFeedbackBox: LiveCopyFeedbackBox? = nil) {
        self.snapshot = snapshot
        self.router = router
        self.tpsChannel = tpsChannel
        self.hoverBox = hoverBox
        self.copyFeedbackBox = copyFeedbackBox
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.snapshot == rhs.snapshot
    }

    private var input: PilaLiveRows {
        .init(snapshot: snapshot, router: router, hoverBox: hoverBox, copyFeedbackBox: copyFeedbackBox)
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
        .fixedSize(horizontal: false, vertical: true)
    }

    private var overview: some View {
        let topology = snapshot.topology
        return PilaCard(tone: .cool) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    PilaRateStrip(channel: tpsChannel)
                    VStack(alignment: .trailing, spacing: 5) {
                        monoText(String(format: loc("liveTagFmt"), topology.totalActiveRoots), 10,
                                 weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                        monoText("\(topology.attentionCount) \(loc("filterWaiting"))", 9,
                                 color: topology.attentionCount > 0 ? theme.pila.signalTextAmber : theme.pila.readableMetaInk,
                                 tabular: true)
                    }
                    .fixedSize()
                }
                .frame(maxHeight: .infinity)
                if topology.shouldShowTopology {
                    theme.pila.hairlineCool.frame(height: 0.75)
                    PilaTopologyStrip(input: input).frame(height: 35)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: PilaLiveGeometry.topDeckHeight(hasTopology: topology.shouldShowTopology))
        }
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
            segments(SessionDeckMode.allCases, selected: snapshot.deckMode, tone: .cool,
                     select: { router.actions.onSelectDeckMode($0) }) {
                loc($0 == .live ? "sessionModeLive" : "sessionModeBlackBox")
            }
            .frame(width: 120)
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
        if isStaticRender {
            // Mirror the compact track without instantiating native controls.
            HStack(spacing: 2) {
                ForEach(options, id: \.self) { option in
                    label(option, option == selected)
                        .foregroundStyle(option == selected ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                        .frame(maxWidth: .infinity, minHeight: 18)
                        .background(option == selected ? theme.pila.canvas : .clear, in: Capsule())
                }
            }
            .padding(2).background(tone.fill(theme.pila), in: Capsule())
        } else {
            PilaSegmentedTrack(options: options, selection: selected, tone: tone, compact: true,
                               onSelect: select, label: label)
        }
    }

    private func section(_ title: String, cwd: String? = nil, groups: [LiveRootGroupProjection],
                         relays: [LiveRelayPassthroughRow]) -> some View {
        let header = HStack {
            monoText(title.uppercased(), 8.5, weight: .medium, color: theme.pila.readableMetaInk, tracking: 0.8)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            monoText(String(format: "%02d", groups.count + relays.count), 8.5,
                     color: theme.pila.readableMetaInk, tabular: true).fixedSize()
        }
        .padding(.horizontal, 4)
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
    var selected: Bool? = nil
    var help = ""
    var onHover: ((Bool) -> Void)?
    let action: () -> Void
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var hovering = false

    private var fill: Color {
        if hovering && !isStaticRender {
            return selected == nil ? theme.pila.cardCool : theme.pila.cardElevated
        }
        return selected == false ? .clear : theme.pila.cardElevated
    }

    var body: some View {
        let ink = selected == false ? theme.pila.readableMetaInk : theme.pila.inkPrimary
        monoText(text, 8.5, weight: selected == false ? .regular : .semibold, color: ink, tabular: true)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 24)
            .background(fill, in: Capsule())
            .modifier(PilaLiveTap(label: text, help: help, selected: selected == true, onHover: { value in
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
                .foregroundStyle(theme.pila.inkPrimary)
                .frame(width: 24, height: 24)
                .background(hovering && !isStaticRender ? theme.pila.cardCool : theme.pila.cardElevated,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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

    fileprivate func ink(_ tokens: PilaSurfaceTokens) -> Color {
        switch self {
        case .error: return tokens.signalTextRed
        case .waiting: return tokens.signalTextAmber
        case .running: return tokens.signalTextBlue
        case .done: return tokens.inkPrimary
        case .idle: return tokens.readableMetaInk
        }
    }

    fileprivate var abbreviation: String {
        switch self {
        case .error: return "ERR"
        case .waiting: return "WAIT"
        case .running: return "RUN"
        case .done: return "DONE"
        case .idle: return ""
        }
    }
}

private struct PilaRateStrip: View {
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
        guard layout.isObserved else { return "—" }
        if layout.currentTPS < 0.1 { return "<0.1 t/s" }
        if layout.currentTPS < 100 { return String(format: "%.1f t/s", layout.currentTPS) }
        return LiveTPSTracker.formatCompactTPS(layout.currentTPS)
    }
}

// Each cluster owns its connector. Reserve space for hidden roots separately
// from hidden rounds within a root so neither count implies a new relationship.
private struct PilaTopologyStrip: View {
    let input: PilaLiveRows
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            let tracks = input.snapshot.topology.tracks
            let count = min(tracks.count, max(1, Int((proxy.size.width + 10) / 168)))
            let extra = tracks.count - count
            HStack(spacing: 10) {
                ForEach(tracks.prefix(count), id: \.id) { track in
                    cluster(track, compact: count > 1)
                }
                if extra > 0 { PilaOvalBadge(text: "+\(extra)", tone: .cool).fixedSize() }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
        }
    }

    private func cluster(_ track: PilaTopologyTrack, compact: Bool) -> some View {
        let swarm = track.swarmWorkerCount > 0
        let limit = compact ? (swarm ? 1 : 2) : (swarm ? 4 : 6)
        let extra = max(0, track.branches.count - limit)
        return HStack(spacing: 3) {
            anchor(track)
                .frame(maxWidth: compact ? 59 : 112, alignment: .leading)
            theme.pila.hairlineCool.frame(width: 10, height: 1)
            ForEach(track.branches.prefix(limit), id: \.rowKey) { branch in
                if let row = branch.rowKey, let key = row.delegationKey {
                    let label = "R\(branch.round ?? key.round)"
                    let title = "\(branch.source.displayName) · \(label) · \(branch.label) · \(branch.statusTone.abbreviation)"
                    PilaOvalBadge(text: label, tone: .cool, accent: branch.statusTone.ink(theme.pila))
                        .fixedSize().frame(height: 24)
                        .background(PilaRowHighlight(input: input, rowKey: row))
                        .modifier(PilaLiveTap(label: title, help: title, selected: input.snapshot.selectedRowKey == row,
                                              highlightsRow: true, onHover: { input.router.actions.onHoverRow($0 ? row : nil) }) {
                            let snapshot = input.snapshot
                            if snapshot.projection.rootGroupByKey[track.id]?.orphanDelegation?.key == key {
                                input.router.actions.onSelectRow(.root(track.id))
                                input.router.actions.onToggleOrphanDetail(track.id)
                            } else if snapshot.selectedRowKey == row, snapshot.expandedDetailKey == key,
                                      let item = snapshot.projection.delegationByKey[key] {
                                input.router.actions.onActivateDelegation(snapshot.fingerprint(for: item))
                            } else {
                                input.router.actions.onRevealDelegation(key, track.id)
                            }
                        })
                }
            }
            if extra > 0 {
                monoText("+\(extra)", 8, color: theme.pila.readableMetaInk).fixedSize()
            }
            if swarm {
                let label = String(format: loc("pilaSwarmClusterFmt"), track.swarmWorkerCount)
                HStack(spacing: 3) {
                    HStack(spacing: 1) {
                        ForEach(0..<min(track.swarmWorkerCount, 3), id: \.self) { _ in
                            Circle().fill(theme.pila.inkSecondary).frame(width: 2.5, height: 2.5)
                        }
                    }
                    monoText(compact ? "×\(track.swarmWorkerCount)" : label, 8, color: theme.pila.inkSecondary)
                }
                .padding(.horizontal, 4).frame(height: 14)
                .background(theme.pila.cardElevated, in: Capsule())
                .fixedSize().accessibilityElement(children: .ignore).accessibilityLabel(label)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func anchor(_ track: PilaTopologyTrack) -> some View {
        if let row = track.rootRowKey, !track.isPassthroughCluster {
            let title = "\(track.rootSource.displayName) · \(track.rootLabel) · \(track.rootTone.abbreviation)"
            HStack(spacing: 4) {
                Circle().fill(track.rootTone.ink(theme.pila)).frame(width: 4, height: 4)
                Text(track.rootLabel).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.pila.inkPrimary).lineLimit(1)
            }
            .frame(height: 24)
            .background(PilaRowHighlight(input: input, rowKey: row))
            .modifier(PilaLiveTap(label: title, help: title, selected: input.snapshot.selectedRowKey == row,
                                  highlightsRow: true, onHover: { input.router.actions.onHoverRow($0 ? row : nil) }) {
                input.router.actions.onSelectRow(row)
                input.router.actions.onActivateRoot(track.id)
            })
        } else {
            monoText(String(format: loc("pilaViaFormat"), track.rootSource.shortLabel), 8, color: theme.pila.readableMetaInk)
                .lineLimit(1).accessibilityLabel(String(format: loc("pilaViaFormat"), track.rootSource.displayName))
        }
    }
}

// MARK: - Sending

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
    private var hasTags: Bool { PilaLiveGeometry.hasTags(group, hasContext: context != nil) }

    var body: some View {
        let orphan = input.snapshot.expandedOrphanKey == sk ? group.orphanDelegation : nil
        PilaCard(tone: .warm) {
            VStack(spacing: 0) {
                parent
                if hasChildren || orphan != nil {
                    theme.pila.hairlineWarm.frame(height: 0.75)
                        .frame(height: PilaBridgeTicketMetrics().seamGap)
                        .padding(.horizontal, 14)
                    VStack(spacing: 0) {
                        if let orphan {
                            PilaContactDetails(input: input, item: orphan, rowKey: rowKey)
                                .padding(.leading, hasChildren ? 24 : 0)
                        }
                        ForEach(group.visibleChildren, id: \.key) { child in
                            PilaRelayRow(input: input, item: child, parentSource: session.source)
                        }
                        if group.hiddenOrdinaryCount > 0 { more }
                    }
                    .overlay(alignment: .leading) {
                        if hasChildren {
                            theme.pila.hairlineWarm.frame(width: 1).padding(.leading, 8).allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, PilaLiveGeometry.secondaryInset)
                }
            }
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
            return own.isStalled ? "STALLED · \(activity)" : activity
        }
        if own.isStalled { return "STALLED · \(fallback)" }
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

    private var statusDot: Color {
        if own.hasError { return theme.pila.signalTextRed }
        if own.status == .waiting || own.isStalled { return theme.pila.signalTextAmber }
        if own.status == .busy { return theme.pila.signalTextBlue }
        return group.isDoneUnseen ? theme.pila.glowMint : theme.pila.decorativeInk
    }

    private var childCue: (text: String, ink: Color)? {
        if let child = group.allChildren.first(where: { $0.state.isFault || $0.urgency == .error }) {
            return ("R\(child.round) ERR", theme.pila.signalTextRed)
        }
        if let child = group.allChildren.first(where: {
            $0.state.needsParentInput || $0.kind == .needParentInput || $0.urgency == .waiting || $0.liveStatus == .waiting
        }) {
            return (String(format: loc("pilaWaitingInputChildFmt"), child.round), theme.pila.signalTextAmber)
        }
        if let child = group.allChildren.first(where: { $0.urgency == .stalled }) {
            return ("R\(child.round) STALLED", theme.pila.signalTextAmber)
        }
        return nil
    }

    private var status: (text: String, alert: AlertPillKind?) {
        if own.status == .waiting {
            if let tool = own.waitingToolName {
                return ("WAIT · \(LiveWaitingToolGate.abbreviateToolName(tool)) ↗", .waiting)
            }
            let key = own.waitReason == .needsConfirmation ? "badgeConfirm" : "badgeInput"
            return ("\(loc(key)) ↗", .waiting)
        }
        if own.hasError { return ("ERR", .error) }
        if own.isStalled { return ("STALLED ↗", .waiting) }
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
        let tap = PilaLiveTap(label: "\(session.source.displayName) \(title) \(tag.text) \(subtitle) \(cue?.text ?? "")",
                              help: help, selected: selected, highlightsRow: true,
                              onHover: { input.router.actions.onHoverRow($0 ? rowKey : nil) }) {
            input.router.actions.onSelectRow(rowKey)
            input.router.actions.onActivateRoot(sk)
        }
        return VStack(spacing: PilaLiveGeometry.tagSpacing) {
            HStack(spacing: 6) {
                HStack(spacing: 10) {
                    VStack(spacing: 4) {
                        AgentSourceIcon(source: session.source, size: 17, color: theme.pila.inkSecondary)
                        Circle().fill(statusDot).frame(width: 4, height: 4)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(title).font(.system(size: 13.5, weight: .medium)).tracking(-0.2)
                                .foregroundStyle(theme.pila.inkPrimary)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 0)
                            if let alert = tag.alert {
                                PilaOvalBadge(text: tag.text, alert: alert).fixedSize()
                            } else if !tag.text.isEmpty {
                                monoText(tag.text, 8, color: theme.pila.readableMetaInk, tabular: true).fixedSize()
                            }
                        }
                        HStack(spacing: 4) {
                            if let cue {
                                monoText(cue.text, 9, weight: .medium, color: cue.ink).fixedSize()
                            } else if attention, !group.workspaceLabel.isEmpty {
                                monoText(group.workspaceLabel, 8.5, color: theme.pila.readableMetaInk)
                                    .truncationMode(.middle).frame(maxWidth: 78, alignment: .leading)
                                monoText("·", 8.5, color: theme.pila.readableMetaInk)
                            }
                            Text(subtitle).font(.system(size: 10)).foregroundStyle(theme.pila.inkSecondary)
                                .truncationMode(.tail)
                        }
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: PilaLiveGeometry.contentHeight)
                .modifier(tap)
                PilaReplayControl(input: input, rowKey: rowKey, item: group.orphanDelegation)
            }
            if hasTags {
                HStack(spacing: 4) {
                    HStack(spacing: 4) {
                        if let code = surfaceCode { PilaOvalBadge(text: code) }
                        if session.swarmWorkerCount > 0 { PilaOvalBadge(text: "SWARM · \(session.swarmWorkerCount)W") }
                        if let context {
                            PilaOvalBadge(text: "CTX \(context.remainingPercent)%")
                            if let thermal = context.cacheThermal.badgeText { PilaOvalBadge(text: thermal) }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: PilaLiveGeometry.tagHeight)
                    .modifier(tap)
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
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(theme.pila.inkPrimary)
                            .frame(width: 24, height: 24).background(theme.pila.cardElevated, in: Capsule())
                            .modifier(PilaLiveTap(label: label, help: label, selected: input.snapshot.expandedOrphanKey == sk) {
                                input.router.actions.onToggleOrphanDetail(sk)
                            })
                    }
                }
                .frame(height: PilaLiveGeometry.tagHeight)
            }
        }
        .padding(5)
        .background(PilaRowHighlight(input: input, rowKey: rowKey, expanded: input.snapshot.expandedOrphanKey == sk))
        .padding(.horizontal, 9).padding(.vertical, PilaLiveGeometry.parentInset - 5)
        .id(rowKey)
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
    func pilaStatus(_ loc: Localizer) -> (text: String, alert: AlertPillKind?) {
        if urgency == .error || state.isFault { return ("ERR", .error) }
        if urgency == .stalled { return ("STALLED", .waiting) }
        if kind == .needParentInput || state.needsParentInput { return (loc("badgeInput"), .waiting) }
        if urgency == .waiting || liveStatus == .waiting {
            return (loc(waitReason == .needsConfirmation ? "badgeConfirm" : "delegationStateWaiting"), .waiting)
        }
        if state == .starting { return (loc("delegationStateStarting"), nil) }
        if state == .done { return (loc("badgeDone"), nil) }
        return (loc("delegationStateRunning"), nil)
    }
}

private struct PilaRelayRow: View {
    let input: PilaLiveRows
    let item: DelegationItem
    let parentSource: AgentSource
    var viaSource: AgentSource?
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
        let tag = item.pilaStatus(loc)
        let via = viaSource.map { String(format: loc("pilaViaFormat"), $0.shortLabel) }
        let display = input.labels.delegationDisplay(for: item)
        let suffix = display.detail.map { " · \($0)" } ?? ""
        let summary = display.title + suffix
        let secondary = Text(verbatim: suffix).foregroundColor(theme.pila.inkSecondary)
        let label = String(format: loc("delegationDetailExpandA11yFmt"), item.round, summary)
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                HStack(spacing: 6) {
                    if viaSource == nil {
                        theme.pila.hairlineWarm.frame(width: 10, height: 1).padding(.leading, 8)
                    }
                    monoText("R\(item.round)", 9, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
                        .fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if let via { PilaOvalBadge(text: via).fixedSize() }
                            if item.childSource != parentSource {
                                PilaOvalBadge(text: item.childSource.shortLabel).fixedSize()
                            }
                            if let alert = tag.alert {
                                PilaOvalBadge(text: tag.text, alert: alert).fixedSize()
                            } else {
                                monoText(tag.text, 8, color: theme.pila.readableMetaInk)
                            }
                        }
                        .lineLimit(1)
                        Text("\(display.title)\(secondary)").font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.pila.inkPrimary)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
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
            if let detail { detail.padding(.leading, viaSource == nil ? 24 : 0) }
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
                    PilaMetaballBridgeView(spec: .init(r1: 4, r2: 3.8, distanceRatio: 3.2))
                        .frame(width: 24, height: 16)
                    let source = item.parentSessionKey?.source ?? input.snapshot.projection.parentKeyByRowKey[rowKey]?.source
                    let route = [source, item.childSource].compactMap { $0?.shortLabel }.joined(separator: " → ")
                    monoText("R\(item.round) · \(route)", 9, weight: .medium, color: theme.pila.inkSecondary)
                    Spacer()
                }
                .frame(height: 36)
            }
            field("STATE") {
                monoText(item.pilaStatus(loc).text, 9, weight: .medium, color: theme.pila.inkPrimary)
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
