import SwiftUI

struct PilaCostView: View {
    let input: PilaCostInput

    var body: some View {
        PilaUsageBridge(input: input, metric: .cost)
            .id(input.focusObservable.map(ObjectIdentifier.init))
    }
}

/// Legacy shell adapter. Only the period binding is read here. The router and
/// focus channel have stable identities across equal-snapshot callback changes.
struct PilaUsageBridge: View {
    let input: PilaUsageInput
    let metric: DisplayTab
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @StateObject private var fallback = ModelFocusBox()
    @State private var router: PilaUsageRouter

    init(input: PilaUsageInput, metric: DisplayTab) {
        self.input = input
        self.metric = metric
        _router = State(initialValue: PilaUsageRouter(actions: input.actions, onSelectScope: { _ in }, onFocus: { _ in }))
    }

    var body: some View {
        let focus = input.focusObservable ?? fallback.observable
        let snapshot = renderSnapshot(updating: router, focus: focus)
        Group {
            if metric == .cost {
                PilaCostRenderedView(snapshot: snapshot, router: router, focusObservable: focus).equatable()
            } else {
                PilaTokensRenderedView(snapshot: snapshot, router: router, focusObservable: focus).equatable()
            }
        }
        .background {
            if input.focusObservable == nil {
                PilaFocusBinding(id: input.focusedModelId, observable: focus, snapshot: snapshot)
            }
        }
    }

    private func renderSnapshot(updating router: PilaUsageRouter, focus: ModelFocusObservable) -> PilaUsageRenderSnapshot {
        let actions = input.actions
        router.actions = actions
        router.onSelectScope = { [selection = input.selectedScope] in selection?.wrappedValue = $0 }
        router.onFocus = { [id = input.focusedModelId, usesBinding = input.focusObservable == nil] target in
            focus.setFocusedTarget(target)
            if usesBinding, id.wrappedValue != target?.rowId { id.wrappedValue = target?.rowId }
        }
        // The legacy input has no epoch. All data and action capabilities are
        // compared by value, with live callbacks resolved through the router.
        let context = PilaRenderContext(revision: 0, effectiveUsageSources: input.effectiveUsageSources,
            usageFilter: input.usageFilter, deviceScopeRevision: input.deviceScopeRevision,
            theme: theme.cacheKey, language: loc.language)
        return PilaUsageRenderSnapshot(context: context, metric: metric, usage: input.usage, bundle: input.bundle,
            daily: input.daily ?? input.bundle?.dailyBreakdown, selectedScope: input.selectedScope?.wrappedValue,
            year: input.year, month: input.month, todayKey: input.todayKey,
            sourceBreakdown: input.sourceBreakdown, splitSummary: input.splitSummary,
            dailyModelSources: input.dailyModelSources, gitOutcomes: input.gitOutcomes,
            drillDownPhase: input.drillDownPhase, focusedModel: nil, showSourceBadge: input.showSourceBadge,
            canToggleDay: actions.onToggleDay != nil, canToggleWorkspace: actions.onToggleWorkspace != nil,
            canCollapseDrillDown: actions.onCollapseDrillDown != nil, canOpenReplay: actions.onOpenReplay != nil)
    }
}

extension PilaUsageRenderSnapshot {
    var activeScope: UsagePeriodScope { selectedScope ?? .month }
    var periodLabel: String { String(format: "%04d.%02d", year, month) }

    var inspectionKey: String {
        "\(metric)-\(periodLabel)-\(todayKey)-\(selectedScope?.rawValue ?? "locked")-\(context.usageFilter.rawValue)-\(AGYTheme.sourceMask(context.effectiveUsageSources))-\(context.deviceScopeRevision)"
    }

    @MainActor func drillDown(router: PilaUsageRouter) -> PilaDrillDownInput {
        let actions = PilaUsageActions(onToggleDay: nil, onToggleWorkspace: nil,
            onCollapseDrillDown: canCollapseDrillDown ? { router.actions.onCollapseDrillDown?() } : nil,
            onOpenReplay: canOpenReplay ? { router.actions.onOpenReplay?($0) } : nil)
        return PilaDrillDownInput(phase: drillDownPhase, metric: metric, showSourceBadge: showSourceBadge, actions: actions)
    }
}

