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
        lhs.compactKeys == rhs.compactKeys && lhs.replayableDelegations == rhs.replayableDelegations &&
        lhs.showSourceBadges == rhs.showSourceBadges && lhs.codexAvailable == rhs.codexAvailable
    }
}

private struct PilaLiveRows {
    let visibility: LiveSourceVisibility
    let snapshot: PilaLiveRenderSnapshot
    let router: PilaLiveRouter
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?

    func activation(_ row: LiveRowKey) -> PilaRowActivation {
        .init(row: row, projection: snapshot.projection, epoch: snapshot.sourceAuthEpoch, visibility: visibility)
    }

    @MainActor func activate(_ row: LiveRowKey) {
        router.actions.onActivateRow(activation(row))
    }

    func alert(_ row: LiveRowKey) -> (PilaLiveAlert, EvidencedWaitOrigin?)? {
        let projection = snapshot.projection
        switch row {
        case .root(let key):
            guard let group = projection.rootGroupByKey[key] else { return nil }
            let own = group.originalParentState
            if let alert = PilaLiveAlert.own(own) {
                let orphan = group.orphanDelegation
                return (alert, visibility.origin(orphan?.wait ?? own.wait, for: orphan?.visibilitySources ?? [key.source]))
            }
            return group.orphanDelegation.flatMap(alertForItem)
        case .delegation(let key): return projection.delegationByKey[key].flatMap(alertForItem)
        case .more: return nil
        }
    }

    func alertForItem(_ item: DelegationItem) -> (PilaLiveAlert, EvidencedWaitOrigin?)? {
        guard let alert = PilaLiveAlert.child(item) else { return nil }
        return (alert, visibility.origin(item.wait, for: item.visibilitySources))
    }

    // Reuse the core title and activity fallback rules without a TPS dependency.
    var labels: PilaLivePathInput {
        .init(projection: snapshot.projection, titlesByKey: snapshot.titlesByKey)
    }
}

struct PilaLiveRenderedView: View, Equatable {
    let visibility: LiveSourceVisibility
    let snapshot: PilaLiveRenderSnapshot
    let router: PilaLiveRouter
    let tpsChannel: PilaLiveTPSChannel
    let registerFocus: FocusState<Bool>.Binding
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible

    init(snapshot: PilaLiveRenderSnapshot, router: PilaLiveRouter, tpsChannel: PilaLiveTPSChannel,
         hoverBox: SessionHoverBox? = nil, copyFeedbackBox: LiveCopyFeedbackBox? = nil,
         visibility: LiveSourceVisibility? = nil,
         registerFocus: FocusState<Bool>.Binding) {
        self.visibility = visibility ?? LiveSourceVisibility(active: snapshot.context.effectiveUsageSources)
        self.registerFocus = registerFocus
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
        .init(visibility: visibility, snapshot: snapshot, router: router,
              hoverBox: hoverBox, copyFeedbackBox: copyFeedbackBox)
    }

    private func filterLabel(_ filter: SessionStatusFilter) -> String {
        switch filter {
        case .all: loc("filterAll")
        case .running: loc("filterRunning")
        case .waiting: loc("filterWaiting")
        case .done: loc("filterDone")
        }
    }

