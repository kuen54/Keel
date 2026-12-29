import SwiftUI

struct PilaUsagePage: ViewModifier {
    let focus: PilaUsageFocus
    let snapshot: PilaUsageRenderSnapshot
    @Environment(\.pilaEscape) private var escape
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    var gate = PilaMotionGate()

    func body(content: Content) -> some View {
        let animated = gate.allows(true)
        content
            // Cover plain actions too, including the inline drawer's close button.
            // A focused barcode or matrix publishes its more specific role.
            .modifier(PilaActionFocus())
            .padding(.horizontal, 12)
            .allowsHitTesting(visible && !staticRender)
            .transaction { transaction in
                if !animated {
                    transaction.disablesAnimations = true
                    transaction.animation = nil
                }
            }
            .background {
                PilaModelFocusObserver(focus) { focusedModel in
                    Color.clear
                        .onAppear {
                            if !staticRender { focus.router.bindEscape(escape) }
                            reconcile()
                        }
                        .onChange(of: focus.targets) { _ in reconcile() }
                        .onChange(of: focusedModel) { _ in reconcile() }
                }
            }
            .onChange(of: snapshot.inspectionKey) { _ in clear() }
            .onChange(of: visible) { if !$0 { clear() } }
            .onDisappear {
                clear()
                if !staticRender { focus.router.bindEscape(nil) }
            }
    }

    private func reconcile() {
        let resolved = visible ? focus.resolved(focus.current) : nil
        guard !staticRender, focus.current != resolved else { return }
        focus.router.focusModel(resolved)
    }

    private func clear() {
        if !staticRender { focus.router.focusModel(nil) }
    }
}