struct PilaCostRenderedView: View, Equatable {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let focusObservable: ModelFocusObservable?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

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
        VStack(spacing: 8) {
            PilaUsageHero(snapshot: snapshot, router: router) {
                PilaDailyTrend(snapshot: snapshot, focus: focus)
            }
            if snapshot.drillDownPhase.activeDay != nil {
                PilaDrillDownCard(input: snapshot.drillDown(router: router))
            }
            PilaCostModels(snapshot: snapshot, entries: entries, focus: focus)
            if !workspaces.isEmpty {
                PilaWorkspaces(snapshot: snapshot, router: router,
                               workspaces: Array(workspaces.prefix(CostDrillDownMachine.maxSessions)))
            }
            if snapshot.drillDownPhase.activeWorkspaceName != nil {
                PilaDrillDownCard(input: snapshot.drillDown(router: router))
            }
            monoText(loc(costRateFootnoteKey(for: snapshot.context.effectiveUsageSources)), 8.5,
                     color: theme.pila.readableMetaInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(PilaUsagePage(focus: focus, inspectionKey: snapshot.inspectionKey))
    }
}

// MARK: - Narrow focus subscriptions

/// Mirror a standalone binding without making the page depend on its value.
/// Preserve the full target when an aggregated row writes back just its ID.
private struct PilaFocusBinding: View {
    @Binding var id: String?
    let observable: ModelFocusObservable
    let snapshot: PilaUsageRenderSnapshot
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.telemetryStaticRender) private var staticRender

    var body: some View {
        let scope = UsageFocusScope(tab: snapshot.metric, period: snapshot.activeScope,
            monthKey: snapshot.inspectionKey, visualMode: .pila, usageFilter: snapshot.context.usageFilter,
            effectiveSourcesMask: AGYTheme.sourceMask(snapshot.context.effectiveUsageSources),
            deviceScopeRevision: snapshot.context.deviceScopeRevision, isPanelVisible: visible && !staticRender)
        Color.clear
            .onAppear {
                observable.syncScope(scope)
                if visible && !staticRender { observable.setFocusedModelId(id) }
            }
            .onChange(of: scope) { observable.syncScope($0) }
            .onChange(of: id) { next in
                if observable.focusedModelId != next { observable.setFocusedModelId(next) }
            }
    }
}

@MainActor struct PilaUsageFocus {
    let observable: ModelFocusObservable?
    let fallback: ModelFocusTarget?
    let targets: [ModelFocusTarget]
    let router: PilaUsageRouter

    var current: ModelFocusTarget? {
        if let observable { return observable.focusedTarget }
        return fallback
    }

    func resolved(_ target: ModelFocusTarget?) -> ModelFocusTarget? {
        InstrumentMath.reconcileFocusedTarget(target, validTargets: targets)
    }
}

struct PilaModelFocusObserver<Content: View>: View {
    let focus: PilaUsageFocus
    @ObservedObject private var observable: ModelFocusObservable
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    @ViewBuilder let content: (ModelFocusTarget?) -> Content

    init(_ focus: PilaUsageFocus, @ViewBuilder content: @escaping (ModelFocusTarget?) -> Content) {
        self.focus = focus
        self.observable = focus.observable ?? .inert
        self.content = content
    }

    var body: some View {
        let target = focus.observable == nil ? focus.fallback : observable.focusedTarget
        content(staticRender ? focus.resolved(observable.staticTarget) : (visible ? focus.resolved(target) : nil))
    }
}

struct PilaUsagePage: ViewModifier {
    let focus: PilaUsageFocus
    let inspectionKey: String
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    var gate = PilaMotionGate()

    func body(content: Content) -> some View {
        let animated = gate.allows(true)
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .allowsHitTesting(visible && !staticRender)
            .transaction { transaction in
                if !animated {
                    transaction.disablesAnimations = true
                    transaction.animation = nil
                }
            }
            .background {
                PilaModelFocusObserver(focus) { _ in
                    Color.clear
                        .onAppear { reconcile() }
                        .onChange(of: focus.targets) { _ in reconcile() }
                        .onChange(of: focus.current) { _ in reconcile() }
                }
            }
            .onChange(of: inspectionKey) { _ in clear() }
            .onChange(of: visible) { if !$0 { clear() } }
            .onDisappear { clear() }
    }

    private func reconcile() {
        let resolved = visible ? focus.resolved(focus.current) : nil
        guard !staticRender, focus.current != resolved else { return }
        focus.router.onFocus(resolved)
    }