    var body: some View {
        let p = snapshot.projection
        VStack(spacing: PilaLiveGeometry.spacing) {
            if p.filteredLiveCount == 0 {
                PilaCard(tone: .cool, faceId: "live-empty", kind: .register) {
                    HStack(spacing: 26) {
                        PilaCrosshairField()
                        VStack(alignment: .leading, spacing: 8) {
                            PilaType.title.text(loc("pilaNoSessions"), language: loc.language)
                            PilaType.quiet.text(loc("pilaLiveEmpty"), language: loc.language)
                                .foregroundStyle(theme.pila.inkQuiet)
                        }
                    }
                    .frame(height: PilaLiveGeometry.emptyCardHeight - 2 * PilaLiveGeometry.cardInset)
                }
            } else {
                let counts = p.filterCounts
                PilaTypeSelector(options: SessionStatusFilter.allCases, selection: p.filter,
                                 counts: [.all: counts.all, .running: counts.running,
                                          .waiting: counts.waiting, .done: counts.done],
                                 fixedCountWidth: true, onSelect: router.actions.onSelectFilter, label: filterLabel)
                    .frame(width: 352, alignment: .leading)
                    .focusedValue(\.pilaLiveSelector, true)
                PilaDuplexCard(axis: .sideBySide, splitFraction: 0.50, tone: .cool, bleed: .leading,
                               primaryId: "live.deck.field", secondaryId: "live.deck",
                               primaryKind: .field, secondaryKind: .register) {
                    PilaStreamField(channel: tpsChannel)
                } secondary: {
                    PilaThroughputReadout(channel: tpsChannel)
                }
                .frame(height: PilaLiveGeometry.metrics.topDeckPt)
                if p.orderedRowKeys.isEmpty {
                    PilaStateCard(state: .filtered, title: loc("pilaStateEmptyFilter"),
                                  description: loc("pilaLiveFiltered"), actionTitle: loc("filterAll"),
                                  faceId: "live-filtered") { router.actions.onSelectFilter(.all) }
                        .frame(height: PilaLiveGeometry.filteredCardHeight)
                } else if isStaticRender {
                    register(input)
                } else {
                    VStack(spacing: 6) {
                        register(input).focusable().focused(registerFocus)
                        if registerFocus.wrappedValue {
                            PilaType.micro.text(loc("pilaLiveKeys"), language: loc.language)
                                .foregroundStyle(theme.pila.inkMuted).frame(height: 14)
                        }
                    }
                }
            }
        }
        .foregroundStyle(theme.pila.ink)
        .padding(.horizontal, 12)
        .frame(width: 420)
        .allowsHitTesting(panelVisible && !isStaticRender)
        .fixedSize(horizontal: false, vertical: true)
        .pilaEscapeEntry(id: PilaLiveDetail.delegation.rawValue,
                         active: PilaLiveDetail.delegation.isVisible(in: p.layoutSignature), ownerTrack: "C") {
            if let key = snapshot.expandedDetailKey { router.actions.onToggleDetail(key) }
        }
        .pilaEscapeEntry(id: PilaLiveDetail.orphan.rawValue,
                         active: PilaLiveDetail.orphan.isVisible(in: p.layoutSignature), ownerTrack: "C") {
            if let key = snapshot.expandedOrphanKey { router.actions.onToggleOrphanDetail(input.activation(.root(key))) }
        }
    }

