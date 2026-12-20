import SwiftUI

struct PilaCostView: View {
    let input: PilaCostInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let entries = InstrumentMath.capDisplayModels(
            input.usage.models.filter { $0.cost >= 0.005 }, maxRows: 6, byCost: true
        )
        let workspaces = resolveEffectiveWorkspaces(
            usage: input.usage, scope: input.activeScope, daily: input.daily, todayKey: input.todayKey
        )
        VStack(spacing: 8) {
            PilaUsageTicket(input: input, metric: .cost, lowerHeight: 90) {
                if input.activeScope == .today, let day = Int(input.todayKey.suffix(2)),
                   let delta = UsageTelemetryLogic.costDeltaPercent(
                       todayCost: input.usage.cost, daily: input.daily ?? [], todayDay: day
                   ) {
                    monoText(String(format: loc("vs7dAvgFmt"), formatSignedPercent(delta)).uppercased(),
                             8.5, color: theme.pila.readableMetaInk, tabular: true)
                }
            } lower: {
                PilaDailyBarcode(input: input, metric: .cost, entries: entries)
            }
            if input.drillDownPhase.activeDay != nil {
                PilaDrillDownCard(input: input.drillDown(.cost))
            }
            PilaCard(tone: .cool) {
                PilaModelArchive(input: input, metric: .cost, entries: entries)
                    .padding(16)
            }
            if !workspaces.isEmpty {
                PilaWorkspaces(input: input, workspaces: Array(workspaces.prefix(CostDrillDownMachine.maxSessions)))
            }
            if input.drillDownPhase.activeWorkspaceName != nil {
                PilaDrillDownCard(input: input.drillDown(.cost))
            }
            monoText(loc(costRateFootnoteKey(for: input.effectiveUsageSources)), 8.5, color: theme.pila.readableMetaInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - Shared ledger and stream ticket

extension PilaUsageInput {
    var activeScope: UsagePeriodScope { selectedScope?.wrappedValue ?? .month }
    var periodLabel: String { String(format: "%04d.%02d", year, month) }

    func drillDown(_ metric: DisplayTab) -> PilaDrillDownInput {
        PilaDrillDownInput(phase: drillDownPhase, metric: metric, showSourceBadge: showSourceBadge, actions: actions)
    }

    var inspectionKey: String {
        "\(periodLabel)-\(activeScope.rawValue)-\(usageFilter.rawValue)-\(AGYTheme.sourceMask(effectiveUsageSources))-\(deviceScopeRevision)"
    }
}

struct PilaUsageTicket<Readout: View, Lower: View>: View {
    let input: PilaUsageInput
    let metric: DisplayTab
    let lowerHeight: CGFloat
    @ViewBuilder let readout: () -> Readout
    @ViewBuilder let lower: () -> Lower
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        // The cut sits at the center of the gap. Budget both panes independently
        // so an optional source line never displaces content into the perforations.
        let metrics = PilaBridgeTicketMetrics(axis: .horizontalSeam)
        let upperHeight: CGFloat = 141 + (input.splitSummary == nil ? 0 : 20)
        let height = upperHeight + metrics.seamGap + lowerHeight
        PilaSplitTicketCard(metrics: metrics, splitFraction: (upperHeight + metrics.seamGap / 2) / height,
                            tone: .warm) {
            VStack(alignment: .leading, spacing: 0) {
                route.frame(height: 19).padding(.bottom, 10)
                HStack(spacing: 6) {
                    Text(loc(metric == .cost ? "cost" : "tokens"))
                        .font(.system(size: 17, weight: .medium)).tracking(-0.3)
                        .foregroundStyle(theme.pila.inkPrimary)
                    Spacer(minLength: 4)
                    readout()
                }
                .frame(height: 21)
                hero.frame(height: 34).padding(.top, 2)
                PilaPeriodSelector(selection: input.selectedScope, metric: metric)
                    .frame(height: 21).padding(.top, 8)
                if let summary = input.splitSummary {
                    splitLine(summary).frame(height: 12).padding(.top, 8)
                }
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 12)
        } secondary: {
            lower().padding(.horizontal, 14)
        }
        .frame(height: height)
    }

    private var route: some View {
        HStack(spacing: 8) {
            if metric == .tokens {
                HStack(spacing: 3) {
                    PilaDotMatrixGlyph(kind: .at)
                    PilaDotMatrixGlyph(kind: .braces)
                }
            }
            let name = metric == .cost ? "COST.LEDGER" : "TOKENS.STREAM"
            monoText("\(name) // \(input.periodLabel)", 8.5, weight: .medium,
                     color: theme.pila.readableMetaInk, tracking: 0.8)
            if input.sourceBreakdown?.isComplete == false {
                PilaOvalBadge(text: loc("sourcePartialTag"), accent: theme.pila.signalTextAmber)
            }
            Spacer(minLength: 4)
            PilaGlowDot(color: theme.pila.glowIndigo, size: 19, breathing: false)
        }
    }

    private var hero: some View {
        let usage = input.usage
        let cost = splitCurrencyParts(usage.cost)
        let tokens = splitTokenParts(usage.totalTokens)
        let isCost = metric == .cost
        return HStack(alignment: .bottom, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: isCost ? 0 : 2) {
                Text(isCost ? cost.prefix + cost.whole : tokens.number)
                    .font(.system(size: 27, weight: .medium).monospacedDigit()).tracking(-0.6)
                    .foregroundStyle(theme.pila.inkPrimary)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text(isCost ? cost.frac : tokens.unit)
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.pila.inkSecondary).fixedSize()
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                monoText("\(formatNumber(usage.totalMessages)) MSG", 8.5, color: theme.pila.readableMetaInk, tabular: true)
                monoText(isCost ? "\(formatTokensShort(usage.totalTokens).uppercased()) TOK" : formatCostTabular(usage.cost),
                         9.5, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
            }
            .fixedSize().padding(.bottom, 3)
        }
    }

    private func splitLine(_ summary: UsageSourceSplitSummary) -> some View {
        let sources = AgentSource.allCases.filter(summary.breakdown.requestedSources.contains)
        let partial = sources.filter(summary.isPartial)
        return HStack(spacing: 14) {
            ForEach(sources, id: \.self) { source in
                let flagged = summary.isPartial(source)
                let help = flagged ? String(format: loc("sourcePartialHelpFmt"), source.displayName) : source.displayName
                HStack(spacing: 4) {
                    if flagged {
                        Circle().fill(theme.pila.signalTextAmber).frame(width: 4, height: 4)
                    }
                    monoText(source.badgeCode + " " + (summary.percentage(source) ?? "—"), 8.5,
                             weight: .medium, color: theme.pila.readableMetaInk, tabular: true)
                }
                .help(help)
                .accessibilityElement(children: .combine)
                .accessibilityHint(help)
            }
            // A complete zero denominator cannot produce percentages either.
            // Don't label individual sources as missing in that case.
            if !summary.canShowPercentages && partial.isEmpty {
                Circle().fill(theme.pila.signalTextAmber).frame(width: 4, height: 4)
                    .help(loc("pilaAllZeroPeriod"))
            }
        }
    }
}

private struct PilaPeriodSelector: View {
    let selection: Binding<UsagePeriodScope>?
    let metric: DisplayTab
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryReduceMotion) private var reduceMotion
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var hovered: UsagePeriodScope?

