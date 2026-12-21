import SwiftUI

// MARK: - Legacy shell

@MainActor private final class TimeRouterBox: ObservableObject {
    let router: PilaTimeRouter

    init(actions: PilaTimeActions) {
        router = PilaTimeRouter(actions: actions, onSelectMonth: { _ in })
    }

    func bind(_ input: PilaTimeInput) {
        router.actions = input.actions
        // The old shell only knows how to navigate to a day.
        router.onSelectMonth = { [year = input.viewingYear, actions = input.actions] month in
            let key = AppDate.formatDayKey(year: year, month: month, day: 1)
            actions.onSelectDay(PilaTimeSelection(dayKey: key))
        }
    }
}

private extension WeekTimeChartData {
    func grid(todayKey: String) -> PilaTimeWeekGridLayout {
        var days = [String: DayTimeUsage]()
        for row in rows {
            days[row.dayKey] = DayTimeUsage(intervals: row.intervals, totalSeconds: row.totalSeconds)
        }
        return .build(dayKeys: dayKeys, days: days, todayKey: todayKey)
    }
}

struct PilaTimeView: View {
    let input: PilaTimeInput
    @StateObject private var routerBox: TimeRouterBox
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    init(input: PilaTimeInput) {
        self.input = input
        _routerBox = StateObject(wrappedValue: TimeRouterBox(actions: input.actions))
    }

    var body: some View {
        routerBox.bind(input)
        // The legacy caller owns the device/filter identity. Its input only
        // exposes the effective sources, so compare the actual data by value.
        let context = PilaRenderContext(revision: 0, effectiveUsageSources: input.effectiveUsageSources,
            usageFilter: .all, deviceScopeRevision: 0, theme: theme.cacheKey, language: loc.language)
        let year = input.viewingYear
        let month = input.viewingMonth
        let today = input.todayKey
        let seconds = input.yearData?.days.mapValues(\.totalSeconds)
        let snapshot = PilaTimeRenderSnapshot(
            context: context, timeRange: input.timeRange, viewingYear: year, viewingMonth: month,
            todayKey: today, timeData: input.timeData, weekChartData: input.weekChartData,
            weekGrid: input.weekChartData?.grid(todayKey: today),
            monthGrid: input.timeRange == .month ? input.timeData.map {
                .build(year: year, month: month, days: $0.days, todayKey: today)
            } : nil,
            yearSecondsByDay: seconds,
            yearGrid: seconds.map { .build(year: year, secondsByDay: $0, todayKey: today) },
            selection: input.selection, canDecrementRange: input.canDecrementRange,
            canIncrementRange: input.canIncrementRange, isLoading: input.isLoading, loadFailed: input.loadFailed
        )
        return PilaTimeRenderedView(snapshot: snapshot, router: routerBox.router).equatable()
    }
}

// A StateObject directly observing a channel would invalidate its owning page
// on every crossing. Keep the lifetime here and subscribe only in the leaves.
@MainActor private final class TimeHoverChannels: ObservableObject {
    let week = PilaChartHoverChannel<PilaTimeWeekHoverTarget>()
    let month = PilaChartHoverChannel<PilaGridCoord>()
    let year = PilaChartHoverChannel<PilaGridCoord>()
    let columns = PilaChartHoverChannel<String>()

    func clear() {
        week.clear()
        month.clear()
        year.clear()
        columns.clear()
    }
}

struct PilaTimeRenderedView: View, Equatable {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    @StateObject private var hover = TimeHoverChannels()
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.snapshot == rhs.snapshot
    }

    private var interactive: Bool { panelVisible && !staticRender }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            content
        }
        .padding(.horizontal, 12)
        .allowsHitTesting(interactive)
        .onChange(of: panelVisible) { if !$0 { hover.clear() } }
        .onChange(of: staticRender) { if $0 { hover.clear() } }
        .onChange(of: snapshot.timeRange) { _ in hover.clear() }
        .onChange(of: snapshot.context.effectiveUsageSources) { _ in hover.clear() }
        .onChange(of: snapshot.context.usageFilter) { _ in hover.clear() }
        .onChange(of: snapshot.context.deviceScopeRevision) { _ in hover.clear() }
        .onDisappear { hover.clear() }
    }

    // Preserve cached observations during background refresh. A confirmed
    // zero-filled calendar still supports date and month navigation.
    @ViewBuilder private var content: some View {
        let today = snapshot.todayKey
        let year = snapshot.viewingYear
        switch snapshot.timeRange {
        case .week:
            if let week = snapshot.weekChartData, !week.rows.isEmpty {
                WeekPage(snapshot: snapshot, router: router, week: week,
                         weekGrid: snapshot.weekGrid ?? week.grid(todayKey: today),
                         hoverChannel: hover.week, interactive: interactive)
            } else { stateCard }
        case .month:
            if let grid = snapshot.monthGrid ?? snapshot.timeData.map({
                .build(year: year, month: snapshot.viewingMonth, days: $0.days, todayKey: today)
            }), let last = grid.cells.last(where: \.isInMonth) {
                MonthPage(snapshot: snapshot, router: router, monthGrid: grid, visibleRowCount: last.row + 1,
                          hoverChannel: hover.month, interactive: interactive)
            } else { stateCard }
        case .year:
            if let grid = snapshot.yearGrid ?? snapshot.yearSecondsByDay.map({
                .build(year: year, secondsByDay: $0, todayKey: today)
            }), grid.columnCount > 0 {
                YearPage(snapshot: snapshot, router: router, yearGrid: grid, hoverChannel: hover.year,
                         monthHoverChannel: hover.columns, interactive: interactive)
            } else { stateCard }
        }
    }

    @ViewBuilder private var stateCard: some View {
        if snapshot.isLoading {
            PilaSkeletonCard(title: snapshot.timeRange == .year ? loc("timeLoadingYear") : loc("pilaLoading"))
                .environment(\.telemetryReduceMotion, true)
        } else if snapshot.loadFailed {
            PilaStateCard(glyph: .flag, title: loc("pilaLoadFailed"), description: loc("pilaStateNetworkErrorHint"),
                          onRetry: { if interactive { router.actions.onRetry() } })
        } else {
            PilaStateCard(glyph: .hourglass, title: loc("noData"), description: loc("pilaAllZeroPeriod"))
        }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            PilaSegmentedTrack(options: TimeRange.allCases, selection: snapshot.timeRange, tone: .warm,
                               onSelect: { if interactive { router.actions.onSelectRange($0) } }) { range, selected in
                monoText(range.label(loc).uppercased(), 9.5, weight: .medium,
                         color: selected ? theme.pila.inkPrimary : theme.pila.inkSecondary, tracking: 0.5)
            }
            .frame(width: 176)
            Spacer(minLength: 0)
            if snapshot.timeRange == .week {
                step(previous: true, enabled: snapshot.canDecrementRange)
                monoText(snapshot.weekChartData?.weekRangeLabel ?? "—", 10,
                         weight: .medium, color: theme.pila.inkPrimary, tabular: true)
                    .lineLimit(1).frame(minWidth: 88)
                step(previous: false, enabled: snapshot.canIncrementRange)
            }
        }
    }

    private func step(previous: Bool, enabled: Bool) -> some View {
        let label = loc(previous ? "stepperPrevious" : "stepperNext")
        return Image(systemName: previous ? "chevron.left" : "chevron.right")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(enabled ? theme.pila.inkPrimary : theme.pila.readableMetaInk)
            .frame(width: 26, height: 26)
            .background(enabled ? theme.pila.cardElevated : .clear, in: Circle())
            .modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: staticRender, cursorToken: "pila-time-step-\(previous)",
                enabled: enabled && interactive, helpText: label, a11yLabel: label, isSelected: false,
                onHoverChanged: nil, onActivate: {
                    if previous { router.actions.onDecrementRange() }
                    else { router.actions.onIncrementRange() }
                }
            ))
    }
}

