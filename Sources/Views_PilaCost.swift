import SwiftUI

struct PilaCostRenderedView: View, Equatable {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let focusObservable: ModelFocusObservable?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.focusObservable === rhs.focusObservable && lhs.snapshot == rhs.snapshot
    }

    var body: some View {
        // The core cap preserves input order when no tail needs folding.
        let ranked = snapshot.usage.models.filter { $0.cost >= 0.005 }.sorted { $0.cost > $1.cost }
        let entries = InstrumentMath.capDisplayModels(ranked, maxRows: 6, byCost: true)
        let focus = PilaUsageFocus(observable: focusObservable, fallback: snapshot.focusedModel,
                                   targets: entries.map(\.focusTarget), router: router)
        let workspaces = resolveEffectiveWorkspaces(usage: snapshot.usage, scope: snapshot.activeScope,
                                                    daily: snapshot.daily, todayKey: snapshot.todayKey)
            .sorted { $0.cost > $1.cost }
        VStack(spacing: 10) {
            PilaUsageLedger(snapshot: snapshot, focus: focus)
            if snapshot.drillDownPhase.activeDay == nil {
                if snapshot.drillDownPhase.activeWorkspaceName == nil {
                    PilaCostModels(snapshot: snapshot, entries: entries, focus: focus)
                        .id(snapshot.inspectionKey)
                }
                if !workspaces.isEmpty || snapshot.drillDownPhase.activeWorkspaceName != nil {
                    PilaWorkspaces(snapshot: snapshot, router: router,
                                   workspaces: Array(workspaces.prefix(CostDrillDownMachine.maxSessions)))
                        .id(snapshot.inspectionKey)
                }
            }
        }
        .modifier(PilaUsagePage(focus: focus, snapshot: snapshot))
    }
}

private struct PilaCostModels: View {
    let snapshot: PilaUsageRenderSnapshot
    let entries: [DisplayModelEntry]
    let focus: PilaUsageFocus
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let total = max(snapshot.usage.cost, entries.reduce(0) { $0 + $1.usage.cost })
        PilaCard(tone: .cool, faceId: "cost.models") {
            VStack(alignment: .leading, spacing: 0) {
                PilaUsageListHeader(title: loc("pilaUsageModels"), count: entries.count) {
                    PilaUsageLabel(loc("pilaUsageShareCost"))
                }
                if entries.isEmpty {
                    PilaType.quiet.text(loc("noData"), language: loc.language).foregroundStyle(theme.pila.inkQuiet)
                }
                PilaModelFocusObserver(focus) { target in
                    ForEach(entries.indices, id: \.self) { i in
                        PilaCostModelRow(index: i, entry: entries[i], total: total, target: target,
                                         breakdown: snapshot.sourceBreakdown, router: focus.router)
                    }
                }
            }
        }
    }
}

private struct PilaCostModelRow: View {
    let index: Int
    let entry: DisplayModelEntry
    let total: Double
    let target: ModelFocusTarget?
    let breakdown: UsageSourceBreakdown?
    let router: PilaUsageRouter
    @State private var hovered = false
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var sourceNames: [String] {
        let sources = (breakdown?.modelSourcesById ?? [:]).reduce(into: Set<AgentSource>()) { result, pair in
            if entry.focusTarget.memberIds.contains(pair.key.lowercased()) { result.formUnion(pair.value) }
        }
        return AgentSource.allCases.filter(sources.contains).map(\.displayName)
    }

    private struct RowMetrics {
        let selected: Bool
        let quiet: Bool
        let highlighted: Bool
        let level: PilaType
        let indexLevel: PilaType
        let indexText: String
        let indexColor: Color
        let rowColor: Color
        let name: String
        let share: Double
        let percent: String
        let amount: String
        let badge: String
        let costWidth: CGFloat
        let scale: CGFloat
        let hint: String
        let summary: String
    }