    var body: some View {
        HStack(spacing: 5) {
            if let selection {
                ForEach(UsagePeriodScope.allCases, id: \.self) { scope in
                    let active = selection.wrappedValue == scope
                    let text = label(scope)
                    pill(text, active: active, highlighted: !isStaticRender && hovered == scope)
                        .modifier(TelemetryStaticSafeActionModifier(
                            isStaticRender: isStaticRender, cursorToken: "pila-\(metric)-scope-\(scope.rawValue)",
                            enabled: true, helpText: "", a11yLabel: text, isSelected: active,
                            onHoverChanged: { inside in
                                if inside || hovered == scope { hovered = inside ? scope : nil }
                            },
                            onActivate: {
                                guard !isStaticRender, selection.wrappedValue != scope else { return }
                                selection.wrappedValue = scope
                                CraftEngine.shared.perform(metric == .cost ? .costStrataShift : .tabDetent,
                                                           enabled: hapticsEnabled)
                            }
                        ))
                }
            } else {
                pill(label(.month), active: true, highlighted: false)
                monoText(loc("pilaMonthLockedHint"), 8.5, color: theme.pila.readableMetaInk)
                    .lineLimit(1)
            }
        }
        .help(selection == nil ? loc("pilaMonthLockedHint") : "")
    }