// MARK: - Summary and inspection

// Each component has the same explicit height in the ticket budget and the view.
// The split ticket clips its two panes independently, including during static export.
private enum TimePane {
    case week(rows: Int, expanded: Bool)
    case month(rows: Int)
    case year(rows: Int)

    static let axis: CGFloat = 14
    static let readout: CGFloat = 28
    static let band: CGFloat = 34
    static let spacing: CGFloat = 12
    static let footer: CGFloat = 22
    static let inset: CGFloat = 14
    static let weekRow: CGFloat = 22
    static let monthRow: CGFloat = 27
    static let yearRow: CGFloat = 13

    var contentHeight: CGFloat {
        switch self {
        case .week(let rows, let expanded):
            return Self.axis + 4 + CGFloat(rows) * Self.weekRow + Self.spacing + Self.readout
                + (expanded ? Self.spacing + Self.band : 0)
        case .month(let rows):
            return Self.axis + 5 + CGFloat(rows) * Self.monthRow + Self.spacing + Self.readout + 10 + Self.band
        case .year(let rows):
            return Self.axis + 5 + CGFloat(rows) * Self.yearRow + Self.spacing + Self.readout
        }
    }
}

private struct TimeCard<Content: View>: View {
    let pane: TimePane
    let metrics: [(label: String, value: String)]
    var averageNote: String?
    let showOverlap: Bool
    @ViewBuilder let content: () -> Content
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let ticket = PilaBridgeTicketMetrics(axis: .horizontalSeam)
        let topHeight = 2 * TimePane.inset + 40 + (averageNote == nil ? 0 : 18)
        let bottomHeight = 2 * TimePane.inset + pane.contentHeight + (showOverlap ? TimePane.spacing + TimePane.footer : 0)
        let totalHeight = topHeight + ticket.seamGap + bottomHeight
        let splitFraction = (topHeight + ticket.seamGap / 2) / totalHeight
        PilaSplitTicketCard(metrics: ticket, splitFraction: splitFraction, tone: .cool) {
            summary.padding(TimePane.inset)
        } secondary: {
            VStack(alignment: .leading, spacing: TimePane.spacing) {
                content()
                if showOverlap { OverlapFooter(tone: .cool) }
            }
            .padding(TimePane.inset)
        }
        .frame(height: totalHeight)
        .environment(\.layoutDirection, .leftToRight)
    }

    private var summary: some View {
        let colors = theme.pila
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                ForEach(metrics.indices, id: \.self) { index in
                    VStack(alignment: .leading, spacing: 3) {
                        monoText(metrics[index].label.uppercased(), 8.5, weight: .medium,
                                 color: colors.readableMetaInk, tracking: 0.8)
                            .frame(height: 13)
                        Text(verbatim: metrics[index].value)
                            .font(.system(size: 19, weight: .medium).monospacedDigit())
                            .foregroundStyle(colors.inkPrimary)
                            .frame(height: 24)
                    }
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            if let averageNote {
                monoText(averageNote, 9, color: colors.readableMetaInk)
                    .lineLimit(1).frame(height: 13)
            }
        }
    }
}

private struct OverlapFooter: View {
    let tone: PilaCardTone
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Rectangle().fill(tone == .cool ? theme.pila.hairlineCool : theme.pila.hairlineWarm).frame(height: 0.75)
            monoText(loc("timeOverlapMergedNote"), 9, color: theme.pila.readableMetaInk)
                .lineLimit(1).minimumScaleFactor(0.9)
        }
        .frame(height: TimePane.footer)
    }
}