    private func makeMetrics() -> RowMetrics {
        let selected = target?.rowId == entry.id
        let quiet = target != nil && !selected
        let highlighted = hovered && visible && !isStatic
        let level: PilaType = selected ? .emphasis : (quiet ? .quiet : .value)
        let indexLevel: PilaType = selected ? .emphasis : (quiet ? .quiet : .label)
        let indexText = String(format: "%02d", index + 1)
        let indexColor: Color = (selected || highlighted) ? theme.pila.ink : (quiet ? theme.pila.inkQuiet : theme.pila.inkMuted)
        let rowColor: Color = (quiet && !highlighted) ? theme.pila.inkQuiet : theme.pila.ink
        let name = entry.focusTarget.isAggregated ? loc("pilaUsageOther") : entry.usage.name
        let share = total > 0 ? CoreKit.clamp01(entry.usage.cost / total) : 0
        let percent = String(format: "%.1f%%", share * 100)
        let amount = formatCostTabular(entry.usage.cost)
        let badge = entry.focusTarget.shortCode
        let badgeWidth: CGFloat = PilaType.micro.measuredWidth(badge, language: loc.language) + 8
        let nameWidth: CGFloat = max(96, level.measuredWidth(name, language: loc.language))
        let costWidth: CGFloat = max(62, level.measuredWidth(amount, language: loc.language))
        let totalRowWidth: CGFloat = 142 + badgeWidth + nameWidth + costWidth
        let scale: CGFloat = totalRowWidth > 352 ? 56 : 72
        let hint = loc(selected ? "pilaUsageUnpin" : "pilaUsagePin")
        let summaryParts: [String] = [indexText, badge, name, percent, amount] + sourceNames
        let summary = summaryParts.joined(separator: " · ")
        return RowMetrics(
            selected: selected, quiet: quiet, highlighted: highlighted,
            level: level, indexLevel: indexLevel, indexText: indexText,
            indexColor: indexColor, rowColor: rowColor, name: name,
            share: share, percent: percent, amount: amount, badge: badge,
            costWidth: costWidth, scale: scale, hint: hint, summary: summary
        )
    }

    var body: some View {
        let m = makeMetrics()
        HStack(spacing: 0) {
            m.indexLevel.text(m.indexText)
                .foregroundStyle(m.indexColor)
                .frame(width: 22, alignment: .leading)
            PilaBadgeKey(text: m.badge)
            m.level.text(m.name, language: loc.language)
                .lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            PilaDotScale(fraction: m.share).frame(width: m.scale).opacity(m.quiet ? 0.35 : 1)
            m.level.text(m.percent).fixedSize().frame(width: 40, alignment: .trailing)
            m.level.text(m.amount).fixedSize().frame(width: m.costWidth, alignment: .trailing)
        }
        .foregroundStyle(m.rowColor)
        .modifier(PilaUsageRow(selected: m.selected, hovered: m.highlighted))
        .modifier(TelemetryStaticSafeActionModifier(
            isStaticRender: isStatic || !visible, cursorToken: "pila-model-\(entry.id)",
            enabled: true, helpText: m.summary + "\n" + m.hint, a11yLabel: m.summary, isSelected: m.selected,
            onHoverChanged: { hovered = $0 }, onActivate: {
                router.focusModel(m.selected ? nil : entry.focusTarget)
                CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
            }))
        .accessibilityHint(m.hint)
    }
}

private struct PilaUsageRow: ViewModifier {
    let selected, hovered: Bool
    @Environment(\.agyTheme) private var theme

    func body(content: Content) -> some View {
        content.frame(height: 24)
            .background {
                if hovered { RoundedRectangle(cornerRadius: 6).fill(theme.pila.hoverWash) }
            }
            .overlay(alignment: .leading) {
                if selected { Circle().fill(theme.pila.ink).frame(width: 4, height: 4).offset(x: -12) }
            }
            .contentShape(Rectangle())
    }
}