    private func clear() {
        if !staticRender { focus.router.onFocus(nil) }
    }
}

// MARK: - Shared period and totals

extension Localizer {
    var pilaModels: String { language == .en ? "MODELS" : self("colModel") }

    func pilaPeriod(_ scope: UsagePeriodScope) -> String {
        switch scope {
        case .today: return self("periodTodayShort").uppercased()
        case .week: return self("periodWeekShort").uppercased()
        case .month: return self("periodMonthShort").uppercased()
        }
    }
}

struct PilaUsageHero<Detail: View>: View {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    @ViewBuilder let detail: () -> Detail
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.telemetryStaticRender) private var staticRender
    var gate = PilaMotionGate()

    var body: some View {
        PilaCard(tone: .warm) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(loc(snapshot.metric == .cost ? "cost" : "tokens"))
                        .font(.system(size: 16, weight: .medium)).tracking(-0.3)
                        .foregroundStyle(theme.pila.inkPrimary)
                    monoText(snapshot.periodLabel, 8.5, color: theme.pila.readableMetaInk)
                    if snapshot.sourceBreakdown?.isComplete == false {
                        PilaOvalBadge(text: loc("sourcePartialTag"), accent: theme.pila.signalTextAmber)
                    }
                    Spacer(minLength: 0)
                    if snapshot.metric == .cost, snapshot.activeScope == .today,
                       let day = Int(snapshot.todayKey.suffix(2)),
                       let delta = UsageTelemetryLogic.costDeltaPercent(todayCost: snapshot.usage.cost,
                           daily: snapshot.daily ?? [], todayDay: day) {
                        monoText(String(format: loc("vs7dAvgFmt"), formatSignedPercent(delta)),
                                 8.5, color: theme.pila.readableMetaInk, tabular: true)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                total
                track
                if let summary = snapshot.splitSummary { splitLine(summary) }
                Rectangle().fill(theme.pila.hairlineWarm).frame(height: 0.75)
                detail()
            }
            .padding(14)
        }
    }

    private var total: some View {
        let usage = snapshot.usage
        let cost = splitCurrencyParts(usage.cost)
        let tokens = splitTokenParts(usage.totalTokens)
        let isCost = snapshot.metric == .cost
        return HStack(alignment: .bottom, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: isCost ? 0 : 2) {
                Text(isCost ? cost.prefix + cost.whole : tokens.number)
                    .font(.system(size: 28, weight: .medium).monospacedDigit()).tracking(-0.6)
                    .foregroundStyle(theme.pila.inkPrimary)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text(isCost ? cost.frac : tokens.unit)
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.pila.inkSecondary).fixedSize()
            }
            .contentTransition(gate.allows(true) ? .numericText() : .identity)
            .animation(PilaMotion.gated(PilaMotion.dataSettle, gate: gate),
                       value: isCost ? formatCostTabular(usage.cost) : tokens.number + tokens.unit)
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

    private var track: some View {
        let locked = snapshot.selectedScope == nil
        return VStack(alignment: .leading, spacing: 5) {
            PilaSegmentedTrack(options: UsagePeriodScope.allCases, selection: snapshot.activeScope,
                               tone: .elevated, locked: locked) { scope in
                guard visible, !staticRender, !locked, scope != snapshot.activeScope else { return }
                router.onSelectScope(scope)
                CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
            } label: { scope, selected in
                VStack(spacing: 1) {
                    Text(loc.pilaPeriod(scope)).font(.mono(7.5, weight: selected ? .semibold : .regular))
                    if let bundle = snapshot.bundle {
                        let usage = bundle.usage(for: scope)
                        Text(snapshot.metric == .cost ? formatCost(usage.cost) : formatTokensShort(usage.totalTokens).uppercased())
                            .font(.mono(9, weight: .medium, tabular: true))
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.75)
                .padding(.vertical, 4)
            }
            if locked {
                monoText(loc("pilaMonthLockedHint"), 8.5, color: theme.pila.readableMetaInk)
            }
        }
        .help(locked ? loc("pilaMonthLockedHint") : "")
    }

    private func splitLine(_ summary: UsageSourceSplitSummary) -> some View {
        let sources = AgentSource.allCases.filter(summary.breakdown.requestedSources.contains)
        let zero = !summary.canShowPercentages && !sources.contains(where: summary.isPartial)
            && (snapshot.metric == .cost ? summary.breakdown.totalCostUSD == 0 : summary.breakdown.totalTokens == 0)
        return HStack(spacing: 14) {
            ForEach(sources, id: \.self) { source in
                let flagged = summary.isPartial(source)
                let help = flagged ? String(format: loc("sourcePartialHelpFmt"), source.displayName)
                    : zero ? loc("pilaAllZeroPeriod") : source.displayName
                HStack(spacing: 4) {
                    if flagged || (zero && source == sources.first) {
                        Circle().fill(theme.pila.signalTextAmber).frame(width: 4, height: 4)
                    }
                    monoText(source.badgeCode + " " + (summary.percentage(source) ?? "—"), 8.5,
                             weight: .medium, color: theme.pila.readableMetaInk, tabular: true)
                }
                .help(help)
                .accessibilityElement(children: .combine)
                .accessibilityHint(help)
            }
        }
    }
}