private struct TimeReadout: View {
    let label: String
    let duration: String
    var interval: ActiveInterval?
    var peak = false
    var tone: PilaCardTone = .cool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        let colors = theme.pila
        HStack(spacing: 8) {
            monoText(label, 9.5, weight: .medium, color: colors.inkSecondary, tabular: true)
            monoText(duration, 10, weight: .semibold, color: colors.inkPrimary, tabular: true)
            Spacer(minLength: 0)
            if let interval {
                let clocks = "\(TimeLogic.formatClock(interval.startSec))–\(TimeLogic.formatClock(interval.endSec))"
                monoText(String(format: loc("pilaSessionSpanFmt"), clocks), 9.5, color: colors.inkSecondary, tabular: true)
            }
            if peak { PilaOvalBadge(text: loc("peakTag"), tone: tone) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.9)
        .padding(.horizontal, 11)
        .frame(height: TimePane.readout)
        .background(colors.cardElevated, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct DayBand: View {
    let layout: PilaDayTimelineLayout
    let totalSeconds: Int
    let todayKey: String
    var snapshotMinute: Int?
    var highlightedHour: Int?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        Group {
            if totalSeconds > 0 && layout.segments.isEmpty {
                monoText(loc("timeEstimatedNote"), 9, color: theme.pila.readableMetaInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                PilaMintPaperTapeView(layout: layout, todayKey: todayKey, snapshotMinute: snapshotMinute,
                                      highlightedHour: highlightedHour)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: TimePane.band)
    }
}

private struct PilaMintPaperTapeView: View {
    let layout: PilaDayTimelineLayout
    let todayKey: String
    let snapshotMinute: Int?
    let highlightedHour: Int?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        VStack(spacing: 2) {
            TapeArtwork(layout: layout).equatable()
                .overlay {
                    if let hour = highlightedHour, (0..<24).contains(hour) {
                        GeometryReader { proxy in
                            let width = proxy.size.width / 24
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(theme.pila.mintPaperTapeInk.opacity(0.18))
                                .frame(width: width)
                                .offset(x: CGFloat(hour) * width)
                        }
                    }
                }
                .frame(height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Color.clear.frame(height: TimePane.axis)
        }
        .overlay {
            TimeNowOverlay(dayKey: layout.dayKey, todayKey: todayKey, snapshotMinute: snapshotMinute, tape: true)
        }
        .environment(\.layoutDirection, .leftToRight)
        .allowsHitTesting(false)
    }

    private struct TapeArtwork: View, Equatable {
        let layout: PilaDayTimelineLayout
        @Environment(\.agyTheme) private var theme

        private enum Key: Hashable {
            case mintTape(UInt64, AGYTheme.CacheKey)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.layout.geometryDigest == rhs.layout.geometryDigest
        }

        var body: some View {
            GeometryReader { proxy in
                CachedCGTelemetryArtwork(key: Key.mintTape(layout.geometryDigest, theme.cacheKey),
                                         width: proxy.size.width, height: proxy.size.height, draw: draw)
            }
        }

        private func draw(_ context: CGContext, size: CGSize) {
            let colors = theme.pila
            let ink = resolveCGColor(colors.mintPaperTapeInk, isDark: theme.isDark)
            context.setFillColor(resolveCGColor(colors.mintPaperTapeBg, isDark: theme.isDark))
            context.fill(CGRect(origin: .zero, size: size))
            context.setFillColor(cgColorWithAlphaScale(ink, 0.20))
            for tick in 0...4 {
                let x = (size.width - 0.5) * CGFloat(tick) / 4
                context.fill(CGRect(x: x, y: 3, width: 0.5, height: size.height - 6))
            }

            context.setFillColor(ink)
            let height: CGFloat = colors.isDark ? 12 : 6
            for segment in layout.segments {
                let mark = segment.tapeMark(width: size.width)
                // Give brief bursts extra vertical ink only. Keep both time edges exact.
                let h = mark.isTick ? min(size.height, height + 4) : height
                let rect = CGRect(x: mark.start, y: (size.height - h) / 2, width: mark.end - mark.start, height: h)
                if mark.isTick {
                    context.addRect(rect)
                    continue
                }
                let radius = min(rect.width, rect.height) / 2
                context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            }
            context.fillPath()
        }
    }
}

// Week snapshots already pin a civil minute. A renderer can also supply one
// for Month, which otherwise has no clock in its data contract.
private enum PilaTimeStaticMinute: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    var pilaTimeStaticMinute: Int? {
        get { self[PilaTimeStaticMinute.self] }
        set { self[PilaTimeStaticMinute.self] = newValue }
    }
}

private struct TimeNowOverlay: View {
    let dayKey: String
    let todayKey: String
    let snapshotMinute: Int?
    let tape: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.pilaTimeStaticMinute) private var staticMinute
    @Environment(\.telemetryPanelVisible) private var panelVisible

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            if dayKey != todayKey {
                markings(nil, width: width)
            } else if staticRender {
                markings(marker(at: pinnedDate, width: width), width: width)
            } else if panelVisible {
                // A civil minute changes discretely, including under Reduce Motion.
                let start = calendar.dateInterval(of: .minute, for: Date())?.start ?? Date()
                TimelineView(.periodic(from: start, by: 60)) { clock in
                    markings(marker(at: clock.date, width: width), width: width)
                }
            } else {
                markings(marker(at: Date(), width: width), width: width)
            }
        }
        .allowsHitTesting(false)
        .transaction { $0.animation = nil }
    }

    private var calendar: Calendar {
        var local = AppDate.gregorian
        local.timeZone = .current
        return local
    }

    private var pinnedDate: Date? {
        guard let minute = staticMinute ?? snapshotMinute, (0..<1440).contains(minute),
              let day = AppDate.parseDayKeyComponents(todayKey) else { return nil }
        return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                  hour: minute / 60, minute: minute % 60))
    }

    private func marker(at date: Date?, width: CGFloat) -> PilaTimeNowMarkerLayout? {
        guard let date else { return nil }
        // Retire yesterday's mark even if the new snapshot hasn't arrived yet.
        let local = calendar
        let today = ScanCalendarIdentity.make(now: date, timeZone: local.timeZone).localDayKey
        return PilaTimeNowMarkerLayout.build(dayKey: dayKey, todayKey: today, now: date,
                                             calendar: local, axisWidth: width)
    }

    private func markings(_ marker: PilaTimeNowMarkerLayout?, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let marker {
                let pixel = 1 / max(1, displayScale)
                let left = min(width - pixel, floor(width * marker.fraction / pixel) * pixel)
                let top: CGFloat = tape ? 0 : 3
                let diameter: CGFloat = tape ? 4.5 : 3.5
                if tape {
                    // Blank paper beyond the current minute, even for a highlighted hour.
                    theme.pila.mintPaperTapeBg
                        .frame(width: width, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .mask(alignment: .trailing) { Rectangle().frame(width: width - left) }
                }
                Rectangle().fill(theme.pila.inkSecondary)
                    .frame(width: pixel, height: tape ? 18 : TimePane.weekRow - 2 * top)
                    .offset(x: left, y: top)
                Circle().fill(theme.pila.inkPrimary).frame(width: diameter, height: diameter)
                    .position(x: left + pixel / 2, y: top)
            }
            if tape {
                TimeHourAxis(marker: marker).offset(y: TimePane.band - TimePane.axis)
            }
        }
        .frame(width: width, height: tape ? TimePane.band : TimePane.weekRow, alignment: .topLeading)
    }
}