    private func label(_ scope: UsagePeriodScope) -> String {
        switch scope {
        case .today: return loc("periodTodayShort").uppercased()
        case .week: return loc("periodWeekShort").uppercased()
        case .month: return loc("periodMonthShort").uppercased()
        }
    }

    private func pill(_ text: String, active: Bool, highlighted: Bool) -> some View {
        monoText(text, 8.5, weight: active ? .medium : .regular,
                 color: active ? theme.pila.inkPrimary : theme.pila.readableMetaInk, tracking: 0.5)
            .frame(width: 58, height: 21)
            .background(Capsule().fill(theme.pila.cardElevated.opacity(active ? 1 : highlighted ? 0.65 : 0)))
            .animation(isStaticRender || reduceMotion ? nil : .easeOut(duration: 0.1), value: highlighted)
    }
}

// MARK: - Model focus and Tidewatch archive

/// Only the linked plots and rows subscribe. Resolve by row ID against the
/// current entries so a refreshed synthetic Other always uses its new members.
struct PilaFocusedContent<Content: View>: View {
    let input: PilaUsageInput
    let entries: [DisplayModelEntry]
    @ViewBuilder let content: (DisplayModelEntry?) -> Content
    @ObservedObject private var focusObservable: ModelFocusObservable
    @Binding private var fallbackID: String?
    @Environment(\.telemetryStaticRender) private var isStaticRender

    init(input: PilaUsageInput, entries: [DisplayModelEntry],
         @ViewBuilder content: @escaping (DisplayModelEntry?) -> Content) {
        self.input = input
        self.entries = entries
        self.content = content
        self.focusObservable = input.focusObservable ?? .inert
        self._fallbackID = input.focusObservable == nil ? input.focusedModelId : .constant(nil)
    }

    var body: some View {
        let id = input.focusObservable == nil ? fallbackID : (isStaticRender ? nil : focusObservable.focusedTarget?.rowId)
        content(entries.first { $0.id == id })
    }
}