    private func register(_ rows: PilaLiveRows) -> some View {
        let p = rows.snapshot.projection
        let face = "live-sessions"
        let count = p.visibleRootKeys.count + p.passthroughByKey.count
        let scope = p.filter == .all ? loc("pilaLiveGlobal") : filterLabel(p.filter)
        return PilaCard(tone: .warm, faceId: face, kind: .register) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    PilaType.label.text(loc("pilaLiveSessions") + String(format: " // %02d", count), language: loc.language)
                    Spacer()
                    PilaType.label.text(scope, language: loc.language)
                }
                .foregroundStyle(theme.pila.inkMuted)
                .frame(height: 17).pilaFirstLine().padding(.bottom, 8)
                if !p.pilaAttentionKeys.isEmpty {
                    sectionHeader(loc("pilaLiveAttention"))
                    ForEach(p.pilaAttentionKeys, id: \.self) { row in
                        registerRow(row, input: rows, face: face)
                    }
                }
                ForEach(Array(p.workspaceSections.enumerated()), id: \.element.id) { index, workspace in
                    sectionHeader(workspace.label, cwd: workspace.cwd,
                                  count: workspace.groups.count + workspace.passthroughRows.count + workspace.pilaContinuationCount)
                        .padding(.top, index == 0 && p.pilaAttentionKeys.isEmpty ? 0 : PilaLiveGeometry.sectionGap)
                    ForEach(p.orderedRowKeys[workspace.pilaRowRange], id: \.self) { row in
                        registerRow(row, input: rows, face: face)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func registerRow(_ row: LiveRowKey, input: PilaLiveRows, face: String) -> some View {
        let p = input.snapshot.projection
        switch row {
        case .root(let key):
            if let group = p.rootGroupByKey[key] {
                PilaRootRow(input: input, group: group, face: face)
            }
        case .delegation(let key):
            if let item = p.delegationByKey[key], let owner = p.parentKeyByRowKey[row] {
                let group = p.rootGroupByKey[owner]
                PilaRelayRow(input: input, item: item, face: face, parent: owner.source,
                             passthrough: p.passthroughByKey[key] != nil || group?.isAttentionPromoted == true,
                             continues: group?.visibleChildren.last?.key != key)
            }
        case .more(let key):
            if let group = p.rootGroupByKey[key] {
                if group.hiddenOrdinaryCount > 0 {
                    PilaLink(title: String(format: loc("pilaMoreItemsFormat"), group.hiddenOrdinaryCount)) {
                        input.router.actions.onExpandMore(key)
                    }.padding(.leading, 18).id(row)
                } else {
                    PilaLink(title: loc("pilaShowLess"), arrow: "↑") { input.router.actions.onCollapseMore(key) }
                        .padding(.leading, 18).id(row)
                }
            }
        }
    }

    private func sectionHeader(_ title: String, cwd: String? = nil, count: Int? = nil) -> some View {
        HStack(spacing: 6) {
            PilaLiveDash()
            PilaType.label.text(PilaType.uppercase(title, language: loc.language), language: loc.language)
                .lineLimit(1).truncationMode(.middle).help(cwd ?? title)
            if let count { PilaType.label.text(String(format: "// %02d", count)).fixedSize() }
        }
        .foregroundStyle(theme.pila.inkMuted)
        .frame(height: 17)
        .frame(height: PilaLiveGeometry.metrics.sectionHeaderPt, alignment: .top)
    }
}

// Only these two leaves observe global throughput.
private struct PilaStreamField: View {
    @ObservedObject var channel: PilaLiveTPSChannel

    var body: some View {
        PilaLiveHalftoneMistView(layout: .build(snapshot: channel.snapshot),
                                 candidate: channel.snapshot.pilaStreamCandidate)
    }
}

private struct PilaLiveHalftoneMistView: View {
    let layout: PilaLiveHalftoneMistLayout
    let candidate: PilaOrbCandidate?
    @Environment(\.agyTheme) private var theme
    @Environment(\.pilaOrbGrants) private var grants

    private struct Key: Hashable {
        let digest: UInt64
        let theme: AGYTheme.CacheKey
        let showOrb: Bool
    }

    var body: some View {
        let showOrb = candidate.map { grants.contains($0.id) } ?? false
        let key = Key(digest: layout.geometryDigest, theme: theme.cacheKey, showOrb: showOrb)
        GeometryReader { proxy in
            // Match the 2× backing image exactly, including fractional duplex widths.
            let size = CGSize(width: (proxy.size.width * 2).rounded() / 2,
                              height: (proxy.size.height * 2).rounded() / 2)
            CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height) { context, size in
                draw(in: context, size: size, showOrb: showOrb)
            }
            // Register even before the budget grants the lamp. Only this layer breathes.
            if let candidate, let terminal = layout.frontierBeads.last {
                PilaOrb(candidate: candidate, role: .focalLamp).position(point(terminal, in: size))
            }
        }
        .clipped()
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func point(_ bead: PilaLiveMistBead, in size: CGSize) -> CGPoint {
        CGPoint(x: 4 + bead.xNorm * (size.width - 16), y: size.height * (0.91 - 0.77 * bead.valueNorm))
    }

    private func draw(in context: CGContext, size: CGSize, showOrb: Bool) {
        let colors = theme.pila
        func ink(_ color: Color) -> CGColor {
            color.cgColor ?? resolveCGColor(color, isDark: theme.isDark)
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ diameter: CGFloat, _ color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: pilaCircle(x, y, diameter))
        }

        let mint = ink(colors.orbMint)
        for d in layout.sampleGrid(width: size.width, height: size.height, pitch: 5.2) {
            dot(d.x, d.y, d.diameter, ink(colors.mistTone(density: d.density)))
            if d.chromaticOpacity > 0 {
                let frontier = ink(colors.mistFrontier(mix: d.rampMix))
                dot(d.x, d.y, d.diameter, cgColorWithAlphaScale(frontier, d.chromaticOpacity))
            }
            if d.mintSpillOpacity > 0 {
                dot(d.x, d.y, d.diameter, cgColorWithAlphaScale(mint, d.mintSpillOpacity))
            }
        }
        for bead in layout.frontierBeads {
            let center = point(bead, in: size)
            dot(center.x, center.y, bead.isLatest ? 8 : 6.3, ink(colors.canvas))
            if !bead.isLatest || !showOrb {
                dot(center.x, center.y, bead.isLatest ? 5 : 4, ink(colors.mistFrontier(mix: bead.rampMix)))
            }
        }
    }
}

private struct PilaThroughputReadout: View {
    @ObservedObject var channel: PilaLiveTPSChannel
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let live = channel.snapshot
        let lamp = live.pilaDeckLamp
        let status = live.isPrefillThinking ? "pilaLiveThinking" : lamp.role == .focalLamp ? "pilaLiveSending" : "replayStatusIdle"
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                PilaType.title.text(loc("pilaLiveFlow"), language: loc.language)
                    .accessibilityLabel(Text(verbatim: loc("pilaLiveThroughput")))
                    .help(loc("pilaLiveThroughput"))
                Spacer(minLength: 0)
                if lamp.role == .lamp { PilaOrb(candidate: lamp, role: .lamp) }
            }
            .frame(height: 24).pilaFirstLine()
            PilaType.heroValue.text(live.pilaFlowValue, language: loc.language)
                .fixedSize().frame(height: 24)
            PilaType.label.text("\(loc("pilaLiveGlobal")) · \(min(20, live.sparkline.count))/20", language: loc.language)
                .foregroundStyle(theme.pila.inkMuted).frame(height: 17).padding(.top, 6)
            PilaType.value.text(loc(status), language: loc.language).frame(height: 17).padding(.top, 4)
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct PilaLiveTap: ViewModifier {
    let label: String
    var help: String = ""
    var selected = false
    var onHover: ((Bool) -> Void)?
    let action: () -> Void
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @State private var cursorToken = UUID().uuidString
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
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

private extension PilaLiveAlert {
    func display(_ loc: Localizer, origin: EvidencedWaitOrigin? = nil) -> String {
        self == .error ? loc("pilaLiveError") : label(loc.callAsFunction, origin: origin)
    }
}

private struct PilaRowMarker: View {
    let input: PilaLiveRows
    let row: LiveRowKey
    let face: String
    let source: AgentSource?
    @Environment(\.pilaOrbGrants) private var grants
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let primary = input.snapshot.projection.pilaAttentionKeys.first == row
        let candidate = primary ? input.alert(row)?.0.candidate(for: row, faceId: face, specificity: 3, order: 0) : nil
        ZStack {
            if let candidate { PilaOrb(candidate: candidate, role: .inline) }
            if !grants.contains(candidate?.id ?? "") {
                if let source { PilaBrandGlyphView(source: source, size: 12) }
                else { Circle().fill(theme.pila.inkFaint).frame(width: 3, height: 3) }
            }
        }
        .frame(width: 14, height: 14)
    }
}

private struct PilaRowSurface: ViewModifier {
    let selected: Bool
    @Binding var hovering: Bool
    var previewHover = false
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.agyTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if isStatic {
            content.background {
                if previewHover { RoundedRectangle(cornerRadius: 6).fill(theme.pila.hoverWash) }
            }
        } else {
            content
                .background {
                    if hovering { RoundedRectangle(cornerRadius: 6).fill(theme.pila.hoverWash) }
                }
                .overlay(alignment: .leading) {
                    if selected { Circle().fill(theme.pila.ink).frame(width: 4, height: 4).offset(x: -12) }
                }
                .onHover { hovering = $0 }
        }
    }
}