private struct TimeHourAxis: View {
    var marker: PilaTimeNowMarkerLayout?
    @Environment(\.agyTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                if marker?.hiddenFixedTicks.contains(hour) != true {
                    monoText(String(format: "%02d", hour), 9, color: theme.pila.readableMetaInk, tabular: true)
                        .position(x: max(6, min(proxy.size.width - 6, proxy.size.width * CGFloat(hour) / 24)),
                                  y: TimePane.axis / 2)
                }
            }
            if let marker {
                monoText(marker.clockLabel, 9, weight: .semibold, color: theme.pila.inkPrimary, tabular: true)
                    .position(x: proxy.size.width * marker.clampedLabelFraction, y: TimePane.axis / 2)
            }
        }
        .frame(height: TimePane.axis)
    }
}

// MARK: - Static fields and independent pointer layers

private enum TimeField {
    case week(PilaTimeWeekGridLayout)
    case month(PilaTimeMonthGridLayout, rows: Int)
    case year(PilaTimeYearGridLayout)

    enum Key: Hashable {
        case week(UInt64), month(UInt64, Int), year(UInt64)
    }

    var key: Key {
        switch self {
        case .week(let grid): return .week(grid.geometryDigest)
        case .month(let grid, let rows): return .month(grid.geometryDigest, rows)
        case .year(let grid): return .year(grid.geometryDigest)
        }
    }

    func geometry(in size: CGSize) -> FieldGeometry {
        switch self {
        case .week(let grid):
            return FieldGeometry(size: size, cols: 24, rows: grid.dayKeys.count, maxRadius: 5)
        case .month(let grid, let rows):
            return FieldGeometry(size: size, cols: grid.columnCount, rows: rows, maxRadius: 7, offset: 8)
        case .year(let grid):
            return FieldGeometry(size: size, cols: grid.columnCount, rows: grid.rowCount, maxRadius: 2.2)
        }
    }
}

private struct FieldGeometry {
    let dx, dy, radius, offset: CGFloat

    init(size: CGSize, cols: Int, rows: Int, maxRadius: CGFloat, offset: CGFloat = 0) {
        dx = size.width / CGFloat(cols)
        dy = size.height / CGFloat(rows)
        radius = min(maxRadius, min(dx, dy) * 0.34)
        self.offset = offset
    }

    func center(_ col: Int, _ row: Int) -> CGPoint {
        CGPoint(x: (CGFloat(col) + 0.5) * dx + offset, y: (CGFloat(row) + 0.5) * dy)
    }

    func ring(_ coord: PilaGridCoord) -> CGRect {
        let point = center(coord.col, coord.row)
        let r = min(min(dx, dy) * 0.45, radius + 2)
        return CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r)
    }
}

private struct TimeArtwork: View, Equatable {
    let field: TimeField
    @Environment(\.agyTheme) private var theme

    private struct Key: Hashable {
        let geometry: TimeField.Key
        let theme: AGYTheme.CacheKey
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.field.key == rhs.field.key }

    var body: some View {
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: Key(geometry: field.key, theme: theme.cacheKey),
                                     width: proxy.size.width, height: proxy.size.height, draw: draw)
        }
    }

    private func draw(_ context: CGContext, size: CGSize) {
        let geometry = field.geometry(in: size)
        let colors = theme.pila
        let sparse = resolveCGColor(colors.mistGraySparse, isDark: theme.isDark)
        let cobalt = resolveCGColor(colors.ceramicCobalt, isDark: theme.isDark)
        let ink = resolveCGColor(colors.inkPrimary, isDark: theme.isDark)
        let meta = resolveCGColor(colors.readableMetaInk, isDark: theme.isDark)

        // Keep the same ink coverage for all positive values. Only area encodes duration.
        let coverage: CGFloat = colors.isDark ? 1 : 0.72
        func dot(_ col: Int, _ row: Int, intensity: Double, activeInk: CGColor, radius: Double? = nil) {
            let p = geometry.center(col, row)
            let r = radius ?? (intensity > 0 ? geometry.radius * sqrt(intensity) : 0.9)
            context.setFillColor(intensity > 0 ? activeInk : sparse)
            context.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        }

        switch field {
        case .week(let grid):
            let hours = (0..<24).map {
                cgColorWithAlphaScale(resolveCGColor(colors.timeHourInk(hour: $0), isDark: theme.isDark), coverage)
            }
            for cell in grid.cells {
                dot(cell.hour, cell.dayIndex, intensity: cell.normalizedIntensity, activeInk: hours[cell.hour])
            }
        case .month(let grid, let rows):
            let dayInk = cgColorWithAlphaScale(cobalt, coverage)
            for cell in grid.cells where cell.isInMonth && cell.row < rows {
                guard let day = cell.dayOfMonth else { continue }
                let p = geometry.center(cell.col, cell.row)
                drawCGMonoText(in: context, text: String(day), size: 10,
                               weight: cell.isToday ? .semibold : .regular, color: cell.isToday ? ink : meta,
                               at: CGPoint(x: p.x - 17, y: p.y))
                if cell.isToday {
                    context.setFillColor(ink)
                    context.fill(CGRect(x: p.x - 21, y: p.y + 7, width: 8, height: 1))
                }
                dot(cell.col, cell.row, intensity: cell.normalizedIntensity, activeInk: dayInk)
            }
        case .year(let grid):
            let peak = grid.cells.first { $0.normalizedIntensity == 1 }?.dayKey
            let gray = resolveCGColor(colors.yearActiveInk, isDark: theme.isDark)
            for cell in grid.cells where cell.isInYear {
                let active = cell.isToday || cell.dayKey == peak ? cobalt : gray
                dot(cell.col, cell.row, intensity: cell.normalizedIntensity, activeInk: active,
                    radius: cell.dotRadius(maxRadius: geometry.radius))
            }
        }
    }
}

private struct TimeGrid<Target: Equatable>: View {
    let field: TimeField
    let channel: PilaChartHoverChannel<Target>
    let interactive: Bool
    var selection: Target?
    let coordinate: (Target) -> PilaGridCoord?
    let hitTest: (Double, Double) -> Target?
    let onSelect: (Target) -> Void