// MARK: - Workspaces

private struct PilaWorkspaces: View {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let workspaces: [WorkspaceUsage]
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let selected = snapshot.drillDownPhase.activeWorkspaceName
        let attribution = PilaWorkspaceAttribution(workspaces: workspaces, selected: selected,
            totalCost: snapshot.usage.cost, breakdown: snapshot.sourceBreakdown)
        PilaCard(tone: .warm, faceId: "cost.workspaces") {
            VStack(alignment: .leading, spacing: 0) {
                PilaUsageListHeader(title: loc("pilaUsageWorkspaces"), count: workspaces.count) {
                    switch attribution {
                    case .knownSources:
                        PilaBadgeKey(text: loc("workspaceKnownSourcesTag")).help(loc("workspaceApproxFootnote"))
                    case .selectedShare(let fraction):
                        PilaType.label.text(String(format: "◆ %.1f%%", fraction * 100)).foregroundStyle(theme.pila.inkQuiet)
                    case .none: EmptyView()
                    }
                }
                ForEach(workspaces.indices, id: \.self) { i in
                    let workspace = workspaces[i]
                    if selected == nil || selected == workspace.name {
                        PilaWorkspaceRow(snapshot: snapshot, router: router, index: i, workspace: workspace,
                                         approximate: attribution == .knownSources)
                    }
                }
                if selected != nil {
                    PilaDrillDownCard(input: snapshot.drillDown(router: router), inline: true)
                }
            }
        }
    }
}