struct PilaModelArchive: View {
    let input: PilaUsageInput
    let metric: DisplayTab
    let entries: [DisplayModelEntry]
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        let targets = entries.map(\.focusTarget)
        let attribution = input.sourceBreakdown?.modelSourcesById ?? [:]
        let sources = attribution.reduce(into: [String: Set<AgentSource>]()) { map, pair in
            map[pair.key.lowercased(), default: []].formUnion(pair.value)
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                monoText(String(format: "MODELS // %02d STRATA", entries.count), 8.5,
                         weight: .medium, color: theme.pila.readableMetaInk, tracking: 0.8)
                monoText("—", 10, color: theme.pila.inkSecondary)
            }
            .padding(.bottom, 10)
            if entries.isEmpty {
                monoText(loc("noData"), 9, color: theme.pila.readableMetaInk)
            }
            PilaFocusedContent(input: input, entries: entries) { focused in
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    let known = entry.focusTarget.memberIds.reduce(into: Set<AgentSource>()) { result, id in
                        result.formUnion(sources[id] ?? [])
                    }
                    modelRow(index, entry, sources: known, focusedID: focused?.id)
                }
            }
        }
        .onAppear { reconcile(targets) }
        .onChange(of: targets) { reconcile($0) }
        .onChange(of: input.inspectionKey) { _ in setFocus(nil) }
        .onChange(of: panelVisible) { if !$0 { setFocus(nil) } }
        .onDisappear { setFocus(nil) }
    }

    private var currentTarget: ModelFocusTarget? {
        if let observable = input.focusObservable { return observable.focusedTarget }
        return input.focusedModelId.wrappedValue.map(ModelFocusTarget.single)
    }

    private func reconcile(_ targets: [ModelFocusTarget]) {
        let next = InstrumentMath.reconcileFocusedTarget(currentTarget, validTargets: targets)
        setFocus(next)
    }

    private func setFocus(_ target: ModelFocusTarget?) {
        guard !isStaticRender else { return }
        if input.focusedModelId.wrappedValue != target?.rowId {
            input.focusedModelId.wrappedValue = target?.rowId
        }
        if let observable = input.focusObservable, observable.focusedTarget != target {
            observable.setFocusedTarget(target)
        }
    }

    private func modelRow(_ index: Int, _ entry: DisplayModelEntry, sources: Set<AgentSource>,
                          focusedID: String?) -> some View {
        let model = entry.usage
        let focused = focusedID == entry.id
        let dimmed = focusedID != nil && !focused
        let value = metric == .cost ? model.cost : Double(model.totalTokens)
        let total = metric == .cost ? input.usage.cost : Double(input.usage.totalTokens)
        let share = total > 0 ? min(1, max(0, value / total)) : 0
        let amount = metric == .cost ? formatCostTabular(model.cost) : formatTokensShort(model.totalTokens).uppercased()
        return HStack(spacing: 6) {
            monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
            if input.showSourceBadge && !sources.isEmpty {
                SourceAttributionIconCluster(sources: sources, color: theme.pila.inkSecondary)
            }
            PilaOvalBadge(text: entry.focusTarget.shortCode, tone: .cool).fixedSize()
            Text(model.name).font(.system(size: 9.5, weight: focused ? .medium : .regular))
                .foregroundStyle(focused ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            // Fade marks only. Text must retain its full contrast even out of focus.
            Canvas { context, size in
                for i in 0..<20 {
                    let filled = Double(i) < (share * 20).rounded()
                    let point = CGPoint(x: 2 + CGFloat(i) * 4, y: size.height / 2)
                    context.fillCircle(at: point, radius: filled ? 1.35 : 0.85,
                                       color: filled ? theme.pila.inkPrimary : theme.pila.decorativeInk)
                }
            }
            .frame(width: 80, height: 8).opacity(dimmed ? 0.42 : 1).accessibilityHidden(true)
            monoText(String(format: "%.1f%%", 100 * share), 8.5, color: theme.pila.readableMetaInk, tabular: true)
                .frame(width: 36, alignment: .trailing)
            monoText(amount, 9.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 62, alignment: .trailing).fixedSize()
        }
        .padding(.horizontal, 4).frame(height: 21)
        .background(Capsule().fill(theme.pila.cardElevated.opacity(focused ? 1 : 0)))
        .contentShape(Rectangle())
        .help(model.name)
        .onHover { inside in
            guard !isStaticRender, panelVisible else { return }
            if inside, currentTarget?.rowId != entry.id {
                setFocus(entry.focusTarget)
                CraftEngine.shared.perform(metric == .cost ? .costStrataShift : .tokenStreamLock, enabled: hapticsEnabled)
            } else if !inside, currentTarget?.rowId == entry.id {
                setFocus(nil)
            }
        }
        .allowsHitTesting(!isStaticRender)
    }
}

// MARK: - Complete calendar, shared by both metrics

private struct PilaDailySeries {
    let dailyLookup: [Int: DailyUsage]
    let slots: [PilaCalendarBarInput]
    let bars: [PilaBarcodeBar]
    let average: Double
    let maximum: Double