    var body: some View {
        TimeArtwork(field: field).equatable()
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    GridFocus(channel: channel, selection: selection, coordinate: coordinate,
                              geometry: field.geometry(in: size))
                        .frame(width: size.width, height: size.height)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard interactive else { return }
                            if case .active(let point) = phase {
                                channel.update(target(at: point, size: size))
                            } else {
                                channel.clear()
                            }
                        }
                        .onTapGesture(coordinateSpace: .local) { point in
                            guard interactive, let hit = target(at: point, size: size) else { return }
                            onSelect(hit)
                        }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .onDisappear { channel.clear() }
    }

    private func target(at point: CGPoint, size: CGSize) -> Target? {
        guard size.width > 0, size.height > 0 else { return nil }
        return hitTest(Double(point.x / size.width), Double(point.y / size.height))
    }
}

private struct GridFocus<Target: Equatable>: View {
    @ObservedObject var channel: PilaChartHoverChannel<Target>
    let selection: Target?
    let coordinate: (Target) -> PilaGridCoord?
    let geometry: FieldGeometry
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let point = (channel.target ?? selection).flatMap(coordinate)
        Canvas { context, _ in
            if let point {
                context.stroke(Path(ellipseIn: geometry.ring(point)), with: .color(theme.pila.signalTextBlue), lineWidth: 1)
            }
        }
    }
}

// MARK: - Week

private struct PilaTimeWeekHoverTarget: Equatable {
    let row: Int
    var hour: Int?

    var coordinate: PilaGridCoord? { hour.map { PilaGridCoord(col: $0, row: row) } }
}

private struct WeekPage: View {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    let week: WeekTimeChartData
    let weekGrid: PilaTimeWeekGridLayout
    let hoverChannel: PilaChartHoverChannel<PilaTimeWeekHoverTarget>
    let interactive: Bool
    @State private var dismissed: PilaTimeSelection?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    var gate = PilaMotionGate()

    private var averageNote: String {
        switch week.averageDivisor {
        case .elapsed: return loc("pilaWeekAvgElapsedNote")
        case .valid: return loc("pilaWeekAvgValidNote")
        }
    }

    private var selected: PilaTimeWeekHoverTarget? {
        guard let selection = snapshot.selection,
              let index = week.dayKeys.firstIndex(of: selection.dayKey), week.rows.indices.contains(index) else { return nil }
        return PilaTimeWeekHoverTarget(row: index, hour: selection.hour)
    }

    var body: some View {
        let selection = selected
        let peak = week.rows.max { $0.totalSeconds < $1.totalSeconds }
        let symbols = mondayFirstWeekdaySymbols(loc)
        let expanded = selection != nil && dismissed != snapshot.selection
        TimeCard(pane: .week(rows: weekGrid.dayKeys.count, expanded: expanded), metrics: [
            (loc("timeWeekTotal"), TimeLogic.formatDurationShort(week.weekTotal)),
            (loc("timeDailyAvg"), TimeLogic.formatDurationShort(week.avgTotal)),
            (loc("timeLongest"), TimeLogic.formatDurationShort(week.longestSec))
        ], averageNote: averageNote, showOverlap: snapshot.context.effectiveUsageSources.count >= 2) {
            VStack(spacing: 4) {
                TimeHourAxis().padding(.leading, 38).padding(.trailing, 54)
                HStack(spacing: 4) {
                    dayEdges(symbols: symbols, totals: false)
                    TimeGrid(field: .week(weekGrid), channel: hoverChannel, interactive: interactive,
                             selection: selection, coordinate: \.coordinate, hitTest: { x, y in
                        weekGrid.hitTest(normX: x, normY: y).map { .init(row: $0.dayIndex, hour: $0.hour) }
                    }, onSelect: select)
                    .overlay(alignment: .top) {
                        if let row = week.rows.first(where: \.isToday) {
                            TimeNowOverlay(dayKey: row.dayKey, todayKey: snapshot.todayKey,
                                           snapshotMinute: row.nowMin, tape: false)
                                .frame(height: TimePane.weekRow)
                                .offset(y: CGFloat(row.index) * TimePane.weekRow)
                        }
                    }
                    dayEdges(symbols: symbols, totals: true)
                }
                .frame(height: CGFloat(weekGrid.dayKeys.count) * TimePane.weekRow)
            }
            if let peak {
                WeekReadout(week: week, grid: weekGrid, selection: selection, peak: peak, channel: hoverChannel)
            }
            if expanded, let selection {
                let row = week.rows[selection.row]
                WeekBand(row: row, todayKey: snapshot.todayKey, layout: .build(dayKey: row.dayKey, intervals: row.intervals),
                         selection: selection, channel: hoverChannel, interactive: interactive,
                         collapse: { dismissed = snapshot.selection })
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: gate), value: expanded)
        .onChange(of: snapshot.selection) { _ in dismissed = nil }
        .onChange(of: week.dayKeys) { _ in hoverChannel.clear() }
    }

    private func dayEdges(symbols: [String], totals: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(week.rows, id: \.dayKey) { row in
                let target = PilaTimeWeekHoverTarget(row: row.index)
                let symbol = symbols[row.index]
                let value = TimeLogic.formatDurationShort(row.totalSeconds)
                let label = "\(symbol) \(shortMonthDay(row.dayKey)) · \(value)"
                let pinned = row.dayKey == snapshot.selection?.dayKey
                HStack(spacing: 3) {
                    if totals {
                        monoText(value, 10, weight: pinned ? .semibold : .medium, color: theme.pila.inkPrimary, tabular: true)
                    } else {
                        monoText(symbol.uppercased(), 9.5, weight: pinned || row.isToday ? .semibold : .regular,
                                 color: pinned || row.isToday ? theme.pila.inkPrimary : theme.pila.inkSecondary)
                        if row.isToday { Circle().fill(theme.pila.inkPrimary).frame(width: 3, height: 3) }
                    }
                }
                .frame(width: totals ? 50 : 34, height: TimePane.weekRow, alignment: totals ? .trailing : .leading)
                .modifier(TelemetryStaticSafeActionModifier(
                    isStaticRender: staticRender, cursorToken: "pila-day-\(row.dayKey)-\(totals)", enabled: interactive,
                    helpText: label, a11yLabel: label, isSelected: pinned,
                    onHoverChanged: { inside in
                        guard interactive else { return }
                        if inside { hoverChannel.update(target) }
                        else if hoverChannel.target == target { hoverChannel.clear() }
                    }, onActivate: { select(target) }
                ))
            }
        }
    }

    private func select(_ target: PilaTimeWeekHoverTarget) {
        guard interactive, week.rows.indices.contains(target.row) else { return }
        dismissed = nil
        router.actions.onSelectDay(PilaTimeSelection(dayKey: week.rows[target.row].dayKey, hour: target.hour))
    }
}

