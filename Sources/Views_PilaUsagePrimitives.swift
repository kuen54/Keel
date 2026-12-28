import SwiftUI

struct PilaUsagePage: ViewModifier {
    let focus: PilaUsageFocus
    let snapshot: PilaUsageRenderSnapshot
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    var gate = PilaMotionGate()

    func body(content: Content) -> some View {
        let animated = gate.allows(true)
        content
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
                        // A restored model focus must never outrank an open drawer.
                        .pilaEscapeEntry(id: "usage.modelFocus", active: focusedModel != nil && !snapshot.drillDownPhase.isExpanded,
                                         ownerTrack: "track-a") { clear() }
                        .onAppear { reconcile() }
                        .onChange(of: focus.targets) { _ in reconcile() }
                        .onChange(of: focus.current) { _ in reconcile() }
                }
            }
            .pilaEscapeEntry(id: "usage.drillDown", active: snapshot.drillDownPhase.isExpanded && visible && snapshot.canCollapseDrillDown,
                             ownerTrack: "track-a") { focus.router.actions.onCollapseDrillDown?() }
            .onChange(of: snapshot.inspectionKey) { _ in clear() }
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
        let attributed = NSMutableAttributedString(string: string, attributes: [
            .font: nsFont(language: language), .kern: tracking
        ])
        for range in Self.cjkRanges(in: string) { attributed.removeAttribute(.kern, range: range) }
        return ceil(attributed.size().width)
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
    let hiddenCount: Int
    let faceID: String
    @Binding var expanded: Bool
    @ViewBuilder var accessory: () -> Accessory
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var isStatic

    var body: some View {
        HStack(spacing: 8) {
            PilaUsageLabel(String(format: "%@ // %02d", title, count))
            if hiddenCount > 0 {
                let text = expanded ? loc("pilaShowLess") : String(format: loc("pilaUsageMore"), hiddenCount)
                let label = PilaType.value.text(text, language: loc.language)
                    .foregroundStyle(theme.pila.ink).fixedSize().frame(minHeight: 24)
                    .contentShape(Rectangle())
                if isStatic { label }
                else { Button { expanded.toggle() } label: { label }.buttonStyle(.plain) }
            }
            Spacer(minLength: 0)
            accessory()
        }
        .frame(height: hiddenCount > 0 ? 24 : 17)
        .pilaEscapeEntry(id: faceID, active: hiddenCount > 0 && expanded, ownerTrack: "track-a") { expanded = false }
    }
}

struct PilaUsageLedger: View {
    let snapshot: PilaUsageRenderSnapshot
    let focus: PilaUsageFocus
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    private var cost: Bool { snapshot.metric == .cost }
    private var title: String { loc(cost ? "cost" : "tokens") }
    private var meta: String { PilaType.uppercase(title, language: loc.language) + " // " + snapshot.periodLabel }
    private var partial: Bool {
        guard let split = snapshot.splitSummary else { return snapshot.sourceBreakdown?.isComplete == false }
        return !split.breakdown.isComplete || split.breakdown.requestedSources.contains(where: split.isPartial)
    }

    private var stackedHeader: Bool {
        let titleWidth = PilaType.title.usageWidth(title, language: loc.language)
        let metaWidth = PilaType.label.usageWidth(meta, language: loc.language)
        let badge = partial ? 14 + PilaType.micro.usageWidth(PilaType.uppercase(loc("sourcePartialTag")), language: loc.language) : 0
        return titleWidth + metaWidth + badge + (cost ? 6 : 30) > 352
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
        let extra = (stacked ? 17 : 0) + (delta == nil ? 0 : 17)
        let top = CGFloat(extra) + (cost ? 194 : 190) + (snapshot.showingCachedAfterFailure ? 28 : 0)
        // The expanded notch spends another 34pt on chrome. Reclaim that
        // space from the centered field's surplus, preserving plot and insets.
        let focusClearance: CGFloat = !cost && theme.isIncreasedContrast ? 6 : 0
        let bottom = dailyHeight(chart, input: input) + focusClearance - (theme.isNotch ? 34 : 0)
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
                           primaryId: cost ? "cost.hero" : "tokens.hero", secondaryId: cost ? "cost.daily" : "tokens.daily",
                           primaryKind: .register, secondaryKind: .field) {
                hero(stacked: stacked)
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
        if input.phase.activeDay != nil {
            // At rest a pin dims the field. Reserve room for the readout,
            // day register and the full (up to five session) inline detail.
            let register: CGFloat = cost ? 366 : 340
            return register + CGFloat(input.phase.sessions.count) * 66
        }
        // The 6pt clearance around adjacent S5 marks overlaps horizontally.
        // Allow long, dense months to grow into the panel's normal scroll area.
        let minimum: CGFloat = cost ? 244 : 214
        let coverage = chart.slots.reduce(0.0) { area, slot in
            guard slot.state == .value else { return area }
            return area + (slot.height + 12) * chart.slotPitch
        }
        let markerAndLabelArea = 6_000.0
        return max(minimum, ceil((coverage + markerAndLabelArea) / (396 * 0.15)))
    }