extension Localizer {
    func pilaPeriod(_ scope: UsagePeriodScope) -> String {
        switch scope {
        case .today: return self("periodTodayShort")
        case .week: return self("periodWeekShort")
        case .month: return self("periodMonthShort")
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
        sourceLabels = lookup.mapValues { day in
            let map = snapshot.dailyModelSources[day.dateString] ?? snapshot.sourceBreakdown?.dailyModelSources[day.dateString]
                ?? [:]
            let ids = Set(day.models.map { $0.id.lowercased() })
            let sources = map.reduce(into: Set<AgentSource>()) { result, pair in
                if ids.contains(pair.key.lowercased()) { result.formUnion(pair.value) }
            }
            return AgentSource.allCases.filter(sources.contains).map(\.badgeCode).joined(separator: " · ")
        }
        activeKeys = snapshot.scope.activeKeys(today: snapshot.todayKey)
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

extension PilaType {
    func usageWidth(_ string: String, language: AppLanguage) -> CGFloat {
        measuredWidth(string, language: language)
    }
}

struct PilaUsageFooter: View {
    let left, right: String
    let language: AppLanguage
    let metrics: PilaUsageFooterMetrics
    let numeric: Bool
    @Environment(\.agyTheme) private var theme

    init(left: String, right: String, language: AppLanguage, numeric: Bool = false) {
        self.language = language
        self.numeric = numeric
        self.left = PilaType.uppercase(left, language: language)
        self.right = PilaType.uppercase(right, language: language)
        metrics = PilaUsageFooterMetrics(leftWidth: PilaType.micro.measuredWidth(self.left, language: language),
                                         rightWidth: PilaType.micro.measuredWidth(self.right, language: language))
    }

    var body: some View {
        let layout = metrics.stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            PilaType.micro.text(left, language: language).fixedSize().frame(height: 14)
                .foregroundStyle(theme.pila.inkMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
            PilaType.micro.text(right, language: language).fixedSize().frame(height: 14)
                .foregroundStyle(numeric ? theme.pila.ink : theme.pila.inkMuted)
                .frame(maxWidth: metrics.stacked ? .infinity : nil, alignment: .trailing)
        }
    }
}

struct PilaUsageLabel: View {
    let text: String
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    init(_ text: String) { self.text = text }

    var body: some View {
        PilaType.label.text(PilaType.uppercase(text, language: loc.language), language: loc.language)
            .foregroundStyle(theme.pila.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 17)
    }
}

struct PilaUsageListHeader<Accessory: View>: View {
    let title: String
    let count: Int
    var hiddenCount: Int = 0
    var expanded: Binding<Bool> = .constant(false)
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic

    var body: some View {
        HStack(spacing: 8) {
            PilaUsageLabel(String(format: "%@ // %02d", title, count))
            if hiddenCount > 0 {
                let text = expanded.wrappedValue ? loc("pilaShowLess") : String(format: loc("pilaUsageMore"), hiddenCount)
                let label = PilaType.value.text(text, language: loc.language)
                    .foregroundStyle(theme.pila.ink).fixedSize().frame(minHeight: 24)
                    .contentShape(Rectangle())
                if isStatic { label }
                else {
                    Button { expanded.wrappedValue.toggle() } label: { label }
                        .buttonStyle(.plain)
                        .modifier(PilaActionFocus())
                }
            }
            Spacer(minLength: 0)
            accessory()
        }
        .frame(height: hiddenCount > 0 ? 24 : 17)
    }
}

struct PilaUsageLedger: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var cost: Bool { snapshot.metric == .cost }
    private var heroId: String { cost ? "cost.hero" : "tokens.hero" }
    private var title: String { loc(cost ? "cost" : "tokens") }
    private var meta: String { PilaType.uppercase(title, language: loc.language) + " // " + snapshot.periodLabel }
    private var partial: Bool {
        guard let split = snapshot.splitSummary else { return snapshot.sourceBreakdown?.isComplete == false }
        return !split.breakdown.isComplete || split.breakdown.requestedSources.contains(where: split.isPartial)
    }

    private var stackedHeader: Bool {
        let titleWidth = PilaType.title.measuredWidth(title, language: loc.language)
        let metaWidth = PilaType.label.measuredWidth(meta, language: loc.language)
        let badge = partial ? 14 + PilaType.micro.measuredWidth(PilaType.uppercase(loc("sourcePartialTag")), language: loc.language) : 0
        return titleWidth + metaWidth + badge + 8 + 22 + 12 > 352
    }

    private var delta: String? {
        guard cost, snapshot.selectedScope == .today, let day = Int(snapshot.todayKey.suffix(2)),
              let result = UsageTelemetryLogic.costDeltaPercent(todayCost: snapshot.usage.cost,
                  daily: snapshot.daily ?? [], todayDay: day) else { return nil }
        return PilaType.uppercase(String(format: loc("vs7dAvgFmt"), formatSignedPercent(result)), language: loc.language)
    }

    var body: some View {
        let series = PilaDailySeries(snapshot)
        let chart = PilaBarcodeLayout.build(slots: series.slots, availableWidth: 352,
            mode: cost ? .bilateral : .baseline, plotHeight: cost ? 56 : 44, cliffDayKeys: series.cliffDayKeys,
            labelWidths: PilaBarcode.labelWidths(for: series.slots, language: loc.language),
            focusedValuesByDayKey: nil, fillInternalDayGaps: true)
        let input = snapshot.drillDown(router: focus.router)
        let day = input.phase.activeTarget?.dateString.flatMap { series.days[$0] }
        let stacked = stackedHeader
        let footer = cost ? rates : nil
        let comparison = delta
        let keys = [loc("pilaUsageMessages"), loc(cost ? "tokens" : "cost"), loc("pilaUsageSources")]
        let longest = keys.map { PilaType.label.measuredWidth(PilaType.uppercase($0), language: loc.language) }.max() ?? 0
        let keyWidth = min(152, max(104, longest + 12))
        let header: CGFloat = 24 + 24 + (stacked ? 17 : 0) + (comparison == nil ? 0 : 17)
        let register: CGFloat = 10 + 17 * 3 + (snapshot.showingCachedAfterFailure ? 28 : 0)
        let top = 40 + header + register + (footer.map { 13 + $0.metrics.height } ?? 0)
        let bottom = dailyHeight(chart, input: input)
        let height = top + 16 + bottom
        VStack(spacing: 0) {
            PilaTypeSelector(options: UsagePeriodScope.allCases, selection: snapshot.activeScope,
                             disabledOptions: snapshot.scope.disabledOptions, onSelect: { scope in
                guard snapshot.selectedScope != nil else { return }
                focus.router.onSelectScope(scope)
                CraftEngine.shared.perform(.costStrataShift, enabled: hapticsEnabled)
            }, label: loc.pilaPeriod)
            .frame(width: 352, alignment: .leading)
            .help(snapshot.selectedScope == nil ? loc("pilaMonthLockedHint") : loc.pilaPeriod(snapshot.activeScope))

            PilaDuplexCard(axis: .stacked, splitFraction: (top + 8) / height, tone: .warm, secondaryTone: .warm,
                           primaryId: heroId, secondaryId: cost ? "cost.daily" : "tokens.daily",
                           primaryKind: .register, secondaryKind: .chart) {
                hero(stacked: stacked, comparison: comparison, keys: keys, keyWidth: keyWidth, footer: footer)
            } secondary: {
                VStack(alignment: .leading, spacing: 12) {
                    PilaDailyPlot(snapshot: snapshot, focus: focus, series: series, layout: chart,
                                  focusedLayouts: series.focusedPlots(focus.targets, focusing: chart.focusing))
                        .id(snapshot.inspectionKey)
                    if input.phase.activeDay != nil {
                        PilaDrillDownCard(input: input, day: day, inline: true)
                    }
                }
            }
            .frame(height: height)
        }
    }

    private func dailyHeight(_ chart: PilaBarcodeLayout, input: PilaDrillDownInput) -> CGFloat {
        // Daily line box, gap, plot, marker band and axis.
        let plot = CGFloat(chart.plotHeight + chart.markerBandHeight) + 17 + 8 + (chart.labels.isEmpty ? 0 : 17)
        guard input.phase.activeDay != nil else { return 40 + plot }
        // Inline detail shares the face insets. Both rules include 6pt padding per side.
        let register = 17 + 2 * 17 + 17
        let sessions = min(input.phase.sessions.count, CostDrillDownMachine.maxSessions)
        let detail = sessions == 0 ? 17 : sessions * 24
        let close = input.actions.onCollapseDrillDown == nil ? 0 : 24
        let drawer = 12 + 2 * 13 + register + detail + close
        return 40 + plot + CGFloat(drawer)
    }

    private var metadata: some View {
        HStack(spacing: 6) {
            PilaUsageLabel(meta)
            if partial { PilaBadgeKey(text: loc("sourcePartialTag")) }
        }.fixedSize().frame(height: 17)
    }

    private func hero(stacked: Bool, comparison: String?, keys: [String], keyWidth: CGFloat,
                      footer: PilaUsageFooter?) -> some View {
        let usage = snapshot.usage
        let failed = snapshot.showingCachedAfterFailure
        let amount = formatCostTabular(usage.cost)
        let tokens = formatTokensShort(usage.totalTokens).uppercased()
        // A visible page failure takes the single P1 grant ahead of an off-tab badge.
        let lamp = PilaOrbCandidate(id: heroId, role: .lamp, priority: failed ? .p1 : .p4,
                                    semantic: failed ? .coral : (cost ? .indigo : .mint),
                                    faceId: heroId, cardId: heroId, specificity: failed ? 2 : 0)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                PilaType.title.text(title, language: loc.language).fixedSize().frame(height: 24).pilaFirstLine()
                Spacer(minLength: 12)
                if !stacked { metadata.padding(.trailing, 8) }
                PilaOrb(candidate: lamp)
            }.frame(height: 24)
            if stacked { metadata }
            PilaType.heroValue.text(cost ? amount : tokens, language: loc.language).fixedSize().frame(height: 24)
            if let comparison {
                PilaType.quiet.text(comparison, language: loc.language).foregroundStyle(theme.pila.inkQuiet).frame(height: 17)
            }
            if failed {
                HStack(spacing: 6) {
                    PilaAlertKey(text: loc("pilaUsageError"))
                    PilaType.quiet.text(loc("pilaUsageCached"), language: loc.language).foregroundStyle(theme.pila.inkQuiet)
                    Spacer(minLength: 0)
                    if focus.router.actions.onRetry != nil {
                        PilaLink(title: loc("retry")) { focus.router.actions.onRetry?() }
                    }
                }.frame(height: 28)
            }
            // The source value can contain badges, so all three rows share
            // the same measured kv column instead of a separate fixed inset.
            VStack(alignment: .leading, spacing: 0) {
                registerRow(keys[0], width: keyWidth) {
                    PilaType.value.text(formatNumber(usage.totalMessages)).fixedSize().frame(height: 17)
                }
                registerRow(keys[1], width: keyWidth) {
                    PilaType.value.text(cost ? tokens : amount).fixedSize().frame(height: 17)
                }
                registerRow(keys[2], width: keyWidth) {
                    if let split = snapshot.splitSummary { sources(split) }
                    else { PilaType.value.text("—").frame(height: 17) }
                }
            }.padding(.top, 10)
            if let footer {
                Rectangle().fill(theme.pila.ink).frame(width: 8, height: 1).padding(.vertical, 6)
                footer
            }
        }
        .foregroundStyle(theme.pila.ink)
    }

