import SwiftUI

struct PilaSessionView: View {
    let input: PilaLiveDeckInput

    var body: some View { PilaLiveDeckView(input: input) }
}

private extension PilaLiveDeckInput {
    var projection: LiveProjection { pathInput.projection }
    var showSourceIcons: Bool { showSourceBadges || projection.hasAnyDelegation }
    var codexAvailable: Bool { codexHandlerAvailable && snapshot.enabledSources.contains(.codex) }

    func makeFingerprint(for item: DelegationItem, copyAction: LiveCopyAction? = nil) -> DelegationActionFingerprint {
        let command = copyAction.flatMap { SessionLogic.resolvedCopyCommand(for: item, action: $0) }
        return DelegationActionFingerprint(item: item, expectedCommand: command, sourceAuthEpoch: snapshot.sourceAuthEpoch)
    }
}

struct PilaLiveDeckView: View {
    let input: PilaLiveDeckInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender

    var body: some View {
        let projection = input.projection
        let empty = projection.filteredLiveCount == 0 || projection.orderedRowKeys.isEmpty
        VStack(spacing: 8) {
            filterBar
            if empty {
                let hint = projection.filteredLiveCount == 0
                    ? loc(input.showSourceIcons ? "sessionEmptyMulti" : "sessionEmpty")
                    : "→ \(loc("filterAll")) · \(String(format: loc("liveTagFmt"), projection.filterCounts.all))"
                PilaStateCard(glyph: .directory, title: loc("pilaNoSessions"), description: hint)
            } else {
                PilaPathTicket(input: input)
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
                .padding(.vertical, 4)
        }
        .padding(.horizontal, 12)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var filterBar: some View {
        let counts = input.projection.filterCounts
        return HStack(spacing: 2) {
            if input.projection.filteredLiveCount == 0 {
                monoText(String(format: loc("liveTagFmt"), 0), 8.5, color: theme.pila.readableMetaInk, tabular: true)
                    .padding(.horizontal, 6)
            } else {
                filter(.all, "filterAll", counts.all)
                filter(.running, "filterRunning", counts.running)
                filter(.waiting, "filterWaiting", counts.waiting)
                filter(.done, "filterDone", counts.done)
            }
            Spacer(minLength: 2)
            HStack(spacing: 0) {
                mode(.live, "sessionModeLive")
                mode(.blackBox, "sessionModeBlackBox")
            }
            .padding(1)
            .background(theme.pila.cardCool, in: Capsule())
            .fixedSize()
        }
        .frame(height: 26)
    }

    private func filter(_ kind: SessionStatusFilter, _ key: String, _ count: Int) -> some View {
        PilaLivePill(text: "\(loc(key)) \(count)", selected: input.filter == kind) {
            input.actions.onSelectFilter(kind)
        }
    }

    private func mode(_ target: SessionDeckMode, _ key: String) -> some View {
        PilaLivePill(text: loc(key), selected: input.deckMode == target) {
            input.actions.onSelectDeckMode(target)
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
        .frame(height: 18)

        return VStack(spacing: 8) {
            if !isStaticRender, let cwd { header.help(cwd) } else { header }
            ForEach(groups) { group in
                PilaSendingCard(input: input, group: group, attention: cwd == nil)
            }
            ForEach(relays) { row in
                PilaCard(tone: .warm) {
                    PilaRelayRow(input: input, item: row.item, viaSource: row.viaSource)
                        .padding(.horizontal, 14).padding(.vertical, 6)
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
    let input: PilaLiveDeckInput
    let rowKey: LiveRowKey
    var expanded = false
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.agyTheme) private var theme

    var body: some View {
        if input.pathInput.selectedRowKey == rowKey || expanded {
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
    let input: PilaLiveDeckInput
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
        input.actions.onOpenReplay(rowKey, item.map { input.makeFingerprint(for: $0) })
    }
}

// MARK: - Path

private extension PilaLiveStatusTone {
    func glow(_ colors: PilaSurfaceTokens) -> Color {
        switch self {
        case .error: return colors.glowRose
        case .waiting: return colors.glowCoral
        case .running: return colors.glowBlue
        case .done: return colors.glowMint
        case .idle: return .clear
        }
    }

    var breathes: Bool { self == .running || self == .waiting }

    var abbreviation: String {
        switch self {
        case .error: return "ERR"
        case .waiting: return "WAIT"
        case .running: return "RUN"
        case .done: return "DONE"
        case .idle: return ""
        }
    }
}

private struct PilaPathTicket: View {
    let input: PilaLiveDeckInput
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStaticRender

    var body: some View {
        let pathLayout = PilaLivePathLayout.build(input: input.pathInput)
        PilaSplitTicketCard(metrics: PilaBridgeTicketMetrics(axis: .verticalSeam), splitFraction: 0.58, tone: .cool) {
            PilaHalftoneFieldView(field: .live(pathLayout), cornerRadius: 0,
                onHoverRow: isStaticRender ? nil : input.actions.onHoverRow,
                onSelectRow: { key in
                    if !isStaticRender, let node = pathLayout.visibleNodes.first(where: { $0.rowKey == key }) {
                        handlePathNodeTap(node)
                    }
                })
        } secondary: {
            VStack(spacing: 0) {
                HStack {
                    Text("Path").font(.system(size: 16, weight: .medium)).tracking(-0.3)
                        .foregroundStyle(theme.pila.inkPrimary)
                    Spacer()
                    if let tone = pathLayout.primaryAccentTone {
                        PilaGlowDot(color: tone.glow(theme.pila), size: 12, breathing: tone.breathes)
                    }
                }
                HStack(spacing: 2) {
                    monoText("LIVE TELEMETRY", 7.5, color: theme.pila.readableMetaInk, tracking: 0.7)
                    Spacer(minLength: 0)
                    let tps = input.pathInput.liveTPS
                    if tps.isWorking {
                        monoText(readout(tps), 8, weight: .semibold, color: theme.pila.signalTextBlue, tabular: true)
                    }
                }
                .lineLimit(1)
                .padding(.top, 2)
                theme.pila.hairlineCool.frame(height: 0.75).padding(.vertical, 6)
                Spacer(minLength: 0)
                ForEach(pathLayout.visibleNodes, id: \.rowKey) { node in
                    indexRow(node)
                }
                if pathLayout.overflowCount > 0 {
                    monoText(String(format: loc("pilaMoreItemsFormat"), pathLayout.overflowCount),
                             7.5, color: theme.pila.readableMetaInk)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
        }
        .frame(height: 172)
    }

    private func readout(_ tps: LiveTPSSnapshot) -> String {
        if tps.isPrefillThinking { return "THINK" }
        let value = tps.currentTPS
        guard value.isFinite, value >= 0 else { return "— T/S" }
        if value < 1 { return String(format: "%.1f T/S", value) }
        return LiveTPSTracker.formatCompactTPS(value).uppercased()
    }

    private func indexRow(_ node: PilaLivePathNode) -> some View {
        let ink = node.isSelected ? theme.pila.inkPrimary : theme.pila.readableMetaInk
        return HStack(spacing: 6) {
            monoText(node.indexLabel, 8, color: ink, tabular: true).fixedSize()
            Text(node.title).font(.system(size: 9, weight: node.isSelected ? .medium : .regular))
                .foregroundStyle(node.isSelected ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            monoText(node.statusTone.abbreviation, 8, color: ink).fixedSize()
        }
        .padding(.horizontal, 4).frame(height: 18)
        .background(PilaRowHighlight(input: input, rowKey: node.rowKey))
        .modifier(PilaLiveTap(label: "\(node.indexLabel) \(node.title) \(node.statusTone.abbreviation)",
                              help: node.title, selected: node.isSelected, highlightsRow: true,
                              onHover: { input.actions.onHoverRow($0 ? node.rowKey : nil) },
                              action: { handlePathNodeTap(node) }))
    }

    private func handlePathNodeTap(_ node: PilaLivePathNode) {
        input.actions.onSelectRow(node.rowKey)
        switch node.identity {
        case .root(let key):
            input.actions.onActivateRoot(key)
        case .delegation(let key, _, _):
            // Exited delegations can still be inspected and activated without a live child session.
            if input.expandedDetailKey == key, let item = input.projection.delegationByKey[key] {
                input.actions.onActivateDelegation(input.makeFingerprint(for: item))
            } else {
                input.actions.onToggleDetail(key)
            }
        }
    }
}

// MARK: - Sending

private struct PilaSendingCard: View {
    let input: PilaLiveDeckInput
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
    private var hasTags: Bool {
        surfaceCode != nil || session.swarmWorkerCount > 0 || context != nil ||
            group.canCollapseMore || group.orphanDelegation != nil
    }

    var body: some View {
        let orphan = input.expandedOrphanKey == sk ? group.orphanDelegation : nil
        if hasChildren || orphan != nil {
            let metrics = PilaBridgeTicketMetrics(axis: .horizontalSeam)
            let children = group.visibleChildren.map { PilaRelayRow(input: input, item: $0) }
            let detail = orphan.map { PilaContactDetails(input: input, item: $0, rowKey: rowKey) }
            // The seam is centered in the gap. Budget the full two-line title, subtitle, and tag row.
            let parentHeight: CGFloat = 24 + 58 + (hasTags ? 28 : 0)
            let secondaryHeight: CGFloat = 16 + (detail?.height ?? 0)
                + children.reduce(CGFloat.zero) { $0 + $1.height }
                + (group.hiddenOrdinaryCount > 0 ? 32 : 0)
            let totalHeight = parentHeight + metrics.seamGap + secondaryHeight
            let splitFraction = (parentHeight + metrics.seamGap / 2) / totalHeight
            PilaSplitTicketCard(metrics: metrics, splitFraction: splitFraction, tone: .warm) {
                parent
            } secondary: {
                VStack(spacing: 0) {
                    if let detail { detail }
                    ForEach(children, id: \.item.key) { child in child }
                    if group.hiddenOrdinaryCount > 0 { more }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            .frame(height: totalHeight)
        } else {
            PilaCard(tone: .warm) { parent }
        }
    }

    private var title: String {
        if let title = input.snapshot.titlesByKey[sk], !title.isEmpty { return title }
        if let title = session.title, !title.isEmpty { return title }
        let base = SessionLogic.basename(session.cwd)
        return base.isEmpty ? loc("sessionUntitled") : base
    }

    private var subtitle: String {
        let instruction = input.snapshot.instructionsByKey[sk] ?? ""
        let fallback = instruction.isEmpty ? loc("sessionNoPrompt") : instruction
        if own.status == .busy, let activity = own.liveActivity, !activity.isEmpty {
            return own.isStalled ? "STALLED · \(activity)" : activity
        }
        if own.isStalled { return "STALLED · \(fallback)" }
        if !hasChildren, let summary = session.delegatedChildSummary { return summary.inlineSubtitle }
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

    private var matrixTone: PilaLiveStatusTone? {
        if attention || group.isAttentionPromoted {
            let urgency = max(session.effectiveBubbledUrgency, group.orphanDelegation?.urgency ?? .none)
            return own.hasError || session.hasError || urgency == .error ? .error : .waiting
        }
        return own.status == .busy && !own.isStalled ? .running : nil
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
        let selected = input.pathInput.selectedRowKey == rowKey || input.expandedOrphanKey == sk
        let tag = status
        let tap = PilaLiveTap(label: "\(session.source.displayName) \(title) \(tag.text) \(subtitle)",
                              help: own.waitingToolName ?? own.faultReason ?? title, selected: selected, highlightsRow: true,
                              onHover: { input.actions.onHoverRow($0 ? rowKey : nil) }) {
            input.actions.onSelectRow(rowKey)
            input.actions.onActivateRoot(sk)
        }
        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                HStack(spacing: 10) {
                    if let tone = matrixTone {
                        PilaCrosshairMatrix(color: tone.glow(theme.pila), breathing: tone.breathes)
                    } else {
                        PilaDotMatrixGlyph(kind: group.isDoneUnseen ? .flag : .prompt)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if input.showSourceIcons {
                                AgentSourceIcon(source: session.source, color: theme.pila.inkSecondary)
                            }
                            Text(title).font(.system(size: 13.5, weight: .medium)).tracking(-0.2)
                                .foregroundStyle(theme.pila.inkPrimary)
                                .lineLimit(2).truncationMode(.tail)
                            Spacer(minLength: 0)
                            if let alert = tag.alert {
                                PilaOvalBadge(text: tag.text, alert: alert).fixedSize()
                            } else if !tag.text.isEmpty {
                                monoText(tag.text, 8, color: theme.pila.readableMetaInk, tabular: true).fixedSize()
                            }
                        }
                        HStack(spacing: 4) {
                            if attention, !group.workspaceLabel.isEmpty {
                                monoText(group.workspaceLabel, 8.5, color: theme.pila.readableMetaInk)
                                    .truncationMode(.middle).frame(maxWidth: 78, alignment: .leading)
                            }
                            Text(subtitle).font(.system(size: 10)).foregroundStyle(theme.pila.inkSecondary)
                                .truncationMode(.tail)
                        }
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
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
                    .frame(height: 24)
                    .modifier(tap)
                    if context?.needsCompactHint == true {
                        PilaCopyPill(input: input, rowKey: rowKey, action: .compact) {
                            input.actions.onCopyCompact(sk)
                        }
                    }
                    if group.canCollapseMore {
                        PilaLivePill(text: loc("delegationCollapseRunning")) { input.actions.onCollapseMore(sk) }
                    }
                    if let orphan = group.orphanDelegation {
                        let label = String(format: loc("delegationDetailExpandA11yFmt"), orphan.round, title)
                        Image(systemName: input.expandedOrphanKey == sk ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(theme.pila.inkPrimary)
                            .frame(width: 24, height: 24).background(theme.pila.cardElevated, in: Capsule())
                            .modifier(PilaLiveTap(label: label, help: label, selected: input.expandedOrphanKey == sk) {
                                input.actions.onToggleOrphanDetail(sk)
                            })
                    }
                }
            }
        }
        .padding(5)
        .background(PilaRowHighlight(input: input, rowKey: rowKey, expanded: input.expandedOrphanKey == sk))
        .padding(.horizontal, 9).padding(.vertical, 7)
        .id(rowKey)
    }

    private var more: some View {
        let key = LiveRowKey.more(parentKey: sk)
        let label = String(format: loc("delegationMoreExpandFmt"), group.hiddenOrdinaryCount)
        return monoText("⌄  \(label)", 8.5, weight: .medium, color: theme.pila.inkPrimary)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(PilaRowHighlight(input: input, rowKey: key))
            .modifier(PilaLiveTap(label: label, selected: input.pathInput.selectedRowKey == key, highlightsRow: true,
                                  onHover: { input.actions.onHoverRow($0 ? key : nil) }) {
                input.actions.onExpandMore(sk)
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

    var pilaCopyActions: [LiveCopyAction] {
        var actions = [LiveCopyAction]()
        if watchCommand != nil { actions.append(.watch) }
        if steerCommand != nil { actions.append(.steer) }
        switch actionCapability {
        case .copyTakeover: actions.append(.takeover)
        case .copyResume: actions.append(.resume)
        case .copyHandoffOnly: actions.append(.handoffOnly)
        case .awaitingThread where handoffOnlyCommand != nil: actions.append(.handoffOnly)
        default: break
        }
        return actions
    }
}

private struct PilaRelayRow: View {
    let input: PilaLiveDeckInput
    let item: DelegationItem
    var viaSource: AgentSource?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    private var rowKey: LiveRowKey { .delegation(item.key) }
    private var expanded: Bool { input.expandedDetailKey == item.key }
    private var detail: PilaContactDetails? {
        expanded ? PilaContactDetails(input: input, item: item, rowKey: rowKey) : nil
    }
    private var rowHeight: CGFloat { item.round >= 100 ? 58 : 46 }
    var height: CGFloat { rowHeight + (detail?.height ?? 0) }

    private var summary: String {
        if item.urgency == .error, let error = item.errorSummary { return error }
        let activity = item.liveActivity ?? item.title ?? item.childSource.displayName
        let tool = item.waitingToolName.map { LiveWaitingToolGate.abbreviateToolName($0) }
        if let cue = item.phaseCue ?? tool { return "\(cue) · \(activity)" }
        if item.state.needsParentInput && item.liveActivity == nil && item.title == nil {
            return String(format: loc("delegationWaitingParentFmt"), item.round)
        }
        return activity
    }

    var body: some View {
        let selected = input.pathInput.selectedRowKey == rowKey || expanded
        let tag = item.pilaStatus(loc)
        let via = viaSource.map { String(format: loc("pilaViaFormat"), $0.shortLabel) }
        let label = String(format: loc("delegationDetailExpandA11yFmt"), item.round, summary)
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                HStack(spacing: 6) {
                    PilaMetaballBridgeView()
                    AgentSourceIcon(source: item.childSource, size: 13, color: theme.pila.inkSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if let via { PilaOvalBadge(text: via).fixedSize() }
                            monoText("R\(item.round)", 8.5, weight: .medium, color: theme.pila.readableMetaInk, tabular: true)
                            if let alert = tag.alert {
                                PilaOvalBadge(text: tag.text, alert: alert).fixedSize()
                            } else {
                                monoText(tag.text, 8, color: theme.pila.readableMetaInk)
                            }
                        }
                        .lineLimit(1)
                        Text(summary).font(.system(size: 10, weight: .medium))
                            .foregroundStyle(theme.pila.inkPrimary)
                            .lineLimit(item.round >= 100 ? 2 : 1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .medium)).foregroundStyle(theme.pila.readableMetaInk)
                }
                .frame(maxWidth: .infinity, minHeight: rowHeight - 6, alignment: .leading)
                .modifier(PilaLiveTap(label: [label, via, tag.text].compactMap { $0 }.joined(separator: " · "),
                                      help: summary, selected: selected, highlightsRow: true,
                                      onHover: { input.actions.onHoverRow($0 ? rowKey : nil) }) {
                    input.actions.onSelectRow(rowKey)
                    input.actions.onToggleDetail(item.key)
                })
                PilaDelegationControl(input: input, item: item, rowKey: rowKey,
                                      action: item.rowAction(codexAvailable: input.codexAvailable))
                    .fixedSize()
                PilaReplayControl(input: input, rowKey: rowKey, item: item)
            }
            .frame(height: rowHeight - 4)
            .background(PilaRowHighlight(input: input, rowKey: rowKey, expanded: expanded))
            .frame(height: rowHeight)
            .id(rowKey)
            if let detail { detail }
        }
    }
}

private struct PilaDelegationControl: View {
    let input: PilaLiveDeckInput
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
                input.actions.onOpenDelegationAction(input.makeFingerprint(for: item), .parent)
            }
        case .codex:
            PilaLivePill(text: loc("delegationCodex"), help: codexHelp) {
                input.actions.onOpenDelegationAction(input.makeFingerprint(for: item), .codex)
            }
        case .copy(let copy):
            PilaCopyPill(input: input, rowKey: rowKey, action: copy, inDetail: inDetail,
                         onHover: { preview?(copy, $0) }) {
                let fingerprint = input.makeFingerprint(for: item, copyAction: copy)
                input.actions.onOpenDelegationAction(fingerprint, action)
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
    let input: PilaLiveDeckInput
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

// MARK: - Contact physics

private struct PilaContactDetails: View {
    let input: PilaLiveDeckInput
    let item: DelegationItem
    let rowKey: LiveRowKey
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @State private var previewAction: LiveCopyAction?

    private var model: String { [item.model, item.effort].compactMap { $0 }.joined(separator: " · ") }
    private var canOpenCodex: Bool { input.codexAvailable && item.codexThreadURL != nil }
    private var copyActions: [LiveCopyAction] { item.pilaCopyActions }
    private var defaultCommand: String? {
        if case .copy(let action) = item.rowAction(codexAvailable: input.codexAvailable) {
            return SessionLogic.resolvedCopyCommand(for: item, action: action)
        }
        return item.actionCapability.copyableCommand ?? item.handoffOnlyCommand ?? item.watchCommand
    }

    private var separateCopyRow: Bool {
        let navigationCount = 1 + (canOpenCodex ? 1 : 0) + (item.parentSessionKey == nil ? 0 : 1)
        return navigationCount + copyActions.count > 4
    }

    // Shared with the owning ticket. Optional rows reserve space only when their data exists.
    var height: CGFloat {
        let fieldCount = 2 + (model.isEmpty ? 0 : 1) + (item.workDir == nil ? 0 : 1)
        let commandHeight: CGFloat = defaultCommand == nil ? 0 : 28
        let controlsHeight: CGFloat = separateCopyRow ? 52 : 24
        return 32 + CGFloat(fieldCount) * 17 + commandHeight + 8 + controlsHeight + 6
    }

    var body: some View {
        let command = previewAction.flatMap { SessionLogic.resolvedCopyCommand(for: item, action: $0) } ?? defaultCommand
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .top) {
                theme.pila.hairlineWarm.frame(height: 0.75)
                HStack(spacing: 8) {
                    if rowKey.rootSessionKey != nil { PilaMetaballBridgeView() }
                    monoText("CONTACT_PHYSICS", 7.5, weight: .medium, color: theme.pila.readableMetaInk, tracking: 0.8)
                    Spacer()
                }
                .frame(height: 32)
            }
            field("STATE") {
                monoText(item.pilaStatus(loc).text, 9, weight: .medium, color: theme.pila.inkPrimary)
            }
            field("ROUND") {
                monoText("R\(item.round)", 9, color: theme.pila.inkPrimary, tabular: true)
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