private struct PilaRootRow: View {
    let input: PilaLiveRows
    let group: LiveRootGroupProjection
    let face: String
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @State private var hovering = false
    @FocusState private var focused: Bool

    @Environment(\.pilaHoverPreview) private var hoverPreview
    private var previewHover: Bool {
        isStatic && hoverPreview == .livePreview && input.snapshot.projection.orderedRowKeys.first == row
    }
    private var key: SessionKey { group.id }
    private var row: LiveRowKey { .root(key) }
    private var own: OriginalParentState { group.originalParentState }
    private var expanded: Bool { input.snapshot.expandedOrphanKey == key }
    private var selected: Bool { !isStatic && (input.snapshot.selectedRowKey == row || expanded || focused) }
    private var title: String { CoreKit.nonEmpty(input.labels.title(for: group)) ?? loc("sessionUntitled") }
    private var context: SessionContextSnapshot? { input.snapshot.contextSnapshotsByKey[key] }
    private var replayable: Bool {
        if let orphan = group.orphanDelegation { return input.snapshot.replayableDelegations.contains(orphan.key) }
        return !SessionLogic.isSyntheticTemporarySessionId(key.rawId)
    }

    private var age: String? {
        guard let start = group.session.startedAt ?? group.session.updatedAt, start.isFinite, start > 0,
              let seconds = Int(exactly: (Date().timeIntervalSince1970 - start / 1000).rounded(.down)),
              seconds >= 0 else { return nil }
        if seconds >= 86400 { return "\(seconds / 86400)D" }
        if seconds >= 3600 { return "\(seconds / 3600)H" }
        if seconds >= 60 { return "\(seconds / 60)M" }
        return "<1M"
    }