    private func registerRow(_ key: String, width: CGFloat, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            PilaUsageLabel(key).frame(width: width - 12, alignment: .leading)
            value()
        }
        .accessibilityElement(children: .combine)
    }

    private func sources(_ split: UsageSourceSplitSummary) -> some View {
        let sources = AgentSource.allCases.filter(split.breakdown.requestedSources.contains)
        return PilaFlowLayout(spacing: 0) {
            ForEach(sources, id: \.self) { source in
                let flagged = split.isPartial(source)
                let share = split.canShowPercentages ? split.percentage(source) : nil
                let help = flagged ? String(format: loc("sourcePartialHelpFmt"), source.displayName) : source.displayName
                HStack(spacing: 3) {
                    let prefix = source == sources.first ? "" : " · "
                    PilaType.value.text(prefix + source.badgeCode + (share.map { " " + $0 } ?? ""), language: loc.language)
                    if flagged { PilaBadgeKey(text: loc("sourcePartialTag")) }
                }
                .frame(height: 17)
                .help(help).accessibilityElement(children: .combine).accessibilityHint(help)
            }
        }
    }

    private var rates: PilaUsageFooter {
        let sources = snapshot.context.effectiveUsageSources
        var names = [String]()
        if sources.contains(.antigravity) { names.append("Gemini") }
        if sources.contains(.codex) { names.append("OpenAI") }
        if sources.contains(.antigravity) || sources.contains(.claudeCode) { names.append("Claude") }
        return PilaUsageFooter(left: loc("pilaUsageEstimate"),
                               right: String(format: loc("pilaUsageRates"), names.joined(separator: " · ")),
                               language: loc.language)
    }
}

