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
            .sorted { $0.cost > $1.cost }
        VStack(spacing: 8) {
            PilaUsageHero(snapshot: snapshot, router: router, lowerHeight: 112) {
                PilaAperture(snapshot: snapshot, focus: focus)
                    .padding(.horizontal, 14)
            }
            if snapshot.drillDownPhase.activeDay != nil {
                PilaDrillDownCard(input: snapshot.drillDown(router: router))
            }
            PilaCostModels(snapshot: snapshot, entries: entries, focus: focus)
                .id(snapshot.inspectionKey)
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

    let targetsByID: [String: ModelFocusTarget]

    init(observable: ModelFocusObservable?, fallback: ModelFocusTarget?, targets: [ModelFocusTarget], router: PilaUsageRouter) {
        self.observable = observable
        self.fallback = fallback
        self.targets = targets
        self.router = router
        targetsByID = Dictionary(targets.map { ($0.rowId, $0) }, uniquingKeysWith: { _, last in last })
    }

    var current: ModelFocusTarget? {
        if let observable { return observable.focusedTarget }
        return fallback
    }

    func resolved(_ target: ModelFocusTarget?) -> ModelFocusTarget? {
        target.flatMap { targetsByID[$0.rowId] }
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
    let lowerHeight: CGFloat
    @ViewBuilder let detail: () -> Detail
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.telemetryStaticRender) private var staticRender
    @Namespace private var slider
    var gate = PilaMotionGate()

    var body: some View {
        // The cut is positioned by its center. Each optional line owns its gap.
        let heroHeight: CGFloat = 141 + (snapshot.splitSummary == nil ? 0 : 20)
            + (snapshot.selectedScope == nil ? 17 : 0)
        let seamGap: CGFloat = 11
        let height = heroHeight + seamGap + lowerHeight
        let isCost = snapshot.metric == .cost
        let title = loc(isCost ? "cost" : "tokens")
        PilaSplitTicketCard(splitFraction: (heroHeight + seamGap / 2) / height, tone: .warm) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    monoText("\(title.uppercased()) // \(snapshot.periodLabel)", 8.5, weight: .medium,
                             color: theme.pila.readableMetaInk, tracking: 0.6)
                    if snapshot.sourceBreakdown?.isComplete == false {
                        PilaOvalBadge(text: loc("sourcePartialTag"), accent: theme.pila.signalTextAmber)
                    }
                    Spacer(minLength: 0)
                    if isCost, snapshot.activeScope == .today, let day = Int(snapshot.todayKey.suffix(2)),
                       let delta = UsageTelemetryLogic.costDeltaPercent(todayCost: snapshot.usage.cost,
                           daily: snapshot.daily ?? [], todayDay: day) {
                        monoText(String(format: loc("vs7dAvgFmt"), formatSignedPercent(delta)),
                                 8.5, color: theme.pila.readableMetaInk, tabular: true)
                    }
                    PilaGlowDot(color: isCost ? theme.pila.glowIndigo : theme.pila.glowMint, size: 17, breathing: false)
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                total(title: title).padding(.top, 8)
                track.padding(.top, 11)
                if snapshot.selectedScope == nil {
                    monoText(loc("pilaMonthLockedHint"), 8.5, color: theme.pila.readableMetaInk)
                        .frame(height: 12).padding(.top, 5)
                }
                if let summary = snapshot.splitSummary {
                    splitLine(summary).frame(height: 11).padding(.top, 9)
                }
            }
            .padding(.horizontal, 14)
        } secondary: {
            detail()
        }
        .frame(height: height)
    }

    private func total(title: String) -> some View {
        let usage = snapshot.usage
        let cost = splitCurrencyParts(usage.cost)
        let tokens = splitTokenParts(usage.totalTokens)
        let isCost = snapshot.metric == .cost
        return HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16, weight: .medium)).tracking(-0.4)
                    .foregroundStyle(theme.pila.inkPrimary)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(isCost ? cost.prefix + cost.whole : tokens.number)
                        .font(.system(size: 30, weight: .medium).monospacedDigit()).tracking(-0.65)
                        .foregroundStyle(theme.pila.inkPrimary)
                        .lineLimit(1).minimumScaleFactor(0.65)
                        .frame(width: isCost ? 110 : 80, alignment: .trailing)
                    Text(isCost ? cost.frac : tokens.unit)
                        .font(.system(size: 16, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.pila.inkSecondary).fixedSize()
                        .frame(width: isCost ? 26 : 16, alignment: .leading)
                }
                .contentTransition(gate.allows(true) ? .numericText() : .identity)
                .animation(PilaMotion.gated(PilaMotion.dataSettle, gate: gate),
                           value: isCost ? formatCostTabular(usage.cost) : tokens.number)
                // A unit or scope change starts a fresh numeric transition history.
                .id(snapshot.inspectionKey + (isCost ? cost.prefix : tokens.unit))
                .transition(.identity)
                .transaction { $0.animation = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title) \(isCost ? formatCostTabular(usage.cost) : formatNumber(usage.totalTokens))")
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 3) {
                monoText("\(formatNumber(usage.totalMessages)) MSG", 9, color: theme.pila.readableMetaInk, tabular: true)
                monoText(isCost ? "\(formatTokensShort(usage.totalTokens).uppercased()) TOK" : formatCostTabular(usage.cost),
                         10, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
            }
            .fixedSize().padding(.bottom, 5)
        }
    }

    private var track: some View {
        let locked = snapshot.selectedScope == nil
        return HStack(spacing: 0) {
            ForEach(UsagePeriodScope.allCases, id: \.self) { scope in
                let selected = scope == snapshot.activeScope
                let title = loc.pilaPeriod(scope)
                let help = snapshot.bundle.map { bundle in
                    let period = bundle.usage(for: scope)
                    return "\(title) · \(formatCostTabular(period.cost)) · \(formatNumber(period.totalTokens)) TOK"
                } ?? title
                let label = monoText(title, 8.5, weight: selected ? .medium : .regular,
                                     color: selected ? theme.pila.inkPrimary : theme.pila.readableMetaInk, tracking: 0.5)
                    .lineLimit(1).frame(width: 65, height: 21)
                    .background {
                        if selected {
                            Capsule().fill(theme.isDark ? theme.pila.cardElevated : theme.pila.canvas)
                                .matchedGeometryEffect(id: "scope", in: slider)
                        }
                    }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                if locked || staticRender || !visible {
                    label
                } else {
                    Button {
                        guard !selected else { return }
                        router.onSelectScope(scope)
                        CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
                    } label: { label.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help(help).accessibilityLabel(help)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(1.5)
        .background(theme.isDark ? theme.pila.canvas : theme.pila.hairlineWarm.opacity(0.22), in: Capsule())
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: gate), value: snapshot.activeScope)
    }

    private func splitLine(_ summary: UsageSourceSplitSummary) -> some View {
        let sources = AgentSource.allCases.filter(summary.breakdown.requestedSources.contains)
        let zero = !summary.canShowPercentages && !sources.contains(where: summary.isPartial)
            && (snapshot.metric == .cost ? summary.breakdown.totalCostUSD == 0 : summary.breakdown.totalTokens == 0)
        return HStack(spacing: 10) {
            ForEach(sources, id: \.self) { source in
                if source != sources.first {
                    monoText("·", 8.5, color: theme.pila.readableMetaInk).accessibilityHidden(true)
                }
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

struct PilaDailySeries {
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
        cliffDayKeys = cost ? [] : Set(lookup.values.filter { $0.cacheCliffs > 0 }.map(\.dateString))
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

    func focusedPlots<Plot>(_ targets: [ModelFocusTarget], focusing: ([String: Double]) -> Plot) -> [String: Plot] {
        let rows = Dictionary(targets.flatMap { target in target.memberIds.map { ($0, target.rowId) } },
                              uniquingKeysWith: { _, last in last })
        var amounts = [String: [String: Double]]()
        for (key, day) in days {
            for model in day.models {
                let exact = rows[model.id.lowercased()]
                guard let row = exact ?? targets.first(where: { ModelFocusMatcher.matches(model, target: $0) })?.rowId
                else { continue }
                let value = isCost ? CoreKit.nonNeg(model.cost) : Double(max(0, model.totalTokens))
                amounts[row, default: [:]][key, default: 0] += value
            }
        }
        return targets.reduce(into: [:]) { plots, target in
            plots[target.rowId] = focusing(amounts[target.rowId] ?? [:])
        }
    }

    func formatted(_ value: Double) -> String {
        isCost ? formatCostTabular(value) : formatTokensShort(safeRoundedInt(value, min: 0, max: Int.max)).uppercased()
    }
}

// Both plots use the same calendar, but retain the core layout's own O(1) hit index.
protocol PilaUsageDay {
    var dayKey: String { get }
    var dayOfMonth: Int { get }
    var hitMinX: Double { get }
    var hitMaxX: Double { get }
    var centerX: Double { get }
    var state: PilaDailyColumnState { get }
    var value: Double { get }
    var focusedValue: Double { get }
    var isToday: Bool { get }
    var isPeak: Bool { get }
}

extension PilaBilateralApertureSlot: PilaUsageDay {}

protocol PilaUsageCalendar {
    associatedtype Day: PilaUsageDay
    var slots: [Day] { get }
    var peakSlot: Day? { get }
    var activeAverageValue: Double { get }
    var maxValue: Double { get }
    var availableWidth: Double { get }
    func slot(dayKey: String) -> Day?
    func hitTest(x: Double) -> Day?
    func drawMean(_ pen: PilaDayInk, scale: Double)
    func drawHistory(_ layer: PilaHistoryLayer, pen: PilaDayInk, scale: Double, cliffs: Set<String>)
    func drawDay(_ slot: Day, in context: inout GraphicsContext, scale: Double, colors: PilaSurfaceTokens,
                 highlighted: Bool, fractions: AnimatablePair<Double, Double>?)
}

enum PilaHistoryLayer: Hashable { case references, bars, focus }

extension PilaUsageCalendar {
    // Today's value also changes the mean. Both have their own overlay,
    // so neither belongs in the history bitmap's identity.
    var historyDigest: UInt64 {
        var digest = PilaGeometryDigest()
        digest.combine(availableWidth)
        for day in slots {
            digest.combine(day.dayKey)
            digest.combine(day.isToday)
            guard !day.isToday else { continue }
            digest.combine(day.state.rawValue)
            digest.combine(day.value)
            digest.combine(day.focusedValue)
            digest.combine(day.isPeak)
        }
        return digest.value
    }
}

private struct PilaHistoryArtwork<Plot: PilaUsageCalendar>: View, Equatable {
    private struct Key: Hashable {
        let layer: PilaHistoryLayer
        let digest: UInt64
        let peak: Double
        let theme: AGYTheme.CacheKey
        let cliffs: Set<String>
        let todayMark: PilaDailyColumnState?
    }

    private let key: Key
    private let layout: Plot
    private let theme: AGYTheme

    init(_ layer: PilaHistoryLayer, layout: Plot, digest: UInt64, theme: AGYTheme, cliffs: Set<String> = []) {
        self.layout = layout
        self.theme = theme
        let mark = layer == .references ? layout.slots.first(where: \.isToday)?.state : nil
        key = Key(layer: layer, digest: digest, peak: layout.maxValue, theme: theme.cacheKey,
                  cliffs: cliffs, todayMark: mark)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

    var body: some View {
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: key, width: proxy.size.width, height: proxy.size.height) { ctx, size in
                let pen = PilaDayInk(ctx: ctx, colors: theme.pila)
                layout.drawHistory(key.layer, pen: pen, scale: size.width / layout.availableWidth, cliffs: key.cliffs)
            }
        }
    }
}

extension Localizer {
    var pilaDaily: String {
        switch language {
        case .en: return "DAILY"
        case .zhHans, .zhHant: return "每日"
        case .ja: return "日次"
        }
    }

    func pilaModelPinHint(pinned: Bool) -> String {
        switch language {
        case .en: return pinned ? "Unpin this model" : "Pin this model to inspect daily usage"
        case .zhHans: return pinned ? "取消固定此模型" : "固定此模型，查看每日用量"
        case .zhHant: return pinned ? "取消固定此模型" : "固定此模型，查看每日用量"
        case .ja: return pinned ? "このモデルの固定を解除" : "モデルを固定して日別の使用量を確認"
        }
    }
}

struct PilaDailyPlot<Plot: PilaUsageCalendar>: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus
    let series: PilaDailySeries
    let layout: Plot
    let focusedLayouts: [String: Plot]
    // Retain without subscribing. Only the header and highlight leaves observe.
    @State private var hoverChannel = PilaChartHoverChannel<String>()
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        let digest = layout.historyDigest
        let topInset = series.isCost ? ApertureAxis.topInset : 0
        let scoped = layout.slots.filter { series.activeKeys.contains($0.dayKey) && $0.state != .future }
        let pinned = layout.slots.first { $0.dayOfMonth == snapshot.drillDownPhase.activeDay && $0.state != .future }
        VStack(spacing: 6) {
            PilaModelFocusObserver(focus) { target in
                PilaApertureHeaderReadout(channel: hoverChannel, snapshot: snapshot, series: series,
                    layout: target.flatMap { focusedLayouts[$0.rowId] } ?? layout, target: target, pinned: pinned)
            }
            .frame(height: 14)
            GeometryReader { proxy in
                let scale = proxy.size.width / layout.availableWidth
                ZStack(alignment: .topLeading) {
                    if let first = scoped.first, let last = scoped.last {
                        RoundedRectangle(cornerRadius: 5)
                            .fill(theme.pila.inkPrimary.opacity(theme.isDark ? 0.08 : 0.055))
                            .frame(width: (last.hitMaxX - first.hitMinX) * scale, height: 63 + topInset)
                            .offset(x: first.hitMinX * scale)
                    }
                    Canvas { context, _ in
                        context.withCGContext { ctx in
                            layout.drawMean(PilaDayInk(ctx: ctx, colors: theme.pila), scale: scale)
                        }
                    }
                    PilaHistoryArtwork(.references, layout: layout, digest: digest, theme: theme,
                                       cliffs: series.cliffDayKeys).equatable()
                    PilaModelFocusObserver(focus) { target in
                        layers(target: target, digest: digest, pinnedKey: pinned?.dayKey)
                    }
                    if layout.maxValue == 0 {
                        let hasData = layout.slots.contains { $0.state == .zero }
                        monoText(loc(hasData ? "pilaAllZeroPeriod" : "noData"), 8.5, color: theme.pila.readableMetaInk)
                            .frame(maxWidth: .infinity).offset(y: 12)
                    }
                    if visible && !staticRender {
                        PilaDayInteraction(channel: hoverChannel, layout: layout, scale: scale, select: select)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
                .accessibilityRepresentation {
                    PilaModelFocusObserver(focus) { target in
                        let plot = target.flatMap { focusedLayouts[$0.rowId] } ?? layout
                        ForEach(plot.slots.filter { $0.state != .future }, id: \.dayKey) { slot in
                            let label = series.detail(slot, target: target, loc: loc, exact: true)
                            if snapshot.canToggleDay && slot.state == .value && visible && !staticRender {
                                Button(label) { select(slot) }
                                    .accessibilityAddTraits(slot.dayKey == pinned?.dayKey ? .isSelected : [])
                            } else {
                                Text(label)
                            }
                        }
                    }
                }
            }
            .frame(height: 76 + topInset)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    private func layers(target: ModelFocusTarget?, digest: UInt64, pinnedKey: String?) -> some View {
        let focused = target.flatMap { focusedLayouts[$0.rowId] }
        let plot = focused ?? layout
        let history = focused?.historyDigest ?? digest
        let sample = PilaEndpointSample(snapshot: snapshot, record: series.days[snapshot.todayKey],
                                        layout: plot, history: history, target: target)
        return PilaDayHighlight(channel: hoverChannel, layout: plot, pinnedKey: pinnedKey, sample: sample) {
            PilaHistoryArtwork(.bars, layout: layout, digest: digest, theme: theme).equatable()
                .opacity(series.isCost || focused == nil ? 1 : 0.25)
                .overlay {
                    if let focused {
                        PilaHistoryArtwork(.focus, layout: focused, digest: history, theme: theme).equatable()
                    }
                }
        }
    }

    private func select(_ slot: Plot.Day) {
        guard visible, !staticRender, snapshot.canToggleDay, slot.state == .value,
              let toggle = focus.router.actions.onToggleDay else { return }
        CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
        toggle(slot.dayOfMonth, series.days[slot.dayKey])
    }
}

private extension PilaDailySeries {
    func detail(_ slot: some PilaUsageDay, target: ModelFocusTarget?, loc: Localizer, exact: Bool = false) -> String {
        let key = slot.dayKey
        var parts = [key]
        if slot.isPeak { parts.append(loc("peakTag")) }
        if !isCost, exact, let day = days[key] {
            parts.append(formatNumber(day.totalTokens))
        } else {
            parts.append(slot.state == .missing ? loc("noData") : formatted(slot.value))
        }
        if let target, slot.value > 0 {
            let share = String(format: "%.1f%%", slot.focusedValue / slot.value * 100)
            let amount = exact && !isCost ? formatNumber(safeRoundedInt(slot.focusedValue, min: 0, max: Int.max))
                                          : formatted(slot.focusedValue)
            parts.append("\(target.shortCode) \(amount) (\(share))")
        } else if let sources = sourceLabels[key], !sources.isEmpty {
            parts.append(sources)
        }
        if exact, let cliff = cliffDetail(key, target: target, loc: loc) {
            parts.append(cliff)
        }
        return parts.joined(separator: " · ")
    }
}

private struct PilaApertureHeaderReadout<Plot: PilaUsageCalendar>: View {
    @ObservedObject var channel: PilaChartHoverChannel<String>
    let snapshot: PilaUsageRenderSnapshot
    let series: PilaDailySeries
    let layout: Plot
    let target: ModelFocusTarget?
    let pinned: Plot.Day?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    private var summary: String {
        guard let peak = layout.peakSlot else { return "—" }
        let average = String(format: loc("avgFmt"), series.formatted(layout.activeAverageValue))
        let perDay = loc.language == .en ? "/D" : "/日"
        let high = loc.language == .en
            ? String(format: "PK %02d %@", peak.dayOfMonth, series.formatted(peak.value))
            : String(format: loc("pilaPeakShortFmt"), peak.dayOfMonth, series.formatted(peak.value))
        return "\(average)\(perDay) · \(high)"
    }

    var body: some View {
        let hovered = visible && !staticRender ? channel.target.flatMap(layout.slot(dayKey:)) : nil
        let pinnedSlot = !series.isCost && (visible || staticRender) ? pinned.flatMap { layout.slot(dayKey: $0.dayKey) } : nil
        let actionable = snapshot.canToggleDay && hovered?.state == .value
        HStack(spacing: 5) {
            monoText(loc.pilaDaily, 8.5, weight: .medium, color: theme.pila.readableMetaInk, tracking: 0.6)
                .fixedSize()
            if snapshot.activeScope != .month { PilaOvalBadge(text: loc.pilaPeriod(snapshot.activeScope)).fixedSize() }
            if hovered == nil {
                if pinnedSlot == nil, let target { PilaOvalBadge(text: target.shortCode).fixedSize() }
                if let pin = snapshot.drillDownPhase.activeDay {
                    monoText(String(format: "◆ %02d", pin), 8.5, color: theme.pila.inkSecondary)
                }
            }
            Spacer(minLength: 0)
            readout(hovered ?? pinnedSlot)
                .lineLimit(1).minimumScaleFactor(0.8)
                .help(loc("pilaMonthAvgActiveNote"))
        }
        .onChange(of: actionable) { point($0) }
        .onDisappear { if !staticRender { point(false) } }
    }

    private func readout(_ slot: Plot.Day?) -> Text {
        let text = slot.map { series.detail($0, target: target, loc: loc) } ?? summary
        let base = monoText(text, 8.5, weight: .medium, color: theme.pila.inkSecondary, tabular: true)
        guard let slot, let cliff = series.cliffDetail(slot.dayKey, target: target, loc: loc) else { return base }
        let alert = monoText(" · " + cliff, 8.5, weight: .semibold, color: theme.pila.signalTextRed, tabular: true)
        return Text("\(base)\(alert)")
    }

    private func point(_ active: Bool) {
        PointingCursorCoordinator.shared.setPointing(active, token: "pila-\(snapshot.metric)-daily")
    }
}

// The cached bars and model overlay are built outside this subscription.
// Scrubbing changes layer opacity and draws just one day from the resolved plot.
private struct PilaDayHighlight<Plot: PilaUsageCalendar, Bars: View>: View {
    @ObservedObject var channel: PilaChartHoverChannel<String>
    let layout: Plot
    let pinnedKey: String?
    let sample: PilaEndpointSample?
    @ViewBuilder let bars: Bars
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible

    var body: some View {
        let hovered = visible && !staticRender ? channel.target : nil
        let key = hovered ?? (visible || staticRender ? pinnedKey : nil)
        let activeSlot = key.flatMap(layout.slot(dayKey:))
        let dim = theme.isDark ? 0.35 : 0.36
        bars
            .opacity(activeSlot == nil ? 1 : dim)
            .overlay {
                if let sample, let today = layout.slot(dayKey: sample.key.todayKey) {
                    PilaTodayEndpoint(layout: layout, today: today, sample: sample, highlighted: activeSlot?.isToday == true)
                        .opacity(activeSlot?.isToday == false ? dim : 1)
                }
                if let activeSlot, !activeSlot.isToday {
                    Canvas { context, size in
                        layout.drawDay(activeSlot, in: &context, scale: size.width / layout.availableWidth,
                                       colors: theme.pila, highlighted: true, fractions: nil)
                    }
                }
            }
            .allowsHitTesting(false)
    }
}

private struct PilaEndpointSample: Equatable {
    let key: PilaTodayEndpointTransitionKey
    let history: UInt64
    let target: ModelFocusTarget?
    let value: Double
    let focusedValue: Double

    init?(snapshot: PilaUsageRenderSnapshot, record: DailyUsage?, layout: some PilaUsageCalendar,
          history: UInt64, target: ModelFocusTarget?) {
        guard let day = layout.slot(dayKey: snapshot.todayKey), day.isToday else { return nil }
        let raw = record.map { snapshot.metric == .cost ? $0.cost : Double($0.totalTokens) }
        let complete = snapshot.sourceBreakdown?.isComplete == true && raw == day.value
            && (day.state == .zero || day.state == .value)
        key = PilaTodayEndpointTransitionKey(inspectionKey: snapshot.inspectionKey, todayKey: day.dayKey,
                                            scalePeak: layout.maxValue, isValidCompleteSnapshot: complete)
        self.history = history
        self.target = target
        value = day.value
        focusedValue = day.focusedValue
    }

    func canAnimate(from previous: Self?) -> Bool {
        guard let previous, previous.history == history, previous.target == target,
              previous.focusedValue <= focusedValue else { return false }
        return PilaTodayEndpointTransitionKey.shouldAnimateTodayEndpoint(
            previous: previous.key, current: key, previousValue: previous.value, currentValue: value)
    }
}

private struct PilaTodayEndpoint<Plot: PilaUsageCalendar>: View {
    let layout: Plot
    let today: Plot.Day
    let sample: PilaEndpointSample
    let highlighted: Bool
    @State private var previous: PilaEndpointSample?
    @Environment(\.agyTheme) private var theme
    var gate = PilaMotionGate()

    var body: some View {
        let peak = sample.key.scalePeak
        let fractions = AnimatablePair(peak > 0 ? sample.value / peak : 0, peak > 0 ? sample.focusedValue / peak : 0)
        let motion = gate.allows(true)
        let animate = motion && sample.canAnimate(from: previous)
        PilaEndpointCanvas(layout: layout, today: today, colors: theme.pila, highlighted: highlighted,
                           animatableData: fractions)
            .animation(animate ? PilaMotion.dataSettle : nil, value: sample)
            // Discard an in-flight presentation when the panel hides or motion is disabled.
            .id(motion)
            .transaction { $0.animation = nil }
            .onAppear { previous = sample }
            .onChange(of: sample) { previous = $0 }
    }
}

private struct PilaEndpointCanvas<Plot: PilaUsageCalendar>: View, Animatable {
    let layout: Plot
    let today: Plot.Day
    let colors: PilaSurfaceTokens
    let highlighted: Bool
    var animatableData: AnimatablePair<Double, Double>

    var body: some View {
        Canvas { context, size in
            layout.drawDay(today, in: &context, scale: size.width / layout.availableWidth,
                           colors: colors, highlighted: highlighted, fractions: animatableData)
        }
    }
}

private struct PilaDayInteraction<Plot: PilaUsageCalendar>: View {
    let channel: PilaChartHoverChannel<String>
    let layout: Plot
    let scale: CGFloat
    let select: (Plot.Day) -> Void

    private func hit(_ point: CGPoint) -> Plot.Day? {
        guard scale > 0, let slot = layout.hitTest(x: point.x / scale), slot.state != .future else { return nil }
        return slot
    }

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { channel.update(hit(point)?.dayKey) }
                else { channel.clear() }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                if let slot = hit(point), slot.state == .value { select(slot) }
            }
            .onDisappear { channel.clear() }
    }
}

// MARK: - Calendar printing

struct PilaDayInk {
    let ctx: CGContext
    let colors: PilaSurfaceTokens

    func ink(_ color: Color) -> CGColor { resolveCGColor(color, isDark: colors.isDark) }

    func line(y: Double, end: Double, mean: Bool) {
        ctx.saveGState()
        ctx.setStrokeColor(ink(mean ? colors.apertureMeanDash : colors.apertureAxisLine))
        ctx.setLineWidth(mean ? 0.6 : 0.5)
        if mean { ctx.setLineDash(phase: 0, lengths: [2.5, 2.5]) }
        ctx.move(to: CGPoint(x: 0, y: y))
        ctx.addLine(to: CGPoint(x: end, y: y))
        ctx.strokePath()
        ctx.restoreGState()
    }

    func mark(_ state: PilaDailyColumnState, x: Double, y: Double) {
        switch state {
        case .future:
            ctx.setFillColor(ink(colors.apertureAxisLine))
            ctx.addPath(CGPath(roundedRect: CGRect(x: x - 1.75, y: y - 0.75, width: 3.5, height: 1.5),
                               cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
            ctx.fillPath()
        case .missing:
            ctx.setStrokeColor(ink(colors.readableMetaInk))
            ctx.setLineWidth(0.9)
            ctx.strokeEllipse(in: CGRect(x: x - 1.7, y: y - 1.7, width: 3.4, height: 3.4))
        case .zero:
            ctx.setFillColor(ink(colors.readableMetaInk))
            ctx.fillEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
        case .value: break
        }
    }

    func labels<Day: PilaUsageDay>(_ days: [Day], scale: Double, todayY: Double, todayOffset: Double = 0, labelY: Double = 70) {
        var centers = [Double]()
        for prominent in [true, false] {
            for day in days where (day.isPeak || day.isToday) == prominent {
                let x = day.centerX * scale
                if day.isToday {
                    ctx.setFillColor(ink(colors.inkPrimary))
                    ctx.fillEllipse(in: CGRect(x: x + todayOffset - 1.25, y: todayY - 1.25, width: 2.5, height: 2.5))
                }
                if !prominent && centers.contains(where: { abs($0 - x) < 14 }) { continue }
                centers.append(x)
                CachedCGTextLineStore.shared.draw(in: ctx, text: String(format: "%02d", day.dayOfMonth), size: 8,
                    weight: prominent ? .semibold : .medium, color: ink(prominent ? colors.inkPrimary : colors.readableMetaInk),
                    at: CGPoint(x: x, y: labelY), tabular: true)
            }
        }
    }
}

private struct PilaAperture: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus

    var body: some View {
        let series = PilaDailySeries(snapshot)
        let layout = PilaBilateralApertureLayout.build(slots: series.slots, availableWidth: 368)
        let focusedLayouts = series.focusedPlots(focus.targets, focusing: layout.focusing)
        PilaDailyPlot(snapshot: snapshot, focus: focus, series: series, layout: layout, focusedLayouts: focusedLayouts)
            .id(snapshot.inspectionKey)
    }
}

private enum ApertureAxis {
    static let topInset = 5.0
    static let midY = 31.0 + topInset
    static let maxHalf = 28.0
}

extension PilaBilateralApertureLayout: PilaUsageCalendar {
    func drawMean(_ pen: PilaDayInk, scale: Double) {
        let end = activeSpanMaxX * scale
        if let avg = averageBounds(midY: ApertureAxis.midY, maxHalfHeight: ApertureAxis.maxHalf) {
            pen.line(y: avg.upperY, end: end, mean: true)
            pen.line(y: avg.lowerY, end: end, mean: true)
        }
    }

    func drawHistory(_ layer: PilaHistoryLayer, pen: PilaDayInk, scale: Double, cliffs: Set<String>) {
        switch layer {
        case .references:
            pen.line(y: ApertureAxis.midY, end: activeSpanMaxX * scale, mean: false)
            pen.labels(keyLabelIndices.map { slots[$0] }, scale: scale,
                       todayY: 61 + ApertureAxis.topInset, labelY: 70 + ApertureAxis.topInset)
        case .bars:
            let ink = PilaApertureInk(pen: pen)
            for slot in slots where !slot.isToday {
                ink.draw(slot, layout: self, scale: scale, highlighted: false)
            }
        case .focus:
            var marks = Path()
            for slot in slots where !slot.isToday && slot.focusedValue > 0 {
                addInnerShutters(for: slot, scale: scale, to: &marks)
            }
            pen.ctx.setFillColor(pen.ink(pen.colors.apertureFocusBlade))
            pen.ctx.addPath(marks.cgPath)
            pen.ctx.fillPath()
        }
    }
}

// Cached and active apertures share the same channel, glow and shutter geometry.
private struct PilaApertureInk {
    let pen: PilaDayInk
    let border, paper: CGColor

    init(pen: PilaDayInk) {
        self.pen = pen
        border = pen.ink(pen.colors.apertureChannelBorder)
        paper = pen.ink(pen.colors.apertureChannelFill)
    }

    func draw(_ slot: PilaBilateralApertureSlot, layout: PilaBilateralApertureLayout, scale: Double, highlighted: Bool) {
        let ctx = pen.ctx, colors = pen.colors
        let midY = ApertureAxis.midY, maxHalf = ApertureAxis.maxHalf
        let x = slot.centerX * scale, w = slot.channelWidth * scale
        guard slot.state == .value else {
            pen.mark(slot.state, x: x, y: midY)
            return
        }
        let bounds = layout.openingBounds(for: slot, midY: midY, maxHalfHeight: maxHalf)
        if slot.isPeak {
            let glow = pen.ink(colors.opticalCoralGlow)
            let stops = [cgColorWithAlphaScale(glow, 0.27), cgColorWithAlphaScale(glow, 0)]
            if let gradient = CGGradient(colorsSpace: agySRGBColorSpace, colors: stops as CFArray, locations: [0, 1]) {
                for y in [bounds.topY - 1, bounds.bottomY + 1] {
                    let center = CGPoint(x: x, y: y)
                    ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                           endCenter: center, endRadius: 6, options: [])
                }
            }
        }
        let left = x - w / 2, right = x + w / 2
        let channel = CGRect(x: left, y: bounds.topY, width: w, height: max(0.5, bounds.bottomY - bounds.topY))
        ctx.setStrokeColor(border)
        ctx.stroke(channel, width: 0.85)
        ctx.setFillColor(paper)
        ctx.fill(channel)
        let shutter = slot.isPeak ? (highlighted ? colors.opticalCoral : colors.aperturePeak)
                                  : (highlighted || slot.isToday ? colors.inkPrimary : colors.apertureShutterNormal)
        ctx.setFillColor(pen.ink(shutter))
        let radius = min(2, w / 2)
        for sign in [-1.0, 1.0] {
            let y = sign < 0 ? bounds.topY : bounds.bottomY
            let outer = y + sign * 2
            ctx.move(to: CGPoint(x: left, y: y))
            ctx.addLine(to: CGPoint(x: right, y: y))
            ctx.addQuadCurve(to: CGPoint(x: right - radius, y: outer), control: CGPoint(x: right, y: outer))
            ctx.addLine(to: CGPoint(x: left + radius, y: outer))
            ctx.addQuadCurve(to: CGPoint(x: left, y: y), control: CGPoint(x: left, y: outer))
            ctx.closePath()
            ctx.fillPath()
        }
    }
}

extension PilaBilateralApertureLayout {
    func drawDay(_ day: PilaBilateralApertureSlot, in context: inout GraphicsContext, scale: Double,
                 colors: PilaSurfaceTokens, highlighted: Bool, fractions: AnimatablePair<Double, Double>?) {
        // Feed both interpolated fractions back through the core shutter geometry.
        let slot = fractions.map { pair in
            PilaBilateralApertureSlot(index: day.index, dayKey: day.dayKey, dayOfMonth: day.dayOfMonth,
                centerX: day.centerX, hitMinX: day.hitMinX, hitMaxX: day.hitMaxX, channelWidth: day.channelWidth,
                state: day.state, value: day.value, openingFraction: pair.first,
                focusedValue: day.focusedValue, focusedOpeningFraction: pair.second, isPeak: day.isPeak, isToday: day.isToday)
        } ?? day
        if highlighted && (slot.state == .zero || slot.state == .missing) {
            let width = slot.channelWidth * scale
            let rect = CGRect(x: slot.centerX * scale - width / 2, y: ApertureAxis.midY - ApertureAxis.maxHalf,
                              width: width, height: 2 * ApertureAxis.maxHalf)
            context.fill(Capsule().path(in: rect), with: .color(colors.inkPrimary.opacity(0.06)))
        }
        context.withCGContext { ctx in
            let ink = PilaApertureInk(pen: PilaDayInk(ctx: ctx, colors: colors))
            ink.draw(slot, layout: self, scale: scale, highlighted: highlighted)
        }
        if slot.focusedValue > 0 {
            var marks = Path()
            addInnerShutters(for: slot, scale: scale, to: &marks)
            context.fill(marks, with: .color(colors.apertureFocusBlade))
        }
    }

    fileprivate func addInnerShutters(for slot: PilaBilateralApertureSlot, scale: Double, to marks: inout Path) {
        guard let blades = innerBlades(for: slot, midY: ApertureAxis.midY, maxHalfHeight: ApertureAxis.maxHalf) else { return }
        let width = min(slot.channelWidth * scale, max(1.6, slot.channelWidth * scale - 1.7))
        for y in [blades.top, blades.bottom] {
            let rect = CGRect(x: slot.centerX * scale - width / 2, y: y, width: width, height: blades.thickness)
            marks.addRoundedRect(in: rect, cornerSize: CGSize(width: 0.45, height: 0.45))
        }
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

    @State private var pinnedRowId: String?

    var body: some View {
        let attribution = snapshot.sourceBreakdown?.modelSourcesById ?? [:]
        let sources = attribution.reduce(into: [String: Set<AgentSource>]()) { map, pair in
            map[pair.key.lowercased(), default: []].formUnion(pair.value)
        }
        let total = max(snapshot.usage.cost, entries.reduce(0) { $0 + $1.usage.cost })
        PilaCard(tone: .cool) {
            VStack(alignment: .leading, spacing: 0) {
                monoText(String(format: "%@ // %02d", loc.pilaModels, entries.count), 8.5, weight: .medium,
                         color: theme.pila.readableMetaInk, tracking: 0.6)
                    .padding(.bottom, 8)
                if entries.isEmpty {
                    monoText(loc("noData"), 9, color: theme.pila.readableMetaInk)
                }
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    let known = entry.focusTarget.memberIds.reduce(into: Set<AgentSource>()) { result, id in
                        result.formUnion(sources[id] ?? [])
                    }
                    let names = AgentSource.allCases.filter(known.contains).map(\.displayName)
                    let share = total > 0 ? min(1, max(0, entry.usage.cost / total)) : 0
                    let percent = String(format: "%.1f%%", share * 100)
                    let amount = formatCostTabular(entry.usage.cost)
                    let pinned = pinnedRowId == entry.id
                    let summary = ([entry.usage.name, percent, amount] + names).joined(separator: " · ")
                    let hint = loc.pilaModelPinHint(pinned: pinned)
                    HStack(spacing: 7) {
                        monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
                        PilaOvalBadge(text: entry.focusTarget.shortCode, tone: .cool).fixedSize()
                        Text(entry.usage.name).font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.pila.inkPrimary)
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        PilaProportionalDotScale(fraction: share).equatable()
                        monoText(percent, 9, color: theme.pila.inkSecondary, tabular: true)
                            .frame(width: 36, alignment: .trailing)
                        monoText(amount, 10.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                            .frame(minWidth: 62, alignment: .trailing).fixedSize()
                    }
                    .frame(height: 22)
                    .background {
                        PilaModelFocusObserver(focus) { target in
                            Capsule().fill(theme.pila.cardElevated.opacity(target?.rowId == entry.id ? 1 : 0))
                                .padding(.horizontal, -6)
                        }
                    }
                    .modifier(TelemetryStaticSafeActionModifier(
                        isStaticRender: staticRender || !visible, cursorToken: "pila-model-\(entry.id)",
                        enabled: true, helpText: summary + "\n" + hint, a11yLabel: summary, isSelected: pinned,
                        onHoverChanged: { preview($0, entry: entry) }, onActivate: { pin(entry) }
                    ))
                    .accessibilityHint(hint)
                }
            }
            .padding(14)
        }
        .onChange(of: visible) { if !$0 { pinnedRowId = nil } }
        .onDisappear { pinnedRowId = nil }
        .onChange(of: focus.targets) { _ in
            if let pinnedRowId, focus.targetsByID[pinnedRowId] == nil { self.pinnedRowId = nil }
        }
    }

    private func preview(_ inside: Bool, entry: DisplayModelEntry) {
        guard visible, !staticRender else { return }
        if inside, focus.current?.rowId != entry.id {
            focus.router.onFocus(entry.focusTarget)
            CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
        } else if !inside, focus.current?.rowId == entry.id {
            focus.router.onFocus(pinnedRowId.flatMap { focus.targetsByID[$0] })
        }
    }

    private func pin(_ entry: DisplayModelEntry) {
        guard visible, !staticRender else { return }
        let next = pinnedRowId == entry.id ? nil : entry.focusTarget
        pinnedRowId = next?.rowId
        focus.router.onFocus(next)
        CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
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
                    monoText(String(format: "%@ // %02d", loc("topWorkspacesTitle").uppercased(), workspaces.count), 8.5, weight: .medium,
                             color: theme.pila.readableMetaInk, tracking: 0.6)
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
        let row = HStack(spacing: 7) {
            monoText(String(format: "%02d", index + 1), 8, color: theme.pila.readableMetaInk, tabular: true)
            if snapshot.canToggleWorkspace {
                Image(systemName: selected ? "chevron.down" : "chevron.right")
                    .font(.system(size: 7, weight: .medium))
                    .foregroundStyle(theme.pila.readableMetaInk)
                    .frame(width: 7)
            }
            Text(workspace.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.pila.inkPrimary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let outcome = verifiedRepo {
                let commits = String(format: loc("gitCommitsShortFmt"), outcome.commitCount)
                let delta = GitOutcomeLogic.formatCompactLineDelta(insertions: outcome.insertions, deletions: outcome.deletions)
                monoText(outcome.commitCount == 0 ? loc("gitZeroCommits") : "\(commits) \(delta)",
                         8.5, color: theme.pila.inkSecondary, tabular: true).fixedSize()
            }
            monoText(amount, 10.5, weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                .frame(minWidth: 62, alignment: .trailing).fixedSize()
        }
        .frame(height: 22)
        .background(Capsule().fill(theme.pila.cardElevated.opacity(highlighted ? 1 : 0)).padding(.horizontal, -6))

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