    init(input: PilaUsageInput, metric: DisplayTab, target: ModelFocusTarget?) {
        let count = AppDate.daysInMonth(year: input.year, month: input.month) ?? 30
        let lookup = Dictionary((input.daily ?? []).map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let isCost = metric == .cost
        let calendar = (1...count).map { day -> PilaCalendarBarInput in
            let key = AppDate.formatDayKey(year: input.year, month: input.month, day: day)
            let future = key > input.todayKey
            let usage = lookup[day]
            var value = 0.0
            if !future, let usage {
                if let target {
                    for model in usage.models where target.memberIds.contains(model.id.lowercased()) {
                        value += isCost ? model.cost : Double(model.totalTokens)
                    }
                } else {
                    value = isCost ? usage.cost : Double(usage.totalTokens)
                }
            }
            return PilaCalendarBarInput(dayKey: key, dayOfMonth: day, value: CoreKit.nonNeg(value),
                                        isMissing: !future && usage == nil, isFuture: future, isToday: key == input.todayKey)
        }
        dailyLookup = lookup
        slots = calendar
        bars = PilaBarcodeLayout.build(slots: calendar, availableWidth: 368)
        maximum = calendar.map(\.value).max() ?? 0
        if target == nil {
            let measured = calendar.compactMap { $0.isFuture ? nil : lookup[$0.dayOfMonth] }
            average = UsageTelemetryLogic.dailyAverage(daily: measured, modeIsCost: isCost)
        } else {
            // Match dailyAverage's active-day denominator for the projected model.
            let positive = calendar.map(\.value).filter { $0 > 0 }
            average = positive.isEmpty ? 0 : positive.reduce(0, +) / Double(positive.count)
        }
    }
}

struct PilaDailyBarcode: View {
    let input: PilaUsageInput
    let metric: DisplayTab
    let entries: [DisplayModelEntry]

    var body: some View {
        PilaFocusedContent(input: input, entries: entries) { focused in
            let target = focused?.focusTarget
            PilaBarcodeInspection(input: input, metric: metric, target: target,
                                  series: PilaDailySeries(input: input, metric: metric, target: target))
                .id(input.inspectionKey)
        }
    }
}

/// Keep cursor updates local to this strip. The monthly projection and cached
/// bar geometry are built outside this view, never during a day-to-day sweep.
private struct PilaBarcodeInspection: View {
    let input: PilaUsageInput
    let metric: DisplayTab
    let target: ModelFocusTarget?
    let series: PilaDailySeries
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var hoveredKey: String?