// MARK: - Daily barcode

private extension PilaDailySeries {
    func detail(_ slot: PilaBarcodeLayout.Slot, target: ModelFocusTarget?, loc: Localizer, exact: Bool = false) -> String {
        let key = slot.dayKey
        let month = Int(key.dropFirst(5).prefix(2)) ?? 0
        let date = !exact && (1...12).contains(month)
            ? (loc.language == .en ? "\(shortMonthNames[month - 1]) \(slot.dayOfMonth)" : "\(month)月\(slot.dayOfMonth)日")
            : key
        guard slot.state != .missing, let day = days[key] else { return date + " · " + loc("pilaMissing") }
        var parts = [date, exact && !isCost ? formatNumber(day.totalTokens) : formatted(slot.value)]
        if exact && slot.isPeak { parts.append(loc("peakTag")) }
        if !day.models.isEmpty {
            let count = day.models.reduce(0) { $0 + $1.messages }
            parts.append(String(format: loc("pilaUsageMessageCount"), formatNumber(count)))
        }
        if let target, slot.value > 0 {
            let share = String(format: "%.1f%%", slot.focusedValue / slot.value * 100)
            let amount = exact && !isCost ? formatNumber(safeRoundedInt(slot.focusedValue, min: 0, max: Int.max))
                                          : formatted(slot.focusedValue)
            parts.append("\(target.shortCode) \(amount) (\(share))")
        }
        if let sources = sourceLabels[key], !sources.isEmpty { parts.append(sources) }
        if !isCost, let cliff = day.pilaCliffDetail(isModelFocused: target != nil, countFormat: loc("pilaCliffTagFormat")) {
            parts.append(cliff)
        }
        return parts.joined(separator: " · ")
    }
}

