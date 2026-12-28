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
    let onPreviewReveal: (PilaPreviewReveal) -> Void
    let snapshot: PilaLiveRenderSnapshot
    let router: PilaLiveRouter
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?

    let order: [LiveRowKey: Int]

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
              router: router, hoverBox: hoverBox, copyFeedbackBox: copyFeedbackBox,
              order: Dictionary(uniqueKeysWithValues: snapshot.projection.orderedRowKeys.enumerated().map { ($1, $0) }))
    }

    var body: some View {
        let p = snapshot.projection
        let rows = input
        VStack(spacing: PilaLiveGeometry.spacing) {
            VStack(alignment: .leading, spacing: 0) {
                PilaDeckSelector(selection: snapshot.deckMode, onSelect: router.actions.onSelectDeckMode)
                if p.filteredLiveCount > 0 {
                    let counts = p.filterCounts
                    PilaTypeSelector(options: SessionStatusFilter.allCases, selection: snapshot.filter,
                                     counts: [.all: counts.all, .running: counts.running,
                                              .waiting: counts.waiting, .done: counts.done],
                                     onSelect: router.actions.onSelectFilter) { option in
                        switch option {
                        case .all: loc("filterAll")
                        case .running: loc("filterRunning")
                        case .waiting: loc("filterWaiting")
                        case .done: loc("filterDone")
                        }
                    }
                }
            }
            .frame(width: 352, alignment: .leading)
            .focusedValue(\.pilaLiveSelector, true)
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
                PilaDuplexCard(axis: .sideBySide, splitFraction: 0.50, tone: .cool, bleed: .leading,
                               primaryId: "live-halftone", secondaryId: "live-readout",
                               primaryKind: .field, secondaryKind: .register) {
                    PilaStreamField(channel: tpsChannel)
                } secondary: {
                    VStack(alignment: .leading, spacing: 8) {
                        PilaThroughputReadout(channel: tpsChannel)
                        PilaPrimarySessionPreview(input: rows).frame(height: 34)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: PilaLiveGeometry.metrics.topDeckPt)
                if p.orderedRowKeys.isEmpty {
                    PilaStateCard(state: .filtered, title: loc("pilaStateEmptyFilter"),
                                  description: loc("pilaLiveFiltered"), actionTitle: loc("filterAll"),
                                  faceId: "live-filtered") { router.actions.onSelectFilter(.all) }
                        .frame(height: PilaLiveGeometry.filteredCardHeight)
                }
                if !p.attentionGroups.isEmpty || !p.attentionPassthroughRows.isEmpty {
                    section(rows, id: "live-attention", title: loc("needsAttention"),
                            groups: p.attentionGroups, relays: p.attentionPassthroughRows)
                }
                ForEach(Array(p.workspaceSections.enumerated()), id: \.element.id) { i, workspace in
                    section(rows, id: "live-workspace-\(i)", title: workspace.label, cwd: workspace.cwd,
                            groups: workspace.groups, relays: workspace.passthroughRows)
                }
            }
            PilaType.micro.text(loc("pilaLiveKeys"), language: loc.language)
                .foregroundStyle(theme.pila.inkMuted).frame(height: PilaLiveGeometry.hintHeight)
        }
        .foregroundStyle(theme.pila.ink)
        .focusedValue(\.telemetryAction, true)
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
            if let key = snapshot.expandedOrphanKey { router.actions.onToggleOrphanDetail(key) }
        }
    }

    private func section(_ rows: PilaLiveRows, id: String, title: String, cwd: String? = nil,
                         groups: [LiveRootGroupProjection], relays: [LiveRelayPassthroughRow]) -> some View {
        PilaCard(tone: .warm, faceId: id, kind: .register) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    PilaType.label.text(PilaType.uppercase(title, language: loc.language), language: loc.language)
                        .lineLimit(1).truncationMode(.middle).help(cwd ?? title)
                    PilaType.label.text(String(format: "// %02d", groups.count + relays.count)).fixedSize()
                }
                .foregroundStyle(theme.pila.inkMuted)
                .frame(height: 17)
                .frame(height: PilaLiveGeometry.metrics.sectionHeaderPt, alignment: .top)
                VStack(spacing: PilaLiveGeometry.spacing) {
                    ForEach(groups) { group in
                        PilaRootRow(input: rows, group: group, face: id)
                    }
                    if !relays.isEmpty {
                        VStack(spacing: PilaLiveGeometry.relaySpacing) {
                            ForEach(relays) { relay in
                                PilaRelayRow(input: rows, item: relay.item, face: id, parent: relay.viaSource, passthrough: true)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct PilaDeckSelector: View {
    let selection: SessionDeckMode
    let onSelect: (SessionDeckMode) -> Void
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaTypeSelector(options: SessionDeckMode.allCases, selection: selection, onSelect: onSelect) {
            loc($0 == .live ? "sessionModeLive" : "sessionModeBlackBox")
        }
        .frame(width: 352, alignment: .leading)
        .focusedValue(\.telemetryAction, true)
        .focusedValue(\.pilaLiveSelector, true)
    }
}

// Only these two leaves observe global throughput.
private struct PilaStreamField: View {
    @ObservedObject var channel: PilaLiveTPSChannel

    var body: some View {
        PilaHalftonePath(snapshot: channel.snapshot, bleed: true, candidate: channel.snapshot.pilaStreamCandidate)
    }
}

private struct PilaThroughputReadout: View {
    @ObservedObject var channel: PilaLiveTPSChannel
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let live = channel.snapshot
        let streaming = live.pilaStreamCandidate != nil
        let status = live.isPrefillThinking ? "pilaLiveThinking" : streaming ? "pilaLiveSending" : "replayStatusIdle"
        VStack(alignment: .leading, spacing: 0) {
            PilaType.title.text(loc("pilaLiveThroughput"), language: loc.language).fixedSize().frame(height: 24)
            PilaType.label.text("\(loc("pilaLiveGlobal")) · \(min(20, live.sparkline.count))/20", language: loc.language)
                .foregroundStyle(theme.pila.inkMuted).frame(height: 17)
            if streaming {
                let rate = live.currentTPS
                let digits = String(format: rate < 1000 ? "%.1f" : "%.0f", rate)
                HStack(spacing: 3) {
                    if rate < 0.1 { PilaType.value.text("<") }
                    PilaDotNumerals(rate < 0.1 ? "0.1" : digits, unit: "T/S")
                }
                .frame(height: 16).padding(.top, 8)
            } else if live.sparkline.isEmpty || live.isPrefillThinking {
                PilaType.value.text("—").frame(height: 16).padding(.top, 8)
            } else {
                PilaDotNumerals("0", unit: "T/S").frame(height: 16).padding(.top, 8)
            }
            PilaType.value.text(loc(status), language: loc.language).frame(height: 17).padding(.top, 4)
        }
    }
}

private struct PilaPrimarySessionPreview: View {
    let input: PilaLiveRows
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.agyTheme) private var theme
    @State private var currentRoute: PilaPreviewTarget.Route?

    var body: some View {
        let snapshot = input.snapshot
        if let preview = input.labels.primaryPreview(
            sourceAuthEpoch: snapshot.sourceAuthEpoch, activeSources: snapshot.context.effectiveUsageSources,
            visibility: input.visibility, loc: loc.callAsFunction
        ) {
            let row = preview.route.key
            let selected = snapshot.selectedRowKey == row
            VStack(alignment: .leading, spacing: 0) {
                if let (alert, origin) = input.alert(row) {
                    let round = row.delegationKey.map { "R\($0.round) · " } ?? ""
                    let age = origin?.ageLabel(observedFormat: loc("pilaWaitObservedFmt"))
                    HStack(spacing: 4) {
                        ViewThatFits(in: .horizontal) {
                            PilaAlertKey(text: round + alert.display(loc))
                            PilaAlertKey(text: round + alert.shortDisplay(loc))
                        }
                        if let age {
                            PilaType.quiet.text(PilaType.uppercase(age), language: loc.language)
                                .foregroundStyle(theme.pila.inkQuiet).fixedSize()
                        }
                    }
                    .frame(height: 17)
                    .overlay(alignment: .leading) {
                        PilaOrb(candidate: alert.candidate(for: row, faceId: "live-readout", specificity: 2,
                                                         order: input.order[row] ?? 0), size: .inline).offset(x: -15)
                    }
                } else {
                    PilaType.value.text(PilaType.uppercase(preview.status, language: loc.language), language: loc.language)
                        .frame(height: 17)
                }
                PilaType.value.text(preview.title, language: loc.language)
                    .lineLimit(1).truncationMode(.middle).frame(height: 17)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
    @Environment(\.pilaHoverPreview) private var hoverPreview
    @State private var hovering = false

    func body(content: Content) -> some View {
        content.background {
            if highlightsRow && (isStaticRender ? hoverPreview == .livePreview : hovering) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.pila.hoverWash)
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

private extension PilaLiveAlert {
    func display(_ loc: Localizer, origin: EvidencedWaitOrigin? = nil) -> String {
        self == .error ? loc("pilaLiveError") : label(loc.callAsFunction, origin: origin)
    }

    func shortDisplay(_ loc: Localizer) -> String {
        if case .waiting = self { return loc("delegationStateWaiting") }
        return display(loc)
    }
}

private struct PilaRowMarker: View {
    let input: PilaLiveRows
    let row: LiveRowKey
    let face: String
    let source: AgentSource?
    @Environment(\.pilaOrbGrants) private var grants
    @Environment(\.agyTheme) private var theme

    private var glyph: PilaDotGlyphKind? {
        switch source {
        case .antigravity: .chevronA
        case .codex: .prompt
        case .claudeCode: .sparkle
        case nil: nil
        }
    }

    var body: some View {
        let candidate = input.alert(row)?.0.candidate(for: row, faceId: face, specificity: 3,
                                                      order: input.order[row] ?? 0)
        ZStack {
            if let candidate { PilaOrb(candidate: candidate, size: .inline) }
            if !grants.contains(candidate?.id ?? "") {
                if let glyph { PilaDotGlyph(kind: glyph, size: 12) }
                else { Circle().fill(theme.pila.inkFaint).frame(width: 3, height: 3) }
            }
        }
        .frame(width: 12, height: 12)
    }
}

private struct PilaRowSurface: ViewModifier {
    let selected: Bool
    @Binding var hovering: Bool
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.agyTheme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        if isStatic {
            content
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
                    PilaType.quiet.text(ageText).fixedSize().foregroundStyle(theme.pila.inkQuiet)
                }
                .frame(height: 17)
                details.padding(.leading, 18)
            }
            .frame(maxWidth: .infinity)
            .modifier(PilaLiveTap(label: label, help: help, selected: selected) {
                input.router.actions.onSelectRow(row)
                input.router.actions.onActivateRoot(key)
            })
            if input.snapshot.compactKeys.contains(key) {
                PilaCopyLink(input: input, rowKey: row, action: .compact) { input.router.actions.onCopyCompact(key) }
            }
            if let orphan = group.orphanDelegation {
                let label = String(format: loc("delegationDetailExpandA11yFmt"), orphan.round, title)
                PilaArrowGlyph(expanded ? "↑" : "↓").frame(width: 24, height: 24)
                    .modifier(PilaLiveTap(label: label, help: label, selected: expanded) {
                        input.router.actions.onToggleOrphanDetail(key)
                    })
            }
            if !isStatic && (hovering || selected) && replayable {
                PilaReplayLink(input: input, row: row, item: group.orphanDelegation)
            }
        }
        .frame(height: PilaLiveGeometry.metrics.parentRowPt)
        .modifier(PilaRowSurface(selected: selected, hovering: $hovering))
        .focused($focused)
        .id(row)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            root
            if expanded, let orphan = group.orphanDelegation {
                PilaContactDetails(input: input, item: orphan, rowKey: row)
            }
            ForEach(group.visibleChildren, id: \.key) { item in
                PilaRelayRow(input: input, item: item, face: face, parent: key.source,
                             continues: item.key != group.visibleChildren.last?.key)
            }
            if group.hiddenOrdinaryCount > 0 {
                let more = LiveRowKey.more(parentKey: key)
                PilaLink(title: String(format: loc("pilaMoreItemsFormat"), group.hiddenOrdinaryCount)) {
                    input.router.actions.onExpandMore(key)
                }
                .padding(.leading, 18).id(more)
            } else if group.canCollapseMore {
                PilaLink(title: loc("pilaShowLess"), arrow: "↑") { input.router.actions.onCollapseMore(key) }
                    .padding(.leading, 18)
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
                    input.router.actions.onSelectRow(row)
                    input.router.actions.onToggleDetail(item.key)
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
        case nil: loc(labelKey)
        }
        if action == .compact || outcome != nil {
            HStack(spacing: 4) {
                PilaDotGlyph(kind: outcome == .copied ? .check : .copy)
                if action != .compact || outcome != nil { PilaType.value.text(text, language: loc.language).fixedSize() }
            }
            .frame(minWidth: 24, minHeight: 24)
            .modifier(PilaLiveTap(label: text, help: loc(helpKey), onHover: onHover, action: activate))
        } else {
            PilaLink(title: text, action: activate).help(loc(helpKey))
                .onHover { onHover?($0) }
        }
    }

    private var labelKey: String {
        switch action {
        case .compact: "contextCompactHint"
        case .watch: "delegationCopyWatch"
        case .steer: "delegationCopySteer"
        case .takeover: "delegationCopyTakeover"
        case .resume: "delegationCopyResume"
        case .handoffOnly: "delegationCopyHandoff"
        }
    }

    private var helpKey: String {
        switch action {
        case .compact: "compactCopyTooltip"
        case .takeover: "delegationRiskTakeover"
        case .resume: "delegationRiskResume"
        case .handoffOnly: "delegationRiskHandoffOnly"
        case .watch, .steer: labelKey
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
        if let previewAction, let value = SessionLogic.resolvedCopyCommand(for: item, action: previewAction) {
            return value
        }
        if case .copy(let action) = item.rowAction(codexAvailable: input.snapshot.codexAvailable) {
            return SessionLogic.resolvedCopyCommand(for: item, action: action)
        }
        return item.actionCapability.copyableCommand ?? item.handoffOnlyCommand ?? item.watchCommand ?? item.steerCommand
    }

    private var page: String {
        let siblings = item.parentSessionKey.flatMap { input.snapshot.projection.rootGroupByKey[$0]?.allChildren } ?? [item]
        let index = siblings.firstIndex { $0.key == item.key } ?? 0
        return String(format: "(%02d / %02d) · R%d", index + 1, siblings.count, item.round)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                PilaLiveDash()
                PilaType.label.text(page).foregroundStyle(theme.pila.inkMuted)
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
            PilaFlowLayout {
                if item.parentSessionKey != nil {
                    PilaLink(title: loc("pilaLiveParent"), arrow: "↗") { open(.parent) }
                }
                if input.snapshot.codexAvailable && item.codexThreadURL != nil {
                    PilaLink(title: AgentSource.codex.displayName, arrow: "↗") { open(.codex) }
                        .help(loc(item.state == .running ? "delegationCodexRisk" : "delegationCodexHelp"))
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