    var body: some View {
        let pinned = series.slots.first { $0.dayOfMonth == input.drillDownPhase.activeDay }
        let hovered = isStaticRender ? nil : series.slots.first { $0.dayKey == hoveredKey }
        let route = metric == .cost ? "DAILY" : "THROUGHPUT"
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                monoText("\(route) // \(target?.shortCode ?? input.periodLabel)", 8.5, weight: .medium,
                         color: theme.pila.readableMetaInk, tracking: 0.8)
                Spacer(minLength: 0)
                if let slot = hovered ?? pinned {
                    let sources = daySources(slot)
                    if input.showSourceBadge && !sources.isEmpty {
                        SourceAttributionIconCluster(sources: sources, color: theme.pila.inkSecondary)
                    }
                    let prefix = String(format: hovered == nil ? "◆ D%02d" : "DAY %02d", slot.dayOfMonth)
                    monoText("\(prefix) · \(readout(slot))", 9, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                } else {
                    let avg = String(format: loc("avgFmt"), formatted(series.average))
                    let peak = String(format: loc("maxFmt"), formatted(series.maximum))
                    monoText("\(avg)/D · \(peak)", 8.5, color: theme.pila.readableMetaInk, tabular: true)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(height: 12).padding(.bottom, 8)
            PilaPillBarcodeView(bars: series.bars, focusedDayKey: pinned?.dayKey,
                                onHoverDay: { key in
                                    guard !isStaticRender, panelVisible else { return }
                                    hoveredKey = key
                                }, onSelectDay: select)
                .frame(height: 32)
                .pointingCursor("pila-\(metric)-daily", enabled: input.actions.onToggleDay != nil)
                .accessibilityRepresentation {
                    ForEach(series.slots, id: \.dayKey) { slot in
                        Text("\(slot.dayKey) · \(readout(slot))")
                            .accessibilityAction { select(slot.dayKey) }
                    }
                }
            HStack {
                tick(1)
                Spacer()
                if series.maximum == 0 {
                    monoText(loc("pilaAllZeroPeriod"), 8.5, color: theme.pila.readableMetaInk)
                } else {
                    tick((series.slots.count + 1) / 2)
                }
                Spacer()
                tick(series.slots.count)
            }
            .frame(height: 11).padding(.top, 3)
        }
        .onChange(of: panelVisible) { if !$0 && !isStaticRender { hoveredKey = nil } }
    }

    private func tick(_ day: Int) -> some View {
        monoText(String(format: "%02d", day), 7.5, color: theme.pila.readableMetaInk, tabular: true)
            .frame(width: 12)
    }

    private func formatted(_ value: Double) -> String {
        metric == .cost ? formatCostTabular(value) : formatTokensShort(safeRoundedInt(value, min: 0, max: Int.max)).uppercased()
    }

    private func readout(_ slot: PilaCalendarBarInput) -> String {
        if slot.isFuture { return "FUTURE" }
        if slot.isMissing { return loc("noData").uppercased() }
        return formatted(slot.value)
    }

    private func daySources(_ slot: PilaCalendarBarInput) -> Set<AgentSource> {
        guard input.showSourceBadge, !slot.isFuture, let day = series.dailyLookup[slot.dayOfMonth] else { return [] }
        let attribution = input.dailyModelSources[slot.dayKey] ?? input.sourceBreakdown?.dailyModelSources[slot.dayKey]
        let map = attribution ?? input.sourceBreakdown?.modelSourcesById ?? [:]
        let ids = Set(day.models.map { $0.id.lowercased() })
        return map.reduce(into: Set<AgentSource>()) { sources, pair in
            let id = pair.key.lowercased()
            if ids.contains(id), target?.memberIds.contains(id) != false { sources.formUnion(pair.value) }
        }
    }

    private func select(_ key: String) {
        guard !isStaticRender, let toggle = input.actions.onToggleDay,
              let day = series.slots.first(where: { $0.dayKey == key })?.dayOfMonth else { return }
        CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
        toggle(day, series.dailyLookup[day])
    }
}

// MARK: - Workspaces

private struct PilaWorkspaces: View {
    let input: PilaCostInput
    let workspaces: [WorkspaceUsage]
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        let breakdown = input.sourceBreakdown
        let approximate = breakdown?.workspaceSharesAreApproximate == true || breakdown?.workspaceAttributionIsTop5Truncated == true
        PilaCard(tone: .warm) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    monoText(String(format: "WORKSPACES // %02d", workspaces.count), 8.5, weight: .medium,
                             color: theme.pila.readableMetaInk, tracking: 0.8)
                    Spacer()
                    if approximate {
                        PilaOvalBadge(text: loc("workspaceKnownSourcesTag")).help(loc("workspaceApproxFootnote"))
                    } else if let selected = workspaces.first(where: { $0.name == input.drillDownPhase.activeWorkspaceName }),
                              input.usage.cost > 0 {
                        monoText(String(format: "◆ %.1f%%", selected.cost / input.usage.cost * 100),
                                 8.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                    }
                }
                .padding(.bottom, 8)
                ForEach(Array(workspaces.enumerated()), id: \.element.id) { index, ws in
                    PilaWorkspaceRow(input: input, index: index, workspace: ws, approximate: approximate)
                }
            }
            .padding(14)
        }
    }
}

private struct PilaWorkspaceRow: View {
    let input: PilaCostInput
    let index: Int
    let workspace: WorkspaceUsage
    let approximate: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var hovered = false

    private var sources: Set<AgentSource> {
        input.sourceBreakdown?.workspaceKnownSourcesByName[workspace.name] ?? []
    }