private struct PilaWorkspaceRow: View {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let index: Int
    let workspace: WorkspaceUsage
    let approximate: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryPanelVisible) private var panelVisible
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var hovered = false

    private var sources: Set<AgentSource> {
        snapshot.sourceBreakdown?.workspaceKnownSourcesByName[workspace.name] ?? []
    }

    private var verifiedRepo: WorkspaceGitOutcome? {
        let outcome = snapshot.gitOutcomes[workspace.name]
        return TopWorkspacesSection.hasAttributableGitRepo(outcome) ? outcome : nil
    }

    private var tooltip: String {
        var details = String(format: loc("workspaceSessionsTokensFmt"), workspace.sessions,
                             formatTokensShort(workspace.tokens).uppercased())
        if loc.language == .en && workspace.sessions == 1 {
            details = details.replacingOccurrences(of: "1 sessions", with: "1 session")
        }
        var lines = [workspace.name, details]
        let names = AgentSource.allCases.filter(sources.contains).map(\.displayName)
        if !names.isEmpty {
            let key = approximate ? "workspaceKnownSourcesTruncatedFmt" : "workspaceKnownSourcesFmt"
            lines.append(String(format: loc(key), names.joined(separator: ", ")))
        } else if approximate {
            lines.append(loc("workspaceApproxFootnote"))
        }
        if let outcome = verifiedRepo {
            let breakdown = snapshot.sourceBreakdown
            let localCost = TopWorkspacesSection.resolvedVerifiedLocalCost(
                workspaceName: workspace.name, outcome: outcome,
                localWorkspaceCostByName: breakdown?.localWorkspaceCostByName ?? [:],
                ambiguousLocalWorkspaceNames: breakdown?.ambiguousLocalWorkspaceNames ?? [],
                localWorkspaceCostIsIncomplete: breakdown?.localWorkspaceCostIsIncomplete ?? true
            )
            if outcome.commitCount == 0 {
                lines.append(loc("gitTooltipZeroFmt"))
            } else if let summary = TopWorkspacesSection.formatGitOutcomeSummary(
                outcome: outcome, localWorkspaceCost: localCost, loc: loc
            ) {
                lines.append(summary)
            }
            if outcome.hasUncommittedChanges { lines.append(loc("gitDirtyWorkingTreeNote")) }
        } else if snapshot.gitOutcomes[workspace.name]?.status == .nonGitDirectory {
            lines.append(loc("pilaUsageNonGit"))
        } else if snapshot.gitOutcomes[workspace.name]?.status == .missingDirectory {
            lines.append(loc("gitDirRemovedNote"))
        }
        return lines.joined(separator: "\n")
    }

    private var gitLabel: String? {
        if let outcome = verifiedRepo {
            let count = String(format: loc("gitCommitsShortFmt"), outcome.commitCount)
            let delta = GitOutcomeLogic.formatCompactLineDelta(insertions: outcome.insertions, deletions: outcome.deletions)
            let status = outcome.hasUncommittedChanges ? " · " + loc("pilaUsageDirty") : ""
            return PilaType.uppercase(count + (outcome.hasCommits ? " " + delta.replacingOccurrences(of: "-", with: "−") : "") + status)
        }
        switch snapshot.gitOutcomes[workspace.name]?.status {
        case .nonGitDirectory: return loc("pilaUsageNonGit")
        case .missingDirectory: return loc("pilaUsageRemoved")
        default: return nil
        }
    }

    var body: some View {
        let selected = snapshot.drillDownPhase.activeWorkspaceName == workspace.name
        let level: PilaType = selected ? .emphasis : .value
        let highlighted = hovered && panelVisible && !isStaticRender
        let amount = formatCostTabular(workspace.cost)
        let row = HStack(spacing: 0) {
            (selected ? PilaType.emphasis : .label).text(String(format: "%02d", index + 1))
                .foregroundStyle(selected || highlighted ? theme.pila.ink : theme.pila.inkMuted)
                .frame(width: 22, alignment: .leading)
            if snapshot.canToggleWorkspace { PilaArrowGlyph(selected ? "↓" : "→").padding(.trailing, 6) }
            level.text(workspace.name, language: loc.language)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            if let gitLabel {
                PilaType.quiet.text(gitLabel, language: loc.language).fixedSize()
                    .foregroundStyle(highlighted ? theme.pila.ink : theme.pila.inkQuiet).padding(.horizontal, 5)
            }
            level.text(amount).fixedSize().frame(minWidth: 62, alignment: .trailing)
        }
        .foregroundStyle(theme.pila.ink)
        .modifier(PilaUsageRow(selected: selected, hovered: highlighted))

        if snapshot.canToggleWorkspace {
            let help = tooltip
            row.modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: isStaticRender || !panelVisible, cursorToken: "pila-ws-\(workspace.name)",
                enabled: true, helpText: help, a11yLabel: "\(index + 1) · \(help)\n\(amount)", isSelected: selected,
                onHoverChanged: { hovered = $0 }, onActivate: {
                    CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
                    router.actions.onToggleWorkspace?(workspace)
                }))
        } else {
            row.help(tooltip).accessibilityElement(children: .combine).accessibilityHint(tooltip)
        }
    }
}

// MARK: - Inline day and workspace detail