private struct WeekReadout: View {
    let week: WeekTimeChartData
    let grid: PilaTimeWeekGridLayout
    let selection: PilaTimeWeekHoverTarget?
    let peak: WeekTimeRowData
    @ObservedObject var channel: PilaChartHoverChannel<PilaTimeWeekHoverTarget>
    @Environment(\.localizer) private var loc

    var body: some View {
        let focus = channel.target ?? selection
        let row = focus.flatMap { week.rows.indices.contains($0.row) ? week.rows[$0.row] : nil } ?? peak
        if let hour = focus?.hour, let cell = grid.cell(dayIndex: row.index, hour: hour) {
            let label = "\(shortMonthDay(cell.dayKey))  \(TimeLogic.formatClock(hour * 3600))"
            TimeReadout(label: label, duration: String(format: loc("pilaHourActiveFmt"), cell.hourActiveMinutes),
                        interval: cell.hourActiveSeconds > 0 ? cell.containingInterval : nil,
                        peak: cell.hourActiveSeconds > 0 && cell.isPeakHour)
        } else {
            TimeReadout(label: TimeDateFormatters.displayDate(row.dayKey, languageCode: loc.language.rawValue),
                        duration: TimeLogic.formatDurationShort(row.totalSeconds),
                        interval: PilaTimeSelection.interval(in: row.intervals),
                        peak: row.totalSeconds > 0 && row.dayKey == peak.dayKey)
        }
    }
}

private struct WeekBand: View {
    let row: WeekTimeRowData
    let todayKey: String
    let layout: PilaDayTimelineLayout
    let selection: PilaTimeWeekHoverTarget
    @ObservedObject var channel: PilaChartHoverChannel<PilaTimeWeekHoverTarget>
    let interactive: Bool
    let collapse: () -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let focus = channel.target ?? selection
        HStack(spacing: 10) {
            monoText(shortMonthDay(row.dayKey), 9.5, weight: .medium, color: theme.pila.inkPrimary)
            DayBand(layout: layout, totalSeconds: row.totalSeconds, todayKey: todayKey, snapshotMinute: row.nowMin,
                    highlightedHour: focus.row == row.index ? focus.hour : nil)
            Button(action: { if interactive { collapse() } }) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                    .foregroundStyle(theme.pila.inkSecondary)
                    .frame(width: 22, height: 22)
                    .background(theme.pila.cardElevated, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("delegationCollapseRunning"))
        }
    }
}

// MARK: - Month

private struct MonthPage: View {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    let monthGrid: PilaTimeMonthGridLayout
    let visibleRowCount: Int
    let hoverChannel: PilaChartHoverChannel<PilaGridCoord>
    let interactive: Bool
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let days = snapshot.timeData?.days ?? [:]
        let keys = monthGrid.cells.compactMap(\.dayKey)
        let average = monthGrid.monthTotalSeconds / max(1, monthGrid.activeDayCount)
        let longest = TimeLogic.longestIntervalSeconds(in: days, dayKeys: keys)
        let peak = monthGrid.cells.filter(\.isInMonth).max { $0.seconds < $1.seconds }
        let today = monthGrid.cells.first { $0.isToday && $0.seconds > 0 }
        let peakTotal = monthGrid.weekTotals.max() ?? 0
        let symbols = mondayFirstWeekdaySymbols(loc)
        TimeCard(pane: .month(rows: visibleRowCount), metrics: [
            (loc("timeMonthTotal"), TimeLogic.formatDurationShort(monthGrid.monthTotalSeconds)),
            (loc("timeDailyAvg"), TimeLogic.formatDurationShort(average)),
            (loc("timeLongest"), TimeLogic.formatDurationShort(longest))
        ], averageNote: loc("pilaMonthAvgActiveNote"), showOverlap: snapshot.context.effectiveUsageSources.count >= 2) {
            VStack(spacing: 5) {
                HStack(spacing: 0) {
                    ForEach(symbols.indices, id: \.self) { index in
                        monoText(symbols[index].uppercased(), 9, color: theme.pila.readableMetaInk)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: TimePane.axis)
                .padding(.trailing, 60)
                HStack(spacing: 8) {
                    TimeGrid(field: .month(monthGrid, rows: visibleRowCount), channel: hoverChannel,
                             interactive: interactive, coordinate: { $0 }, hitTest: hitTest) { coord in
                        guard let cell = monthGrid.cell(col: coord.col, row: coord.row), cell.isInMonth,
                              let key = cell.dayKey, key <= snapshot.todayKey else { return }
                        router.actions.onSelectDay(PilaTimeSelection(dayKey: key))
                    }
                    VStack(spacing: 0) {
                        ForEach(0..<visibleRowCount, id: \.self) { row in
                            let total = monthGrid.weekTotals[row]
                            let isPeak = total > 0 && total == peakTotal
                            monoText(TimeLogic.formatDurationShort(total), 10, weight: isPeak ? .semibold : .medium,
                                     color: isPeak ? theme.pila.signalTextBlue : theme.pila.inkSecondary, tabular: true)
                                .frame(width: 52, height: TimePane.monthRow, alignment: .trailing)
                        }
                    }
                }
                .frame(height: CGFloat(visibleRowCount) * TimePane.monthRow)
            }
            if let fallback = today ?? peak {
                MonthInspection(grid: monthGrid, todayKey: snapshot.todayKey, fallback: fallback, peakKey: peak?.dayKey,
                                timelines: timelines(for: keys, days: days), channel: hoverChannel)
            }
        }
        .onChange(of: monthGrid.month) { _ in hoverChannel.clear() }
        .onChange(of: monthGrid.year) { _ in hoverChannel.clear() }
    }

    private func hitTest(_ x: Double, _ y: Double) -> PilaGridCoord? {
        guard let col = PilaTimeGridLayout.index(x, count: monthGrid.columnCount),
              let row = PilaTimeGridLayout.index(y, count: visibleRowCount),
              monthGrid.cell(col: col, row: row)?.isInMonth == true else { return nil }
        return PilaGridCoord(col: col, row: row)
    }