    private var verifiedRepo: WorkspaceGitOutcome? {
        let outcome = input.gitOutcomes[workspace.name]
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
            let breakdown = input.sourceBreakdown
            let localCost = TopWorkspacesSection.resolvedVerifiedLocalCost(
                workspaceName: workspace.name, outcome: outcome,
                localWorkspaceCostByName: breakdown?.localWorkspaceCostByName ?? [:],
                ambiguousLocalWorkspaceNames: breakdown?.ambiguousLocalWorkspaceNames ?? [],
                localWorkspaceCostIsIncomplete: breakdown?.localWorkspaceCostIsIncomplete ?? true
            )
            if outcome.commitCount == 0 {
                lines.append(loc("gitTooltipZeroFmt"))
                if outcome.hasUncommittedChanges { lines.append(loc("gitDirtyWorkingTreeNote")) }
            } else if let summary = TopWorkspacesSection.formatGitOutcomeSummary(
                outcome: outcome, localWorkspaceCost: localCost, loc: loc
            ) {
                lines.append(summary)
            }
        } else if input.gitOutcomes[workspace.name]?.status == .missingDirectory {
            lines.append(loc("gitDirRemovedNote"))
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        let selected = input.drillDownPhase.activeWorkspaceName == workspace.name
        let highlighted = selected || (!isStaticRender && hovered)
        let amount = formatCostTabular(workspace.cost)
        let row = HStack(spacing: 5) {
            monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
            if input.actions.onToggleWorkspace != nil || selected {
                monoText(selected ? "▾" : "▸", 8, color: selected ? theme.pila.inkPrimary : theme.pila.readableMetaInk)
            }
            if input.showSourceBadge && !sources.isEmpty {
                SourceAttributionIconCluster(sources: sources, color: theme.pila.inkSecondary)
            }
            Text(workspace.name)
                .font(.system(size: 9.5, weight: selected ? .medium : .regular))
                .foregroundStyle(highlighted ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let outcome = verifiedRepo {
                let commits = String(format: loc("gitCommitsShortFmt"), outcome.commitCount)
                let delta = GitOutcomeLogic.formatCompactLineDelta(insertions: outcome.insertions, deletions: outcome.deletions)
                monoText(outcome.commitCount == 0 ? loc("gitZeroCommits") : "\(commits) \(delta)",
                         8.5, color: theme.pila.readableMetaInk, tabular: true).fixedSize()
            }
            monoText(amount, 9.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 56, alignment: .trailing).fixedSize()
        }
        .padding(.horizontal, 4).frame(height: 21)
        .background(Capsule().fill(theme.pila.cardElevated.opacity(highlighted ? 1 : 0)))

        if let toggle = input.actions.onToggleWorkspace {
            let help = tooltip
            row.modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: isStaticRender, cursorToken: "pila-ws-\(workspace.name)",
                enabled: true, helpText: help, a11yLabel: "\(help)\n\(amount)", isSelected: selected,
                onHoverChanged: { hovered = $0 },
                onActivate: {
                    guard !isStaticRender else { return }
                    CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
                    toggle(workspace)
                }
            ))
        } else {
            row.help(tooltip)
        }
    }
}

// MARK: - Inline day and workspace detail

struct PilaDrillDownCard: View {
    let input: PilaDrillDownInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var closeHovered = false

    var body: some View {
        if let target = input.phase.activeTarget {
            PilaCard(tone: .warm, cornerRadius: 13) {
                VStack(alignment: .leading, spacing: 8) {
                    header(target)
                    Rectangle().fill(theme.pila.hairlineWarm).frame(height: 0.75)
                    details
                }
                .padding(14)
            }
        }
    }