// MARK: - Shared calendar

private struct PilaDailySeries {
    let days: [String: DailyUsage]
    let slots: [PilaCalendarBarInput]
    let isCost: Bool
    let cliffDayKeys: Set<String>
    let activeKeys: Set<String>
    let sourceLabels: [String: String]

    init(_ snapshot: PilaUsageRenderSnapshot) {
        let daily = snapshot.daily ?? []
        let lookup = Dictionary(daily.map { ($0.dateString, $0) }, uniquingKeysWith: { _, last in last })
        let cost = snapshot.metric == .cost
        let count = AppDate.daysInMonth(year: snapshot.year, month: snapshot.month) ?? 30
        days = lookup
        isCost = cost
        slots = (1...count).map { day in
            let key = AppDate.formatDayKey(year: snapshot.year, month: snapshot.month, day: day)
            let future = key > snapshot.todayKey
            let usage = lookup[key]
            let value = usage.map { cost ? $0.cost : Double($0.totalTokens) } ?? 0
            return PilaCalendarBarInput(dayKey: key, dayOfMonth: day, value: value,
                isMissing: !future && usage == nil, isFuture: future, isToday: key == snapshot.todayKey)
        }
        cliffDayKeys = cost ? [] : Set(daily.filter { $0.cacheCliffs > 0 }.map(\.dateString))
        // Resolve attribution once per snapshot. A scrub only looks up the day.
        sourceLabels = !snapshot.showSourceBadge ? [:] : lookup.mapValues { day in
            let map = snapshot.dailyModelSources[day.dateString] ?? snapshot.sourceBreakdown?.dailyModelSources[day.dateString]
                ?? snapshot.sourceBreakdown?.modelSourcesById ?? [:]
            let ids = Set(day.models.map { $0.id.lowercased() })
            let sources = map.reduce(into: Set<AgentSource>()) { result, pair in
                if ids.contains(pair.key.lowercased()) { result.formUnion(pair.value) }
            }
            return AgentSource.allCases.filter(sources.contains).map(\.badgeCode).joined(separator: " · ")
        }
        switch snapshot.activeScope {
        case .month: activeKeys = []
        case .today: activeKeys = [snapshot.todayKey]
        case .week: activeKeys = Set(ScanCalendarIdentity.weekDayKeys(containingDayKey: snapshot.todayKey))
        }
    }

    func focusedPlots(_ targets: [ModelFocusTarget], base: PilaDailyColumnLayout) -> [String: PilaDailyColumnLayout] {
        let rows = Dictionary(targets.flatMap { target in target.memberIds.map { ($0, target.rowId) } },
                              uniquingKeysWith: { _, last in last })
        var amounts = [String: [String: Double]]()
        for (key, day) in days {
            for model in day.models {
                guard let row = rows[model.id.lowercased()] else { continue }
                amounts[row, default: [:]][key, default: 0] += isCost ? model.cost : Double(model.totalTokens)
            }
        }
        return targets.reduce(into: [:]) { plots, target in
            plots[target.rowId] = base.focusing(amounts[target.rowId] ?? [:])
        }
    }

    func formatted(_ value: Double) -> String {
        isCost ? formatCostTabular(value) : formatTokensShort(safeRoundedInt(value, min: 0, max: Int.max)).uppercased()
    }
}