private struct PilaDailyPlot: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus
    let series: PilaDailySeries
    let layout: PilaBarcodeLayout
    let focusedLayouts: [String: PilaBarcodeLayout]
    @Environment(\.agyTheme) private var theme
    @State private var hover = PilaChartHoverChannel<String>()
    @Environment(\.pilaHoverPreview) private var preview
    @Environment(\.pilaPinnedDay) private var pinnedDay
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        let pin: String?
        if isStatic, case .day(let key) = preview { pin = key }
        else { pin = pinnedDay ?? (isStatic ? snapshot.drillDownPhase.activeTarget?.dateString : nil) }
        return plot(pin: pin)
    }

    private func plot(pin: String?) -> some View {
        PilaModelFocusObserver(focus) { target in
            let plot = target.flatMap { focusedLayouts[$0.rowId] } ?? layout
            let sample = PilaEndpointSample(snapshot: snapshot, record: series.days[snapshot.todayKey], layout: plot, target: target)
            VStack(spacing: 8) {
                PilaDailyHeader(hover: hover, series: series, layout: plot, target: target, pin: pin)
                PilaBarcode(layout: plot, accentIndex: plot.costPeakAccentIndex,
                            accentColor: series.isCost ? theme.pila.accentIndigo : nil,
                            accentFaceId: series.isCost ? "cost.daily" : nil,
                            accentSemantic: series.isCost ? "indigo" : nil,
                            showsAverage: plot.maxValue > 0,
                            activeKeys: series.activeKeys, selectedDayKey: pin,
                            onInspect: { hover.update($0?.dayKey) }, onSelect: select,
                            readout: { series.detail($0, target: target, loc: loc, exact: true) })
                    .modifier(PilaTodayEndpoint(layout: plot, sample: sample))
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
    }

    private func select(_ slot: PilaBarcodeLayout.Slot) {
        guard visible, !isStatic, snapshot.canToggleDay, slot.state == .value,
              let toggle = focus.router.actions.onToggleDay else { return }
        CraftEngine.shared.perform(.chronometerPin, enabled: hapticsEnabled)
        toggle(slot.dayOfMonth, series.days[slot.dayKey])
    }
}

private struct PilaDailyHeader: View {
    @ObservedObject var hover: PilaChartHoverChannel<String>
    let series: PilaDailySeries
    let layout: PilaBarcodeLayout
    let target: ModelFocusTarget?
    let pin: String?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic

    private var summary: String {
        guard let peak = layout.peakSlot else { return loc("pilaNoUsage") }
        return String(format: loc("pilaUsageAveragePeak"), series.formatted(layout.activeAverageValue),
                      peak.dayOfMonth, series.formatted(peak.value))
    }

    var body: some View {
        let key = isStatic ? pin : hover.target ?? pin
        HStack(alignment: .top, spacing: 6) {
            PilaUsageLabel(loc("pilaUsageDaily")).fixedSize().frame(height: 17).pilaFirstLine()
            Spacer(minLength: 0)
            if let key, let slot = layout.slot(dayKey: key), slot.state != .future {
                PilaType.emphasis.text(series.detail(slot, target: target, loc: loc), language: loc.language)
                    .foregroundStyle(theme.pila.ink).multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 17)
                    .accessibilityHidden(true)
            } else {
                PilaType.label.text(PilaType.uppercase(summary, language: loc.language), language: loc.language)
                    .foregroundStyle(theme.pila.inkQuiet)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 17)
                    .help(loc("pilaMonthAvgActiveNote"))
            }
        }
    }
}