    private func header(_ target: CostDrillDownTarget) -> some View {
        let label: String
        switch target {
        case .day(let date, let day, _): label = String(format: "D%02d · %@", day, date)
        case .workspace(let name, _): label = name.uppercased()
        }
        let isTokens = input.metric == .tokens
        let tag = loc(isTokens ? "drillDownLocalTopCostTag" : "drillDownTopSessionsTag").uppercased()
        return HStack(spacing: 6) {
            monoText(label, 9, weight: .semibold, color: theme.pila.inkPrimary, tabular: true)
                .lineLimit(1).truncationMode(.middle).help(label)
            monoText("// \(tag)", 8.5, color: theme.pila.readableMetaInk, tracking: 0.4)
                .fixedSize().help(isTokens ? loc("drillDownLocalTopCostHint") : "")
            Spacer(minLength: 0)
            if let close = input.actions.onCollapseDrillDown {
                let help = loc("drillDownCloseHelp")
                monoText("✕", 9, weight: .medium, color: theme.pila.inkPrimary)
                    .frame(width: 28, height: 18)
                    .background(Capsule().fill(theme.pila.cardElevated.opacity(closeHovered && !isStaticRender ? 1 : 0.75)))
                    .modifier(TelemetryStaticSafeActionModifier(
                        isStaticRender: isStaticRender, cursorToken: "pila-\(input.metric)-close",
                        enabled: true, helpText: help, a11yLabel: help, isSelected: false,
                        onHoverChanged: { closeHovered = $0 },
                        onActivate: {
                            guard !isStaticRender else { return }
                            CraftEngine.shared.perform(.chronometerUnpin, enabled: hapticsEnabled)
                            close()
                        }
                    ))
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        switch input.phase {
        case .collapsed:
            EmptyView()
        case .loading:
            notice("drillDownLoading")
        case .prunedArchiveOnly:
            notice("drillDownPrunedNotice")
        case .empty:
            notice(input.phase.activeWorkspaceName != nil ? "noData" : "drillDownEmptyDay")
        case .loaded(_, let sessions):
            VStack(spacing: 0) {
                ForEach(Array(sessions.prefix(CostDrillDownMachine.maxSessions).enumerated()), id: \.offset) { index, session in
                    PilaSessionDetailRow(index: index, session: session, showSourceBadge: input.showSourceBadge,
                                         onOpenReplay: input.actions.onOpenReplay)
                }
            }
        }
    }

    private func notice(_ key: String) -> some View {
        monoText(loc(key), 9, color: theme.pila.readableMetaInk)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PilaSessionDetailRow: View {
    let index: Int
    let session: SessionSummaryDigest
    let showSourceBadge: Bool
    let onOpenReplay: ((String) -> Void)?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStaticRender
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @State private var hovered = false

    private var duration: String {
        let seconds = safeRoundedInt(session.durationSec, min: 0)
        if seconds < 60 { return "\(seconds)s" }
        let hours = seconds / 3600
        let minutes = seconds % 3600 / 60
        if hours == 0 { return "\(minutes)m" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }

    var body: some View {
        let canReplay = session.isPlayable && onOpenReplay != nil
        let highlighted = hovered && !isStaticRender
        let amount = formatCostTabular(session.costUSD)
        let prefix = showSourceBadge ? "[\(session.source.displayName)] " : ""
        let summary = "\(prefix)\(session.title) · \(formatTokensShort(session.totalTokens).uppercased()) TOK"
        let row = HStack(spacing: 5) {
            monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
            if showSourceBadge {
                AgentSourceIcon(source: session.source, size: 11, color: theme.pila.inkSecondary)
            }
            PilaOvalBadge(text: session.topology.badgeCode, tone: .warm).fixedSize()
            Text(session.title)
                .font(.system(size: 9.5, weight: highlighted ? .medium : .regular))
                .foregroundStyle(highlighted ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if session.source == .antigravity {
                monoText(session.dominantModel.shortCode, 8.5, color: theme.pila.readableMetaInk).fixedSize()
            }
            monoText(duration, 8.5, color: theme.pila.readableMetaInk, tabular: true).fixedSize()
            monoText(amount, 9.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 45, alignment: .trailing).fixedSize()
            if canReplay {
                PilaOvalBadge(text: loc("drillDownReplayBtn"), tone: .warm).fixedSize()
            }
        }
        .padding(.horizontal, 4).frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 6).fill(theme.pila.cardElevated.opacity(highlighted ? 1 : 0)))

        if canReplay, let replay = onOpenReplay {
            let help = "\(summary)\n\(loc("drillDownReplayHelp"))"
            row.modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: isStaticRender, cursorToken: "pila-replay-\(session.source)-\(session.id)",
                enabled: true, helpText: help,
                a11yLabel: "\(summary) · \(session.topology.badgeCode) · \(duration) · \(amount) · \(loc("drillDownReplayBtn"))",
                isSelected: false, onHoverChanged: { hovered = $0 },
                onActivate: {
                    guard !isStaticRender else { return }
                    CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
                    replay(session.id)
                }
            ))
        } else {
            row.help(summary)
                .onHover { if !isStaticRender { hovered = $0 } }
                .allowsHitTesting(!isStaticRender)
        }
    }
}