    private var metadata: String {
        let session = group.session
        var tags = [String]()
        if let round = group.orphanDelegation?.round ?? group.visibleChildren.first?.round { tags.append("R\(round)") }
        switch SessionSurfaceBadge.from(entrypoint: session.entrypoint, surface: session.surface) {
        case .cli: tags.append("CLI")
        case .desktop: tags.append("DESK")
        case .ide: tags.append("IDE")
        case nil: break
        }
        if session.swarmWorkerCount > 0 { tags.append("SWARM \(session.swarmWorkerCount)W") }
        return tags.joined(separator: " · ")
    }

    private var status: String {
        if let (alert, origin) = input.alert(row) { return alert.display(loc, origin: origin) }
        if let orphan = group.orphanDelegation { return orphan.pilaOrdinaryStatus(loc.callAsFunction) }
        if group.isDoneUnseen && own.status == .idle { return loc("badgeDone") }
        switch own.status {
        case .busy: return loc("pilaLiveWorking")
        case .shell: return loc("pilaLiveShell")
        case .idle: return loc("replayStatusIdle")
        case .waiting: return loc("delegationStateWaiting")
        case .unknown: return loc("pilaLiveUnknown")
        }
    }

    private var details: some View {
        HStack(spacing: 5) {
            if !metadata.isEmpty {
                ViewThatFits(in: .horizontal) {
                    PilaType.label.text(metadata + (context == nil ? "" : " ·")).fixedSize()
                    PilaType.label.text(metadata.replacingOccurrences(of: " · ", with: " ")).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .foregroundStyle(theme.pila.inkMuted)
            }
            if let context {
                let hot = context.pressureLevel != .nominal
                (hot ? PilaType.emphasis : .label).text("CTX \(context.remainingPercent)%")
                    .foregroundStyle(hot ? theme.pila.ink : theme.pila.inkMuted).fixedSize()
            }
            Spacer(minLength: 0)
            if input.alert(row) != nil {
                PilaAlertKey(text: status)
            } else {
                (selected ? PilaType.emphasis : .value).text(PilaType.uppercase(status, language: loc.language),
                                                            language: loc.language).fixedSize()
            }
        }
        .frame(height: 17)
    }

    private var root: some View {
        let ageText = age ?? ""
        let help = [title, group.workspaceLabel, own.waitingToolName ?? own.faultReason,
                    own.liveActivity ?? input.snapshot.instructionsByKey[key], context?.cacheThermal.badgeText]
            .compactMap { $0 }.joined(separator: "\n")
        let label = [key.source.displayName, title, ageText, metadata,
                     context.map { "CTX \($0.remainingPercent)%" } ?? "", status].joined(separator: " ")
        return HStack(spacing: 6) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    PilaRowMarker(input: input, row: row, face: face, source: key.source)
                    (selected ? PilaType.emphasis : .value).text(title, language: loc.language)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    PilaType.quiet.text(ageText).fixedSize()
                        .foregroundStyle(hovering || previewHover || focused ? theme.pila.ink : theme.pila.inkQuiet)
                }
                .frame(height: 17)
                details.padding(.leading, 20)
            }
            .frame(maxWidth: .infinity)
            .modifier(PilaLiveTap(label: label, help: help, selected: selected) {
                input.activate(row)
            })
            if input.snapshot.compactKeys.contains(key) {
                PilaCopyLink(input: input, rowKey: row, action: .compact) { input.router.actions.onCopyCompact(key) }
            }
            if let orphan = group.orphanDelegation {
                let label = String(format: loc("delegationDetailExpandA11yFmt"), orphan.round, title)
                PilaArrowGlyph(expanded ? "↑" : "↓").frame(width: 24, height: 24)
                    .modifier(PilaLiveTap(label: label, help: label, selected: expanded) {
                        input.router.actions.onToggleOrphanDetail(input.activation(row))
                    })
            }
            if !isStatic && (hovering || selected) && replayable {
                PilaReplayLink(input: input, row: row, item: group.orphanDelegation)
            }
        }
        .frame(height: PilaLiveGeometry.metrics.parentRowPt)
        .modifier(PilaRowSurface(selected: selected, hovering: $hovering, previewHover: previewHover))
        .focused($focused)
        .id(row)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            root
            if expanded, let orphan = group.orphanDelegation {
                PilaContactDetails(input: input, item: orphan, rowKey: row)
            }
        }
    }
}