    private var metadata: some View {
        HStack(spacing: 6) {
            PilaUsageLabel(meta)
            if partial { PilaBadgeKey(text: loc("sourcePartialTag")) }
            if !cost {
                PilaOrb(candidate: PilaOrbCandidate(id: "tokens.hero", priority: .p4, semantic: .mint, faceId: "tokens.hero"))
            }
        }.fixedSize()
    }

    private func hero(stacked: Bool) -> some View {
        let usage = snapshot.usage
        let unit = splitTokenParts(usage.totalTokens)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                PilaType.title.text(title, language: loc.language).fixedSize()
                Spacer(minLength: 0)
                if !stacked { metadata }
            }.frame(height: 24)
            if stacked { metadata }
            if let delta {
                PilaType.quiet.text(delta, language: loc.language).foregroundStyle(theme.pila.inkQuiet).frame(height: 17)
            }
            PilaDotNumerals(cost ? formatCostTabular(usage.cost) : unit.number,
                            unit: cost || unit.unit.isEmpty ? nil : unit.unit)
                .frame(height: 16).padding(.vertical, 8)
            if snapshot.showingCachedAfterFailure {
                let face = cost ? "cost.hero" : "tokens.hero"
                HStack(spacing: 6) {
                    PilaOrb(candidate: .init(id: face + ".cached", priority: .p1, semantic: .coral, faceId: face))
                    PilaAlertKey(text: loc("pilaUsageError"))
                    PilaType.quiet.text(loc("pilaUsageCached"), language: loc.language).foregroundStyle(theme.pila.inkQuiet)
                    Spacer(minLength: 0)
                    if focus.router.actions.onRetry != nil {
                        PilaLink(title: loc("retry")) { focus.router.actions.onRetry?() }
                    }
                }.frame(height: 28)
            }
            PilaRegister(style: .kv, rows: [
                .init(key: loc("pilaUsageMessages"), value: formatNumber(usage.totalMessages)),
                .init(key: loc(cost ? "tokens" : "cost"), value: cost ? formatTokensShort(usage.totalTokens).uppercased() : formatCostTabular(usage.cost))
            ])
            if let split = snapshot.splitSummary { sources(split) }
            if cost {
                rates.padding(.top, 10)
            } else {
                PilaInputCache(snapshot: snapshot)
            }
        }
        .foregroundStyle(theme.pila.ink)
    }

    private func sources(_ split: UsageSourceSplitSummary) -> some View {
        let sources = AgentSource.allCases.filter(split.breakdown.requestedSources.contains)
        return HStack(alignment: .top, spacing: 0) {
            PilaUsageLabel(loc("pilaUsageSources")).frame(width: 104, alignment: .leading)
            PilaFlowLayout(spacing: 0) {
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
    }

    private var rates: some View {
        let sources = snapshot.context.effectiveUsageSources
        var names = [String]()
        if sources.contains(.antigravity) { names.append("Gemini") }
        if sources.contains(.codex) { names.append("OpenAI") }
        if sources.contains(.antigravity) || sources.contains(.claudeCode) { names.append("Claude") }
        return VStack(alignment: .leading, spacing: 0) {
            PilaUsageLabel(loc("pilaUsageEstimate"))
            PilaUsageLabel(String(format: loc("pilaUsageRates"), names.joined(separator: " · ")))
        }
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
    @State private var hover = PilaChartHoverChannel<String>()
    @Environment(\.pilaHoverPreview) private var preview
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var isStatic
    @Environment(\.telemetryPanelVisible) private var visible
    @Environment(\.craftHapticsEnabled) private var hapticsEnabled

    var body: some View {
        let pin: String?
        if isStatic, case .day(let key) = preview { pin = key }
        else { pin = snapshot.drillDownPhase.activeTarget?.dateString }
        return plot(pin: pin)
    }

    private func plot(pin: String?) -> some View {
        PilaModelFocusObserver(focus) { target in
            let plot = target.flatMap { focusedLayouts[$0.rowId] } ?? layout
            let sample = PilaEndpointSample(snapshot: snapshot, record: series.days[snapshot.todayKey], layout: plot, target: target)
            VStack(spacing: 12) {
                PilaDailyHeader(hover: hover, series: series, layout: plot, target: target, pin: pin)
                    .frame(minHeight: 34, alignment: .bottom)
                PilaBarcode(layout: plot, candidate: plot.costPeakCandidate, showsAverage: plot.maxValue > 0,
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
            PilaUsageLabel(loc("pilaUsageDaily")).fixedSize()
            Spacer(minLength: 0)
            if let key, let slot = layout.slot(dayKey: key), slot.state != .future {
                PilaType.emphasis.text(series.detail(slot, target: target, loc: loc), language: loc.language)
                    .foregroundStyle(theme.pila.ink).multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 17)
                    .accessibilityHidden(true)
            } else {
                PilaUsageLabel(summary).help(loc("pilaMonthAvgActiveNote"))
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
                // Allow the peak orb to extend beyond the top of the plot.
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