struct PilaDrillDownCard: View {
    let input: PilaDrillDownInput
    var day: DailyUsage?
    var inline = false
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var panelVisible
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        if let target = input.phase.activeTarget {
            if inline { drawer(target) }
            else {
                PilaCard(tone: .warm, faceId: "usage.drillDown") { drawer(target) }
            }
        }
    }

    private var rule: some View {
        Rectangle().fill(theme.pila.ink).frame(width: 8, height: 1).padding(.vertical, 6)
    }

    private func drawer(_ target: CostDrillDownTarget) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            rule
            if let date = target.dateString, let parts = AppDate.parseDayKeyComponents(date, minYear: 1, maxYear: 9999),
               let count = AppDate.daysInMonth(year: parts.year, month: parts.month) {
                PilaUsageLabel(String(format: "(%02d / %02d)", parts.day, count))
                PilaRegister(style: .kv, rows: dayRows(date))
            } else if let name = target.workspaceName, !inline {
                PilaType.value.text(name, language: loc.language).lineLimit(1).truncationMode(.middle).help(name)
            }
            PilaUsageLabel(loc("drillDownTopSessionsTag")).help(loc("drillDownLocalTopCostHint"))
            details
            rule
            if let close = input.actions.onCollapseDrillDown {
                let label = PilaType.value.text("× " + PilaType.uppercase(loc("specimenClose")), language: loc.language)
                    .fixedSize().frame(height: 24).contentShape(Rectangle())
                if isStatic { label }
                else {
                    Button {
                        CraftEngine.shared.perform(.chronometerUnpin, enabled: hapticsEnabled)
                        close()
                    } label: { label }
                    .buttonStyle(.plain).help(loc("drillDownCloseHelp"))
                }
            }
        }
        .foregroundStyle(theme.pila.ink)
        .allowsHitTesting(!isStatic && panelVisible)
    }

    private func dayRows(_ date: String) -> [PilaRegister.Row] {
        var rows = [PilaRegister.Row]()
        if let day {
            rows.append(.init(key: loc("cost"), value: formatCostTabular(day.cost)))
            rows.append(.init(key: loc("tokens"), value: formatNumber(day.totalTokens)))
        } else {
            rows.append(.init(key: loc("pilaUsageDate"), value: date))
        }
        return rows
    }

    @ViewBuilder private var details: some View {
        switch input.phase {
        case .collapsed: EmptyView()
        case .loading:
            HStack {
                PilaUsageLabel(loc("pilaLoadingLabel"))
                PilaHatchTrack()
            }
        case .prunedArchiveOnly: notice("drillDownPrunedNotice")
        case .empty: notice(input.phase.activeWorkspaceName != nil ? "noData" : "drillDownEmptyDay")
        case .loaded(_, let sessions):
            ForEach(Array(sessions.prefix(CostDrillDownMachine.maxSessions).enumerated()), id: \.offset) { index, session in
                PilaSessionDetailRow(index: index, session: session, onOpenReplay: input.actions.onOpenReplay)
            }
        }
    }

    private func notice(_ key: String) -> some View {
        PilaType.quiet.text(loc(key), language: loc.language).foregroundStyle(theme.pila.inkQuiet)
            .fixedSize(horizontal: false, vertical: true).frame(minHeight: 17)
    }
}

private struct PilaSessionDetailRow: View {
    let index: Int
    let session: SessionSummaryDigest
    let onOpenReplay: ((String) -> Void)?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var duration: String {
        let seconds = safeRoundedInt(session.durationSec, min: 0)
        if seconds < 60 { return "\(seconds)S" }
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        if hours == 0 { return "\(minutes)M" }
        return minutes == 0 ? "\(hours)H" : "\(hours)H \(minutes)M"
    }

    var body: some View {
        let summary = "\(session.source.displayName) · \(session.title) · \(formatNumber(session.totalTokens)) TOK"
        HStack(spacing: 5) {
            PilaUsageLabel(String(format: "%02d", index + 1)).frame(width: 17, alignment: .leading)
            PilaBrandGlyphView(source: session.source, size: 12)
            PilaBadgeKey(text: session.topology.badgeCode)
            PilaType.value.text(session.title, language: loc.language)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                .help(summary).accessibilityLabel(Text(verbatim: summary))
            if session.source == .antigravity {
                PilaType.quiet.text(session.dominantModel.shortCode).fixedSize().foregroundStyle(theme.pila.inkQuiet)
            }
            PilaType.value.text(duration).fixedSize()
            PilaType.value.text(formatCostTabular(session.costUSD)).fixedSize()
            if session.isPlayable, let replay = onOpenReplay {
                PilaLink(title: loc("pilaUsageReplay"), arrow: "→") {
                    CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
                    replay(session.id)
                }
                .padding(.leading, 4).help(loc("drillDownReplayHelp"))
            }
        }.frame(height: 24)
    }
}