private struct PilaReplayLink: View {
    let input: PilaLiveRows
    let row: LiveRowKey
    let item: DelegationItem?
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaLink(title: loc("delegationReplayShort")) {
            input.router.actions.onOpenReplay(row, item.map { input.snapshot.fingerprint(for: $0) })
        }
    }
}

private struct PilaRelayRow: View {
    let input: PilaLiveRows
    let item: DelegationItem
    let face: String
    let parent: AgentSource
    var passthrough = false
    var continues = false
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var row: LiveRowKey { .delegation(item.key) }
    private var expanded: Bool { input.snapshot.expandedDetailKey == item.key }
    private var selected: Bool { !isStatic && (input.snapshot.selectedRowKey == row || expanded || focused) }

    var body: some View {
        let display = input.labels.delegationDisplay(for: item)
        let summary = [display.title, display.detail].compactMap { $0 }.joined(separator: " · ")
        let alert = input.alertForItem(item)
        let status = alert.map { $0.0.display(loc, origin: $0.1) } ?? item.pilaOrdinaryStatus(loc.callAsFunction)
        let label = String(format: loc("delegationDetailExpandA11yFmt"), item.round, summary)
        let type = selected ? PilaType.emphasis : .value
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    PilaRowMarker(input: input, row: row, face: face, source: nil)
                    type.text("R\(item.round)").fixedSize()
                    if passthrough || parent != item.childSource { PilaBadgeKey(text: item.childSource.badgeCode) }
                    type.text(display.title, language: loc.language)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                    if alert != nil { PilaAlertKey(text: status) }
                    else { type.text(PilaType.uppercase(status), language: loc.language).fixedSize() }
                }
                .frame(height: PilaLiveGeometry.childHeight(item))
                .modifier(PilaLiveTap(label: "\(parent.displayName) · \(item.childSource.displayName) · \(label) · \(status)",
                                      help: "\(parent.displayName) → \(summary)", selected: selected) {
                    input.activate(row)
                })
                if !isStatic && (hovering || selected) && input.snapshot.replayableDelegations.contains(item.key) {
                    PilaReplayLink(input: input, row: row, item: item)
                }
            }
            .padding(.leading, 18)
            .modifier(PilaRowSurface(selected: selected, hovering: $hovering))
            .focused($focused)
            if expanded { PilaContactDetails(input: input, item: item, rowKey: row) }
        }
        .background {
            if !passthrough {
                GeometryReader { proxy in
                    Path { path in
                        path.move(to: CGPoint(x: 6, y: 0))
                        path.addLine(to: CGPoint(x: 6, y: continues ? proxy.size.height : 12))
                        path.move(to: CGPoint(x: 6, y: 12))
                        path.addLine(to: CGPoint(x: 17, y: 12))
                    }
                    .stroke(theme.pila.inkFaint, lineWidth: 0.75)
                }
            }
        }
        .id(row)
    }
}