    // Keep interval sorting out of the pointer path, including on revisits.
    private func timelines(for keys: [String], days: [String: DayTimeUsage]) -> [String: PilaDayTimelineLayout] {
        Dictionary(uniqueKeysWithValues: keys.map { key in
            (key, .build(dayKey: key, intervals: days[key]?.intervals ?? []))
        })
    }
}

private struct MonthInspection: View {
    let grid: PilaTimeMonthGridLayout
    let todayKey: String
    let fallback: PilaTimeMonthCell
    let peakKey: String?
    let timelines: [String: PilaDayTimelineLayout]
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    @Environment(\.localizer) private var loc

    var body: some View {
        let cell = channel.target.flatMap { grid.cell(col: $0.col, row: $0.row) } ?? fallback
        if let key = cell.dayKey, let layout = timelines[key] {
            VStack(spacing: 10) {
                TimeReadout(label: TimeDateFormatters.displayDate(key, languageCode: loc.language.rawValue),
                            duration: TimeLogic.formatDurationShort(cell.seconds), peak: cell.seconds > 0 && key == peakKey)
                DayBand(layout: layout, totalSeconds: cell.seconds, todayKey: todayKey)
            }
        }
    }
}

// MARK: - Year

private struct YearPage: View {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    let yearGrid: PilaTimeYearGridLayout
    let hoverChannel: PilaChartHoverChannel<PilaGridCoord>
    let monthHoverChannel: PilaChartHoverChannel<String>
    let interactive: Bool
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender

    var body: some View {
        let summary = TimeLogic.yearSummary(days: snapshot.yearSecondsByDay ?? totalsFromGrid, year: yearGrid.year)
        let peak = yearGrid.cells.first { $0.normalizedIntensity == 1 }
        VStack(spacing: 8) {
            TimeCard(pane: .year(rows: yearGrid.rowCount), metrics: [
                (loc("timeYearTotal"), TimeLogic.formatDurationShort(summary.totalSeconds)),
                (loc("timeActiveDays"), String(format: loc("daysUnitFmt"), summary.activeDays)),
                (loc("timeStreak"), String(format: loc("daysUnitFmt"), summary.longestStreakDays))
            ], showOverlap: false) {
                calendar
                YearReadout(grid: yearGrid, peak: peak, channel: hoverChannel)
            }
            PilaCard(tone: .warm) {
                VStack(spacing: 8) {
                    monthSelector
                    MonthReadout(columns: yearGrid.monthlyColumns, selection: selectedMonth, channel: monthHoverChannel)
                    if snapshot.context.effectiveUsageSources.count >= 2 { OverlapFooter(tone: .warm) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
        .onChange(of: yearGrid.year) { _ in
            hoverChannel.clear()
            monthHoverChannel.clear()
        }
    }

    private var totalsFromGrid: [String: Int] {
        var days = [String: Int]()
        for cell in yearGrid.cells where cell.isInYear {
            if let key = cell.dayKey { days[key] = cell.seconds }
        }
        return days
    }

    private var monthIndex: [Int: [PilaGridCoord]] {
        var index = [Int: [PilaGridCoord]]()
        for cell in yearGrid.cells where cell.isInYear {
            guard let key = cell.dayKey,
                  let day = AppDate.parseDayKeyComponents(key, minYear: yearGrid.year, maxYear: yearGrid.year) else { continue }
            index[day.month, default: []].append(PilaGridCoord(col: cell.col, row: cell.row))
        }
        return index
    }

    // A selected day may be supplied by a host. The shell's browsing month
    // can belong to a different year and isn't a selection in this grid.
    private var selectedMonth: PilaDailyColumn? {
        guard let selection = snapshot.selection,
              let day = AppDate.parseDayKeyComponents(selection.dayKey, minYear: yearGrid.year, maxYear: yearGrid.year)
        else { return nil }
        let key = AppDate.formatDayKey(year: yearGrid.year, month: day.month, day: 1)
        return yearGrid.monthlyColumns.column(dayKey: key)
    }

    private var calendar: some View {
        let labels = TimeLogic.monthLabelColumns(year: yearGrid.year)
        let symbols = mondayFirstWeekdaySymbols(loc)
        let meta = theme.pila.readableMetaInk
        let index = monthIndex
        return VStack(spacing: 5) {
            GeometryReader { proxy in
                let pitch = proxy.size.width / CGFloat(yearGrid.columnCount)
                ForEach(labels, id: \.month) { label in
                    monoText(shortMonthNames[label.month - 1], 8.5, color: meta)
                        .fixedSize().offset(x: CGFloat(label.col) * pitch)
                }
            }
            .frame(height: TimePane.axis)
            .padding(.leading, 26)
            HStack(spacing: 4) {
                VStack(spacing: 0) {
                    ForEach(0..<yearGrid.rowCount, id: \.self) { row in
                        monoText(row.isMultiple(of: 2) ? symbols[row].uppercased() : "", 8.5, color: meta)
                            .frame(width: 22, height: TimePane.yearRow, alignment: .leading)
                    }
                }
                TimeGrid(field: .year(yearGrid), channel: hoverChannel, interactive: interactive,
                         coordinate: { $0 }, hitTest: { x, y in
                    yearGrid.hitTest(normX: x, normY: y).map { PilaGridCoord(col: $0.col, row: $0.row) }
                }) { point in
                    guard let key = yearGrid.cell(col: point.col, row: point.row)?.dayKey,
                          key <= snapshot.todayKey else { return }
                    router.actions.onSelectDay(PilaTimeSelection(dayKey: key))
                }
                .background {
                    YearMonthHighlightLayer(grid: yearGrid, index: index, selection: selectedMonth,
                                            channel: monthHoverChannel)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: CGFloat(yearGrid.rowCount) * TimePane.yearRow)
        }
    }

    private var monthSelector: some View {
        let layout = yearGrid.monthlyColumns
        let selection = selectedMonth
        return VStack(spacing: 0) {
            GeometryReader { proxy in
                let size = proxy.size
                YearMonthBars(layout: layout).equatable()
                    .overlay {
                        YearBarFocus(layout: layout, selection: selection, channel: monthHoverChannel)
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard interactive else { return }
                        if case .active(let point) = phase {
                            monthHoverChannel.update(month(at: point, size: size)?.dayKey)
                        } else {
                            monthHoverChannel.clear()
                        }
                    }
                    .onTapGesture(coordinateSpace: .local) { point in
                        guard let column = month(at: point, size: size) else { return }
                        router.onSelectMonth(column.dayOfMonth)
                    }
            }
            .frame(height: 86)
            HStack(spacing: 0) {
                ForEach(layout.columns, id: \.dayKey) { column in
                    let name = shortMonthNames[column.dayOfMonth - 1]
                    let enabled = canSelect(column)
                    monoText(name, 9, weight: column.isPeak ? .semibold : .regular,
                             color: column.isPeak ? theme.pila.inkPrimary : theme.pila.readableMetaInk)
                        .frame(maxWidth: .infinity, minHeight: 21)
                        .modifier(TelemetryStaticSafeActionModifier(
                            isStaticRender: staticRender, cursorToken: "pila-month-\(column.dayKey)", enabled: enabled,
                            helpText: name, a11yLabel: name, isSelected: selection?.dayKey == column.dayKey,
                            onHoverChanged: { inside in
                                guard enabled else { return }
                                if inside { monthHoverChannel.update(column.dayKey) }
                                else if monthHoverChannel.target == column.dayKey { monthHoverChannel.clear() }
                            }, onActivate: { if enabled { router.onSelectMonth(column.dayOfMonth) } }
                        ))
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private func canSelect(_ column: PilaDailyColumn) -> Bool {
        // A confirmed zero has a calendar to inspect, just like a positive total.
        interactive && (column.state == .value || column.state == .zero) && column.dayKey <= snapshot.todayKey
    }

    private func month(at point: CGPoint, size: CGSize) -> PilaDailyColumn? {
        let layout = yearGrid.monthlyColumns
        guard size.width > 0, (0...size.height).contains(point.y),
              let column = layout.hitTest(x: point.x / size.width * layout.availableWidth),
              canSelect(column) else { return nil }
        return column
    }
}

private struct YearMonthBars: View, Equatable {
    let layout: PilaDailyColumnLayout
    @Environment(\.agyTheme) private var theme

    private enum Key: Hashable {
        case months(UInt64, AGYTheme.CacheKey)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.layout.geometryDigest == rhs.layout.geometryDigest
    }

    var body: some View {
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: Key.months(layout.geometryDigest, theme.cacheKey),
                                     width: proxy.size.width, height: proxy.size.height) { context, size in
                let colors = theme.pila
                let normal = colors.apertureShutterNormal.opacity(colors.isDark ? 1 : 0.8)
                for column in layout.columns where column.state == .value || column.state == .zero {
                    let ink = column.state == .zero ? colors.mistGrayDense :
                        (column.isPeak ? colors.ceramicCobalt : normal)
                    context.setFillColor(resolveCGColor(ink, isDark: theme.isDark))
                    context.addPath(Self.path(column, layout: layout, size: size))
                    context.fillPath()
                }
            }
        }
    }

    static func path(_ column: PilaDailyColumn, layout: PilaDailyColumnLayout, size: CGSize) -> CGPath {
        let x = (column.hitMinX + column.hitMaxX) / 2 / layout.availableWidth * size.width
        let baseline = size.height - 3
        guard column.heightFraction > 0 else {
            return CGPath(ellipseIn: CGRect(x: x - 1.5, y: baseline - 3, width: 3, height: 3), transform: nil)
        }
        let height = max(0, baseline - 3) * column.heightFraction
        let rect = CGRect(x: x - 3.75, y: baseline - height, width: 7.5, height: height)
        let radius = min(rect.width, rect.height) / 2
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
}

private struct YearBarFocus: View {
    let layout: PilaDailyColumnLayout
    let selection: PilaDailyColumn?
    @ObservedObject var channel: PilaChartHoverChannel<String>
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let column = channel.target.flatMap { layout.column(dayKey: $0) } ?? selection
        Canvas { context, size in
            if let column, column.state == .value || column.state == .zero {
                let path = YearMonthBars.path(column, layout: layout, size: size)
                context.fill(Path(path), with: .color(theme.pila.apertureFocusBlade))
            }
        }
    }
}

private struct YearMonthHighlightLayer: View {
    let grid: PilaTimeYearGridLayout
    let index: [Int: [PilaGridCoord]]
    let selection: PilaDailyColumn?
    @ObservedObject var channel: PilaChartHoverChannel<String>
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let month = channel.target.flatMap { grid.monthlyColumns.column(dayKey: $0) } ?? selection
        if let month, let points = index[month.dayOfMonth] {
            Canvas { context, size in
                let geometry = TimeField.year(grid).geometry(in: size)
                var pads = Path()
                for point in points {
                    let rect = CGRect(x: CGFloat(point.col) * geometry.dx, y: CGFloat(point.row) * geometry.dy,
                                      width: geometry.dx, height: geometry.dy)
                    pads.addRoundedRect(in: rect, cornerSize: CGSize(width: 1.5, height: 1.5))
                }
                context.fill(pads, with: .color(theme.pila.yearMonthHighlight))
            }
        }
    }
}

private struct YearReadout: View {
    let grid: PilaTimeYearGridLayout
    let peak: PilaYearHalftoneCell?
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    @Environment(\.localizer) private var loc

    var body: some View {
        let cell = channel.target.flatMap { grid.cell(col: $0.col, row: $0.row) } ?? peak
        let label = cell?.dayKey.map { TimeDateFormatters.displayDate($0, languageCode: loc.language.rawValue) }
        return TimeReadout(label: label ?? loc("pilaAllZeroPeriod"),
                           duration: TimeLogic.formatDurationShort(cell?.seconds ?? 0), peak: peak != nil && cell?.dayKey == peak?.dayKey)
    }
}

private struct MonthReadout: View {
    let columns: PilaDailyColumnLayout
    let selection: PilaDailyColumn?
    @ObservedObject var channel: PilaChartHoverChannel<String>
    @Environment(\.localizer) private var loc

    var body: some View {
        let column = channel.target.flatMap { columns.column(dayKey: $0) } ?? selection ?? columns.peakColumn
        TimeReadout(label: column.map { shortMonthNames[$0.dayOfMonth - 1] } ?? loc("pilaAllZeroPeriod"),
                    duration: TimeLogic.formatDurationShort(Int(((column?.value ?? 0) * 3600).rounded())),
                    peak: column?.isPeak == true, tone: .warm)
    }
}