struct PilaDailyTrend: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus
    // State retains the reference without subscribing to its publisher.
    @State private var hoverChannel = PilaChartHoverChannel<String>()
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        let series = PilaDailySeries(snapshot)
        let layout = PilaDailyColumnLayout.build(slots: series.slots, availableWidth: 368)
        let plots = series.focusedPlots(focus.targets, base: layout)
        let hasData = layout.columns.contains { $0.state == .value || $0.state == .zero }
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                monoText(snapshot.periodLabel, 9, weight: .medium, color: theme.pila.inkPrimary)
                if snapshot.activeScope != .month {
                    PilaOvalBadge(text: loc.pilaPeriod(snapshot.activeScope))
                }
                Spacer(minLength: 0)
                let average = layout.activeAverageValue > 0 ? series.formatted(layout.activeAverageValue) : "—"
                monoText(String(format: loc("avgFmt"), average) + "/D", 8.5,
                         color: theme.pila.readableMetaInk, tabular: true)
                    .help(loc("pilaMonthAvgActiveNote"))
            }
            .frame(height: 14)
            PilaModelFocusObserver(focus) { target in
                let plot = target.flatMap { plots[$0.rowId] } ?? layout
                PilaDailyColumnChartView(layout: plot, cliffDayKeys: series.cliffDayKeys, showsPeak: true,
                    formatValue: series.formatted, onSelectDay: snapshot.canToggleDay ? { key in
                        select(key, series: series, layout: layout)
                    } : nil, hoverChannel: hoverChannel)
                    .id(snapshot.inspectionKey)
                    .overlay(alignment: .top) {
                        // Share the projection with the centered header readout.
                        PilaDayReadout(channel: hoverChannel, snapshot: snapshot, series: series,
                                       layout: plot, target: target)
                            .frame(maxWidth: 134, minHeight: 14, maxHeight: 14)
                            .offset(y: -18)
                            .allowsHitTesting(false)
                    }
                    .accessibilityRepresentation {
                        ForEach(plot.columns.filter { $0.state != .future }, id: \.dayKey) { column in
                            let label = dayLabel(column, target: target, series: series)
                            if snapshot.canToggleDay && column.state == .value && visible && !staticRender {
                                Button(label) { select(column.dayKey, series: series, layout: layout) }
                            } else {
                                Text(label)
                            }
                        }
                    }
            }
            .frame(height: 104)
            .background { periodMarks(layout, activeKeys: series.activeKeys) }
            HStack {
                tick(1)
                Spacer()
                if layout.maxValue == 0 {
                    monoText(loc(hasData ? "pilaAllZeroPeriod" : "noData"), 8.5, color: theme.pila.readableMetaInk)
                } else {
                    tick((series.slots.count + 1) / 2)
                }
                Spacer()
                tick(series.slots.count)
            }
        }
    }

    private func tick(_ day: Int) -> some View {
        monoText(String(format: "%02d", day), 7.5, color: theme.pila.readableMetaInk, tabular: true)
            .frame(width: 12)
    }

    private func periodMarks(_ layout: PilaDailyColumnLayout, activeKeys: Set<String>) -> some View {
        let range = layout.columns.filter { activeKeys.contains($0.dayKey) }
        let pinned = layout.columns.first { $0.dayOfMonth == snapshot.drillDownPhase.activeDay }
        return GeometryReader { proxy in
            let scale = proxy.size.width / layout.availableWidth
            let height = max(0, proxy.size.height - 16)
            if let first = range.first, let last = range.last {
                RoundedRectangle(cornerRadius: 5).fill(theme.pila.inkPrimary.opacity(0.07))
                    .frame(width: (last.hitMaxX - first.hitMinX) * scale, height: height)
                    .offset(x: first.hitMinX * scale, y: 16)
            }
            if let pinned {
                RoundedRectangle(cornerRadius: 5).strokeBorder(theme.pila.inkSecondary.opacity(0.65), lineWidth: 1)
                    .frame(width: (pinned.hitMaxX - pinned.hitMinX) * scale, height: height)
                    .offset(x: pinned.hitMinX * scale, y: 16)
            }
        }
        .allowsHitTesting(false)
    }

    private func dayLabel(_ column: PilaDailyColumn, target: ModelFocusTarget?, series: PilaDailySeries) -> String {
        let value = column.state == .missing ? loc("noData") : series.formatted(column.value)
        var label = "\(column.dayKey) · \(value)"
        if let target, column.state == .value {
            label += " · \(target.shortCode) \(series.formatted(column.focusedValue))"
        }
        if series.cliffDayKeys.contains(column.dayKey), let day = series.days[column.dayKey] {
            label += " · " + String(format: loc("pilaCliffTagFormat"), day.cacheCliffs)
        }
        return label
    }

    private func select(_ key: String, series: PilaDailySeries, layout: PilaDailyColumnLayout) {
        guard visible, !staticRender, snapshot.canToggleDay, let toggle = focus.router.actions.onToggleDay,
              let column = layout.column(dayKey: key), column.state == .value else { return }
        CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
        toggle(column.dayOfMonth, series.days[key])
    }
}