private struct PilaCopyLink: View {
    @Environment(\.telemetryStaticRender) private var isStatic
    let input: PilaLiveRows
    let rowKey: LiveRowKey
    let action: LiveCopyAction
    var onHover: ((Bool) -> Void)?
    let activate: () -> Void
    @Environment(\.localizer) private var loc

    @Environment(\.agyTheme) private var theme

    var body: some View {
        if let state = input.copyFeedbackBox?.observable.rowState(for: rowKey) {
            ObservedLink(state: state, action: action, content: link)
        } else {
            link(nil)
        }
    }

    private struct ObservedLink<Content: View>: View {
        @ObservedObject var state: LiveRowCopyFeedbackState
        let action: LiveCopyAction
        let content: (LiveCopyOutcome?) -> Content

        var body: some View {
            content(state.feedback?.action == action ? state.feedback?.outcome : nil)
        }
    }

    @ViewBuilder private func link(_ outcome: LiveCopyOutcome?) -> some View {
        let text = switch outcome {
        case .copied: loc("pilaLiveCopied")
        case .failed: loc("delegationActionCopyFailed")
        case .taskUpdated: loc("delegationActionUpdatedShort")
        case nil: loc(action.delegationLabelKey)
        }
        if action == .compact || outcome != nil {
            HStack(spacing: 4) {
                PilaDotGlyph(kind: outcome == .copied ? .check : .copy, size: 13)
                if action != .compact || outcome != nil { PilaType.value.text(text, language: loc.language).fixedSize() }
            }
            .frame(minWidth: 24, minHeight: 24)
            .modifier(PilaLiveTap(label: text, help: loc(helpKey), onHover: onHover, action: activate))
        } else if isStatic {
            PilaLink(title: text, action: activate)
        } else {
            PilaLink(title: text, action: activate).help(loc(helpKey))
                .onHover { onHover?($0) }
        }
    }

    private var helpKey: String {
        switch action {
        case .compact: "compactCopyTooltip"
        case .takeover: "delegationRiskTakeover"
        case .resume: "delegationRiskResume"
        case .handoffOnly: "delegationRiskHandoffOnly"
        case .watch: action.delegationLabelKey
        case .steer: "delegationSteerTemplateHelp"
        }
    }
}

private struct PilaContactDetails: View {
    let input: PilaLiveRows
    let item: DelegationItem
    let rowKey: LiveRowKey
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @State private var previewAction: LiveCopyAction?

    private var command: String? {
        if previewAction == nil, case .copy(let action) = item.rowAction(codexAvailable: input.snapshot.codexAvailable) {
            return item.drawerCommand(preview: action)
        }
        return item.drawerCommand(preview: previewAction)
    }

    private var page: String {
        let p = input.snapshot.projection
        let page = p.pilaDetailPage(for: rowKey)
        return String(format: "(%02d / %02d) · R%d", page.index, page.count, item.round)
    }

    private var fields: [PilaRegister.Row] {
        let alert = input.alertForItem(item)
        let status = alert?.0.display(loc) ?? item.pilaOrdinaryStatus(loc.callAsFunction)
        var result = [PilaRegister.Row(key: loc("pilaLiveState"), value: PilaType.uppercase(status))]
        if !item.pilaModelLabel.isEmpty {
            result.append(.init(key: loc("pilaLiveModel"), value: item.pilaModelLabel, entityValue: true))
        }
        if let dir = item.workDir {
            result.append(.init(key: loc("pilaLiveDir"), value: (dir as NSString).abbreviatingWithTildeInPath, entityValue: true))
        }
        if let boot = item.timings?.pilaBootDuration {
            result.append(.init(key: loc("pilaLiveBoot"), value: PilaType.uppercase(boot)))
        }
        if let age = alert?.1?.ageLabel(observedFormat: loc("pilaWaitObservedFmt")) {
            result.append(.init(key: loc("filterWaiting"), value: PilaType.uppercase(age)))
        }
        return result
    }

    private func note(_ key: String, lines: Int) -> some View {
        Text(loc(key)).font(PilaType.quiet.font(language: loc.language))
            .foregroundStyle(theme.pila.inkMuted)
            .lineLimit(lines).minimumScaleFactor(0.9)
            .frame(height: Double(lines) * 17, alignment: .topLeading)
    }