private struct PilaEndpointSample: Equatable {
    let key: PilaTodayEndpointTransitionKey
    let history: UInt64
    let target: ModelFocusTarget?
    let value: Double
    let focusedValue: Double

    init?(snapshot: PilaUsageRenderSnapshot, record: DailyUsage?, layout: PilaBarcodeLayout, target: ModelFocusTarget?) {
        guard let day = layout.slot(dayKey: snapshot.todayKey), day.isToday else { return nil }
        let raw = record.map { snapshot.metric == .cost ? $0.cost : Double($0.totalTokens) }
        let complete = snapshot.sourceBreakdown?.isComplete != false && raw == day.value
            && (day.state == .zero || day.state == .value)
        key = PilaTodayEndpointTransitionKey(inspectionKey: snapshot.inspectionKey, todayKey: day.dayKey,
                                            scalePeak: layout.maxValue, isValidCompleteSnapshot: complete)
        var digest = PilaGeometryDigest()
        for slot in layout.slots where !slot.isToday {
            digest.combine(slot.dayKey)
            digest.combine(slot.state.rawValue)
            digest.combine(slot.value)
            digest.combine(slot.focusedValue)
        }
        history = digest.value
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

// Clip just today's growing endpoint. S5 keeps its final bitmap, labels,
// inspection values, marker band and peak scale throughout the transition.
private struct PilaTodayEndpoint: ViewModifier {
    let layout: PilaBarcodeLayout
    let sample: PilaEndpointSample?
    @State private var previous: PilaEndpointSample?
    var gate = PilaMotionGate()

    @ViewBuilder func body(content: Content) -> some View {
        if gate.allows(true), let sample, let today = layout.todaySlot {
            content
                .padding(PilaEndpointMask.bleed)
                .mask(PilaEndpointMask(slot: today, mode: layout.mode, plotHeight: layout.plotHeight,
                                       animatableData: AnimatablePair(today.height, today.focusedHeight)).fill(style: FillStyle(eoFill: true))
                    .animation(sample.canAnimate(from: previous) ? PilaMotion.dataSettle : nil, value: sample)
                    .transaction { $0.animation = nil })
                .padding(-PilaEndpointMask.bleed)
                .onAppear { previous = sample }
                .onChange(of: sample) { previous = $0 }
                .onDisappear { previous = nil }
        } else {
            content
        }
    }
}

private struct PilaEndpointMask: Shape {
    static let bleed: CGFloat = 8
    let slot: PilaBarcodeLayout.Slot
    let mode: PilaBarcodeLayout.Mode
    let plotHeight: CGFloat
    var animatableData: AnimatablePair<Double, Double>

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        func trim(width: CGFloat, height: CGFloat, final: CGFloat) {
            guard height < final, width > 0 else { return }
            let factor: CGFloat = mode == .bilateral ? 0.5 : 1
            let y = Self.bleed + (plotHeight - final) * factor
            let x = Self.bleed + slot.centerX - width / 2
            let delta = (final - height) * factor
            path.addRect(CGRect(x: x, y: y, width: width, height: delta))
            if mode == .bilateral {
                path.addRect(CGRect(x: x, y: y + final - delta, width: width, height: delta))
            }
        }
        trim(width: slot.width + 1, height: animatableData.first, final: slot.height)
        trim(width: slot.width - 1.5, height: animatableData.second, final: min(slot.focusedHeight, animatableData.first))
        return path
    }
}