private struct PilaDayReadout: View {
    @ObservedObject var channel: PilaChartHoverChannel<String>
    let snapshot: PilaUsageRenderSnapshot
    let series: PilaDailySeries
    let layout: PilaDailyColumnLayout
    let target: ModelFocusTarget?
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    var body: some View {
        let column = visible && !staticRender ? channel.target.flatMap(layout.column(dayKey:)) : nil
        let actionable = snapshot.canToggleDay && column?.state == .value
        HStack(spacing: 4) {
            if let target { PilaOvalBadge(text: target.shortCode) }
            if let column {
                monoText(detail(column), 8.5, color: theme.pila.inkSecondary, tabular: true)
            } else if column == nil, let pin = snapshot.drillDownPhase.activeDay {
                monoText(String(format: "◆ %02d", pin), 8.5, color: theme.pila.inkSecondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .onChange(of: actionable) { point($0) }
        .onDisappear { point(false) }
    }

    private func point(_ active: Bool) {
        PointingCursorCoordinator.shared.setPointing(active, token: "pila-\(snapshot.metric)-daily")
    }

    private func detail(_ column: PilaDailyColumn) -> String {
        guard target != nil else { return series.sourceLabels[column.dayKey] ?? "" }
        guard column.value > 0 else { return "—" }
        return String(format: "%.1f%%", column.focusedValue / column.value * 100)
    }
}

// MARK: - Cost attribution

private struct PilaCostModels: View {
    let snapshot: PilaUsageRenderSnapshot
    let entries: [DisplayModelEntry]
    let focus: PilaUsageFocus
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        let attribution = snapshot.sourceBreakdown?.modelSourcesById ?? [:]
        let sources = attribution.reduce(into: [String: Set<AgentSource>]()) { map, pair in
            map[pair.key.lowercased(), default: []].formUnion(pair.value)
        }
        PilaCard(tone: .cool) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    monoText(loc.pilaModels, 9, weight: .medium, color: theme.pila.inkPrimary, tracking: 0.6)
                    monoText(String(format: "%02d", entries.count), 8.5, color: theme.pila.readableMetaInk)
                }
                if entries.isEmpty {
                    monoText(loc("noData"), 9, color: theme.pila.readableMetaInk)
                } else {
                    PilaModelFocusObserver(focus) { target in
                        segments(focusedID: target?.rowId)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            let known = entry.focusTarget.memberIds.reduce(into: Set<AgentSource>()) { result, id in
                                result.formUnion(sources[id] ?? [])
                            }
                            let names = AgentSource.allCases.filter(known.contains).map(\.displayName)
                            let help = ([entry.usage.name] + names).joined(separator: " · ")
                            PilaModelFocusObserver(focus) { target in
                                row(index, entry, focusedID: target?.rowId)
                            }
                            .contentShape(Rectangle())
                            .help(help)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint(help)
                            .onHover { inside in
                                guard visible, !staticRender else { return }
                                if inside, focus.current?.rowId != entry.id {
                                    focus.router.onFocus(entry.focusTarget)
                                    CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
                                } else if !inside, focus.current?.rowId == entry.id {
                                    focus.router.onFocus(nil)
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    // Use one denominator even if rounding or excluded sub-cent rows affect the sum.
    private var modelTotal: Double { max(snapshot.usage.cost, entries.reduce(0) { $0 + $1.usage.cost }) }

    private func segments(focusedID: String?) -> some View {
        let ink = theme.pila
        let tones = [ink.inkPrimary, ink.inkSecondary, ink.readableMetaInk,
                     ink.readableMetaInk.opacity(0.8), ink.decorativeInk, ink.decorativeInk.opacity(0.72)]
        let denominator = modelTotal
        return GeometryReader { proxy in
            let width = max(0, proxy.size.width - 1.5 * CGFloat(entries.count - 1))
            HStack(spacing: 1.5) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    let active = focusedID == entry.id
                    Rectangle()
                        .fill(active ? ink.inkPrimary : tones[index])
                        .opacity(focusedID == nil || active ? 1 : 0.35)
                        .frame(width: width * entry.usage.cost / denominator)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }

    private func row(_ index: Int, _ entry: DisplayModelEntry, focusedID: String?) -> some View {
        let model = entry.usage
        let focused = focusedID == entry.id
        let total = modelTotal
        let share = total > 0 ? min(1, max(0, model.cost / total)) : 0
        return HStack(spacing: 6) {
            monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
            PilaOvalBadge(text: entry.focusTarget.shortCode, tone: .cool).fixedSize()
            Text(model.name).font(.system(size: 10, weight: focused ? .medium : .regular))
                .foregroundStyle(focused ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Capsule().fill(theme.pila.decorativeInk.opacity(0.24))
                .frame(width: 76, height: 4)
                .overlay(alignment: .leading) {
                    if share > 0 {
                        Capsule().fill(theme.pila.inkPrimary)
                            .frame(width: 76 * share)
                            .opacity(focusedID == nil || focused ? 1 : 0.4)
                        if 76 * share < 2 {
                            Circle().fill(theme.pila.inkSecondary).frame(width: 2, height: 2)
                                .offset(x: -4)
                        }
                    }
                }
                .accessibilityHidden(true)
            monoText(total > 0 ? String(format: "%.1f%%", 100 * share) : "—",
                     8.5, color: theme.pila.readableMetaInk, tabular: true)
                .frame(width: 36, alignment: .trailing)
            monoText(formatCostTabular(model.cost), 10, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 62, alignment: .trailing).fixedSize()
        }
        .padding(.horizontal, 4).frame(height: 22)
        .background(Capsule().fill(theme.pila.cardElevated.opacity(focused ? 1 : 0)))
    }
}

// MARK: - Workspaces

private struct PilaWorkspaces: View {
    let snapshot: PilaUsageRenderSnapshot
    let router: PilaUsageRouter
    let workspaces: [WorkspaceUsage]
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        let breakdown = snapshot.sourceBreakdown
        let approximate = breakdown?.workspaceSharesAreApproximate == true || breakdown?.workspaceAttributionIsTop5Truncated == true
        PilaCard(tone: .warm) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    monoText(String(format: "%@  %02d", loc("topWorkspacesTitle"), workspaces.count), 9, weight: .medium,
                             color: theme.pila.inkPrimary, tracking: 0.6)
                    Spacer()
                    if approximate {
                        PilaOvalBadge(text: loc("workspaceKnownSourcesTag")).help(loc("workspaceApproxFootnote"))
                    } else if let selected = workspaces.first(where: { $0.name == snapshot.drillDownPhase.activeWorkspaceName }),
                              snapshot.usage.cost > 0 {
                        monoText(String(format: "◆ %.1f%%", selected.cost / snapshot.usage.cost * 100),
                                 8.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                    }
                }
                .padding(.bottom, 8)
                ForEach(Array(workspaces.enumerated()), id: \.element.id) { index, ws in
                    PilaWorkspaceRow(snapshot: snapshot, router: router, index: index, workspace: ws, approximate: approximate)
                }
            }
            .padding(14)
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
                if outcome.hasUncommittedChanges { lines.append(loc("gitDirtyWorkingTreeNote")) }
            } else if let summary = TopWorkspacesSection.formatGitOutcomeSummary(
                outcome: outcome, localWorkspaceCost: localCost, loc: loc
            ) {
                lines.append(summary)
            }
        } else if snapshot.gitOutcomes[workspace.name]?.status == .missingDirectory {
            lines.append(loc("gitDirRemovedNote"))
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        let selected = snapshot.drillDownPhase.activeWorkspaceName == workspace.name
        let highlighted = selected || (!isStaticRender && panelVisible && hovered)
        let amount = formatCostTabular(workspace.cost)
        let row = HStack(spacing: 5) {
            monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
            if snapshot.canToggleWorkspace {
                monoText(selected ? "▾" : "▸", 8, color: selected ? theme.pila.inkPrimary : theme.pila.readableMetaInk)
            }
            Text(workspace.name)
                .font(.system(size: 10, weight: selected ? .medium : .regular))
                .foregroundStyle(highlighted ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let outcome = verifiedRepo {
                let commits = String(format: loc("gitCommitsShortFmt"), outcome.commitCount)
                let delta = GitOutcomeLogic.formatCompactLineDelta(insertions: outcome.insertions, deletions: outcome.deletions)
                monoText(outcome.commitCount == 0 ? loc("gitZeroCommits") : "\(commits) \(delta)",
                         8.5, color: theme.pila.readableMetaInk, tabular: true).fixedSize()
            }
            monoText(amount, 10.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 56, alignment: .trailing).fixedSize()
        }
        .padding(.horizontal, 4).frame(height: 23)
        .background(Capsule().fill(theme.pila.cardElevated.opacity(highlighted ? 1 : 0)))

        if snapshot.canToggleWorkspace {
            let help = tooltip
            row.modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: isStaticRender || !panelVisible, cursorToken: "pila-ws-\(workspace.name)",
                enabled: true, helpText: help, a11yLabel: "\(help)\n\(amount)", isSelected: selected,
                onHoverChanged: { hovered = $0 },
                onActivate: {
                    guard !isStaticRender, panelVisible, let toggle = router.actions.onToggleWorkspace else { return }
                    CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
                    toggle(workspace)
                }
            ))
        } else {
            row.help(tooltip)
                .accessibilityElement(children: .combine)
                .accessibilityHint(tooltip)
        }
    }
}

// MARK: - Inline day and workspace detail

struct PilaDrillDownCard: View {
    let input: PilaDrillDownInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryPanelVisible) private var panelVisible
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
            .allowsHitTesting(!isStaticRender && panelVisible)
        }
    }

    private func header(_ target: CostDrillDownTarget) -> some View {
        let label: String
        switch target {
        case .day(let date, let day, _): label = String(format: "D%02d · %@", day, date)
        case .workspace(let name, _): label = name.uppercased()
        }
        let isTokens = input.metric == .tokens
        let tag = isTokens ? loc("pilaLocalCostTopLabel") : loc("drillDownTopSessionsTag")
        return HStack(spacing: 6) {
            monoText(label, 9, weight: .semibold, color: theme.pila.inkPrimary, tabular: true)
                .lineLimit(1).truncationMode(.middle).help(label)
            PilaOvalBadge(text: tag, tone: .warm)
                .fixedSize().help(isTokens ? loc("drillDownLocalTopCostHint") : "")
            Spacer(minLength: 0)
            if let close = input.actions.onCollapseDrillDown {
                let help = loc("drillDownCloseHelp")
                monoText("✕", 9, weight: .medium, color: theme.pila.inkPrimary)
                    .frame(width: 28, height: 18)
                    .background(Capsule().fill(theme.pila.cardElevated.opacity(closeHovered && !isStaticRender && panelVisible ? 1 : 0.75)))
                    .modifier(TelemetryStaticSafeActionModifier(
                        isStaticRender: isStaticRender || !panelVisible, cursorToken: "pila-\(input.metric)-close",
                        enabled: true, helpText: help, a11yLabel: help, isSelected: false,
                        onHoverChanged: { closeHovered = $0 },
                        onActivate: {
                            guard !isStaticRender, panelVisible else { return }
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
    @Environment(\.telemetryPanelVisible) private var panelVisible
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
        let highlighted = hovered && !isStaticRender && panelVisible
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
                isStaticRender: isStaticRender || !panelVisible, cursorToken: "pila-replay-\(session.source)-\(session.id)",
                enabled: true, helpText: help,
                a11yLabel: "\(summary) · \(session.topology.badgeCode) · \(duration) · \(amount) · \(loc("drillDownReplayBtn"))",
                isSelected: false, onHoverChanged: { hovered = $0 },
                onActivate: {
                    guard !isStaticRender, panelVisible else { return }
                    CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
                    replay(session.id)
                }
            ))
        } else {
            row.help(summary)
                .onHover { if !isStaticRender && panelVisible { hovered = $0 } }
                .allowsHitTesting(!isStaticRender)
        }
    }
}