    @ViewBuilder private var delegationDetails: some View {
        let metadata = item.compactMetadata(localize: loc.callAsFunction)
        if item.protectionBadgeKey != nil || !metadata.text.isEmpty || item.compactLineage != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let badge = item.protectionBadgeKey, let key = item.protectionNoteKey {
                    PilaRegister(style: .pillKey, rows: [
                        .init(key: loc("delegationProtection"), value: PilaType.uppercase(loc(badge)))
                    ])
                    note(key, lines: 2)
                }
                if !metadata.text.isEmpty {
                    HStack(spacing: 0) {
                        PilaBadgeKey(text: loc("delegationContext")).frame(width: 104, alignment: .leading)
                        PilaType.value.text(metadata.text, language: loc.language)
                            .lineLimit(1).truncationMode(.tail)
                            .modifier(DelegationMetadataHint(text: metadata.text, recommended: metadata.handoffRecommended))
                    }
                    .frame(height: 17)
                }
                if let lineage = item.compactLineage {
                    PilaRegister(style: .pillKey, rows: [
                        .init(key: loc("delegationLineage"), value: loc(lineage.prefixKey) + " " + lineage.shortJobId)
                    ])
                }
                if let key = item.readOnlyTakeoverNoteKey { note(key, lines: 3) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PilaLiveDash()
                PilaType.label.text(page).foregroundStyle(theme.pila.inkMuted).lineLimit(1)
                    .modifier(DelegationMetadataHint(text: page, recommended: item.handoffHintWithoutStrip))
                Spacer()
                if item.isWorktree || item.managedWorktree { PilaBadgeKey(text: loc("delegationDetailWorktreeTag")) }
                if item.backend == "app-server" { PilaBadgeKey(text: loc("delegationServerTag")) }
            }
            .frame(height: 17)
            HStack(spacing: 20) {
                PilaContactBlob(tone: .warm).frame(width: 72)
                VStack(alignment: .leading, spacing: 0) {
                    PilaRegister(style: .pillKey, rows: fields)
                    if let command {
                        HStack(spacing: 0) {
                            PilaBadgeKey(text: loc("pilaLiveCmd")).frame(width: 104, alignment: .leading)
                            let text = PilaType.value.text(command, language: loc.language)
                            if isStatic {
                                text.lineLimit(1).truncationMode(.middle)
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) { text.fixedSize() }
                                    .help(command)
                            }
                        }
                        .frame(height: 17)
                    }
                }
            }
            delegationDetails
            PilaFlowLayout {
                if item.parentSessionKey != nil {
                    PilaLink(title: loc("pilaLiveParent"), arrow: "↗") { open(.parent) }
                }
                if input.snapshot.codexAvailable && item.codexThreadURL != nil {
                    let link = PilaLink(title: AgentSource.codex.displayName, arrow: "↗") { open(.codex) }
                    if isStatic { link } else { link.help(loc(item.codexLinkTooltipKey())) }
                }
                if input.snapshot.replayableDelegations.contains(item.key) {
                    PilaReplayLink(input: input, row: rowKey, item: item)
                }
                ForEach(item.pilaCopyActions, id: \.self) { action in
                    PilaCopyLink(input: input, rowKey: rowKey, action: action, onHover: { inside in
                        if inside { previewAction = action }
                        else if previewAction == action { previewAction = nil }
                    }) {
                        let fingerprint = input.snapshot.fingerprint(for: item, copyAction: action)
                        input.router.actions.onOpenDelegationAction(fingerprint, .copy(action))
                    }
                }
            }
            PilaLiveDash()
        }
        .frame(height: item.pilaDetailHeight(codexAvailable: input.snapshot.codexAvailable))
    }

    private func open(_ action: DelegationRowAction) {
        input.router.actions.onOpenDelegationAction(input.snapshot.fingerprint(for: item), action)
    }
}

struct PilaLiveDash: View {
    @Environment(\.agyTheme) private var theme
    var body: some View { Rectangle().fill(theme.pila.ink).frame(width: 8, height: 1) }
}
