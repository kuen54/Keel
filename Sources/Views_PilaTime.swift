import SwiftUI

struct PilaTimeView: View {
    let input: PilaTimeInput
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible

    private var period: String {
        switch input.timeRange {
        case .week: return input.weekChartData?.weekRangeLabel ?? "—"
        case .month:
            guard (1...12).contains(input.viewingMonth) else { return "—" }
            return "\(input.viewingYear) · \(shortMonthNames[input.viewingMonth - 1])"
        case .year: return String(input.viewingYear)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            // Reset both our inspection and the primitives' private hover targets
            // when a page goes offscreen or changes its calendar/source scope.
            content
                .id(input.effectiveUsageSources)
                .id(staticRender)
                .id(panelVisible)
        }
        .padding(.horizontal, 12)
        .allowsHitTesting(panelVisible && !staticRender)
    }

    @ViewBuilder private var content: some View {
        switch input.timeRange {
        case .week:
            if let week = input.weekChartData, !week.rows.isEmpty {
                WeekPage(input: input, week: week, matrix: TimeMatrix(week: week))
                    .id(week.dayKeys)
            } else { stateCard }
        case .month:
            if let data = input.timeData {
                MonthPage(input: input, data: data, month: MonthProjection(input: input, data: data))
                    .id(period)
            } else { stateCard }
        case .year:
            if let data = input.yearData {
                let secondsByDay = data.days.mapValues(\.totalSeconds)
                let yearField = PilaYearHalftoneField.build(year: input.viewingYear,
                    secondsByDay: secondsByDay, todayKey: input.todayKey)
                YearPage(input: input, yearField: yearField, secondsByDay: secondsByDay)
                    .id(input.viewingYear)
            } else { stateCard }
        }
    }

    @ViewBuilder private var stateCard: some View {
        if input.isLoading {
            PilaSkeletonCard()
        } else if input.loadFailed {
            PilaStateCard(glyph: .flag, title: loc("pilaLoadFailed"), onRetry: input.actions.onRetry)
        } else {
            PilaStateCard(glyph: .directory, title: loc("noData"), description: loc("pilaAllZeroPeriod"))
        }
    }

    private var toolbar: some View {
        let colors = theme.pila
        return HStack(spacing: 4) {
            HStack(spacing: 1) {
                ForEach(TimeRange.allCases, id: \.self) { range in
                    let selected = input.timeRange == range
                    let title = range.label(loc)
                    monoText(title.uppercased(), 9.5, weight: .medium,
                             color: selected ? colors.inkPrimary : colors.readableMetaInk, tracking: 0.5)
                        .frame(width: 54, height: 24)
                        .background(selected ? colors.cardWarm : .clear, in: Capsule())
                        .modifier(TelemetryStaticSafeActionModifier(
                            isStaticRender: staticRender, cursorToken: "pila-time-\(range.rawValue)",
                            enabled: true, helpText: title, a11yLabel: title, isSelected: selected,
                            onHoverChanged: nil, onActivate: { if !selected { input.actions.onSelectRange(range) } }
                        ))
                }
            }
            .padding(2)
            .background(colors.cardElevated, in: Capsule())
            Spacer(minLength: 0)
            step(previous: true, enabled: input.canDecrementRange, action: input.actions.onDecrementRange)
            monoText(period, 10, weight: .medium, color: colors.inkPrimary, tabular: true)
                .lineLimit(1).frame(minWidth: 88)
            step(previous: false, enabled: input.canIncrementRange, action: input.actions.onIncrementRange)
        }
    }

    private func step(previous: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        let label = loc(previous ? "stepperPrevious" : "stepperNext")
        return Image(systemName: previous ? "chevron.left" : "chevron.right")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(enabled ? theme.pila.inkPrimary : theme.pila.readableMetaInk)
            .frame(width: 26, height: 26)
            .background(enabled ? theme.pila.cardElevated : .clear, in: Circle())
            .modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: staticRender, cursorToken: "pila-time-step-\(previous)",
                enabled: enabled, helpText: label, a11yLabel: label, isSelected: false,
                onHoverChanged: nil, onActivate: action
            ))
            .disabled(!enabled)
    }
}

// MARK: - Shared paper, summary and inspection

private struct TimeCards<Chart: View, Rhythm: View>: View {
    let input: PilaTimeInput
    let metrics: [(label: String, value: String)]
    @ViewBuilder let chart: () -> Chart
    @ViewBuilder let rhythm: () -> Rhythm
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private var route: String {
        switch input.timeRange {
        case .week: return "TIME.WEEK // " + (input.weekChartData?.weekRangeLabel ?? "")
        case .month: return String(format: "TIME.MONTH // %04d.%02d", input.viewingYear, input.viewingMonth)
        case .year: return "TIME.YEAR // \(input.viewingYear)"
        }
    }

    var body: some View {
        let colors = theme.pila
        VStack(spacing: 8) {
            PilaCard(tone: .cool) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        title(input.timeRange == .year ? "Field" : "Chrono")
                        monoText(route, 8.5, weight: .medium, color: colors.readableMetaInk, tracking: 0.8)
                        Spacer(minLength: 0)
                        PilaGlowDot(color: colors.glowIndigo, size: 14)
                    }
                    HStack(spacing: 8) {
                        ForEach(metrics.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 2) {
                                monoText(metrics[index].label.uppercased(), 8.5, color: colors.readableMetaInk, tracking: 0.5)
                                Text(metrics[index].value)
                                    .font(.system(size: 18, weight: .medium).monospacedDigit())
                                    .foregroundStyle(colors.inkPrimary)
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    chart()
                }
                .padding(14)
            }
            PilaCard(tone: .warm) {
                VStack(alignment: .leading, spacing: 8) {
                    title("Rhythm")
                    rhythm()
                    if input.effectiveUsageSources.count >= 2 {
                        Rectangle().fill(colors.hairlineWarm).frame(height: 0.75)
                        monoText(loc("timeOverlapMergedNote"), 8.5, color: colors.readableMetaInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 17, weight: .medium))
            .tracking(-0.3).foregroundStyle(theme.pila.inkPrimary)
    }
}

private struct TimeReadout: View {
    let label: String
    let seconds: Int
    var interval: ActiveInterval?
    var peak = false
    var tone: PilaCardTone = .cool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        let colors = theme.pila
        HStack(spacing: 10) {
            monoText(label, 9.5, weight: .medium, color: colors.inkSecondary)
            if let interval {
                let clocks = "\(TimeLogic.formatClock(interval.startSec))–\(TimeLogic.formatClock(interval.endSec))"
                monoText(clocks, 10, weight: .medium, color: colors.inkPrimary, tabular: true)
            }
            Spacer(minLength: 0)
            if peak { PilaOvalBadge(text: loc("peakTag"), tone: tone) }
            monoText(TimeLogic.formatDurationShort(seconds), 10, weight: .medium, color: colors.inkPrimary, tabular: true)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(colors.cardElevated, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

private struct RhythmRow: View {
    let index: Int
    let label: String
    let seconds, maximum: Int
    var activeDays: Int?
    var today = false
    var focused = false
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        let colors = theme.pila
        HStack(spacing: 8) {
            monoText(String(format: "%02d", index + 1), 9, color: colors.readableMetaInk)
            monoText(label, 9.5, weight: .medium, color: focused || today ? colors.inkPrimary : colors.inkSecondary)
                .frame(width: activeDays == nil ? 30 : 80, alignment: .leading)
            if let activeDays {
                monoText(String(format: loc("daysUnitFmt"), activeDays), 9, color: colors.readableMetaInk)
                    .frame(width: 32)
            } else {
                Circle().fill(today ? colors.glowIndigo : .clear).frame(width: 3, height: 3)
            }
            GeometryReader { proxy in
                Capsule().fill(colors.hairlineWarm)
                    .overlay(alignment: .leading) {
                        Capsule().fill(focused ? colors.inkPrimary : colors.barcodeFill)
                            .frame(width: proxy.size.width * CGFloat(seconds) / CGFloat(max(1, maximum)))
                    }
            }
            .frame(height: 3)
            peakSlot
            monoText(TimeLogic.formatDurationShort(seconds), 10, weight: .medium, color: colors.inkPrimary, tabular: true)
                .frame(width: 50, alignment: .trailing)
        }
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 21)
        .background(focused ? colors.cardElevated : .clear, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var peakSlot: some View {
        ZStack {
            if seconds > 0 && seconds == maximum { PilaOvalBadge(text: loc("peakTag")) }
        }
        .frame(width: 40)
    }
}

// MARK: - Hour and day matrices

/// Only the projected calendar is part of the artwork key. Pointer movement
/// updates a separate ring and never changes the rasterized dots or numerals.
private struct TimeMatrix {
    typealias Cell = PilaCalendarField.Cell
    let grid: PilaCalendarField
    let peakIntensity: Double

    init(grid: PilaCalendarField) {
        self.grid = grid
        peakIntensity = grid.cells.map(\.intensity).max() ?? 0
    }

    init(week: WeekTimeChartData) {
        var cells = [Cell]()
        for row in week.rows {
            for hour in 0..<24 {
                let seconds = row.intervals.reduce(0) { $0 + Self.overlap($1, hour: hour) }
                cells.append(Cell(col: hour, row: row.index, dayKey: row.dayKey,
                                  intensity: Double(min(3600, seconds)) / 3600,
                                  isToday: row.isToday && hour == row.nowMin / 60))
            }
        }
        self.init(grid: PilaCalendarField(columns: 24, rows: week.rows.count, cells: cells))
    }

    private static func overlap(_ interval: ActiveInterval, hour: Int) -> Int {
        max(0, min(interval.endSec, (hour + 1) * 3600) - max(interval.startSec, hour * 3600))
    }

    // Prefer the largest intersection. Equal intersections (including empty
    // hours) fall back to the longer full interval, preserving its exact ends.
    static func interval(in intervals: [ActiveInterval], hour: Int? = nil) -> ActiveInterval? {
        intervals.max { lhs, rhs in
            if let hour {
                let a = overlap(lhs, hour: hour), b = overlap(rhs, hour: hour)
                if a != b { return a < b }
            }
            return lhs.durationSeconds < rhs.durationSeconds
        }
    }
}

private struct MatrixView: View {
    let grid: PilaCalendarField
    let focus: PilaGridCoord?
    let onHover: (TimeMatrix.Cell?) -> Void
    let onSelect: (TimeMatrix.Cell) -> Void
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender

    private struct Artwork: Hashable {
        let grid: PilaCalendarField
        let theme: AGYTheme.CacheKey
    }

    private var monthly: Bool { grid.columns == 7 }

    private func dotCenter(_ col: Int, _ row: Int, size: CGSize) -> CGPoint {
        let center = grid.center(col: col, row: row, size: size)
        return CGPoint(x: center.x + (monthly ? 8 : 0), y: center.y)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let key = Artwork(grid: grid, theme: theme.cacheKey)
            CachedCGTelemetryArtwork(key: key, width: size.width, height: size.height, draw: draw)
                .overlay {
                    if !staticRender, let focus {
                        let diameter = min(grid.pitch(in: size), monthly ? 19 : 13)
                        Circle().strokeBorder(theme.pila.inkPrimary, lineWidth: 1)
                            .frame(width: diameter, height: diameter)
                            .position(dotCenter(focus.col, focus.row, size: size))
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    guard !staticRender else { return }
                    if case .active(let point) = phase {
                        onHover(grid.cell(at: point, size: size))
                    } else {
                        onHover(nil)
                    }
                }
                .onTapGesture(coordinateSpace: .local) { point in
                    guard !staticRender, let cell = grid.cell(at: point, size: size) else { return }
                    onSelect(cell)
                }
                .allowsHitTesting(!staticRender)
        }
    }

    private func draw(_ context: CGContext, size: CGSize) {
        let colors = theme.pila
        let sparse = resolveCGColor(colors.halftoneSparse, isDark: theme.isDark)
        let dense = resolveCGColor(colors.halftoneDense, isDark: theme.isDark)
        let ink = resolveCGColor(colors.inkPrimary, isDark: theme.isDark)
        let meta = resolveCGColor(colors.readableMetaInk, isDark: theme.isDark)
        let indigo = resolveCGColor(colors.glowIndigo, isDark: theme.isDark)
        let maxRadius = min(grid.pitch(in: size) * 0.38, monthly ? 7 : 5)
        for cell in grid.cells {
            let p = dotCenter(cell.col, cell.row, size: size)
            let radius = 1 + (maxRadius - 1) * sqrt(cell.intensity)
            context.setFillColor(cell.intensity > 0 ? (cell.intensity == 1 ? ink : dense) : sparse)
            context.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius))
            if monthly {
                drawCGMonoText(in: context, text: String(cell.dayKey.suffix(2)), size: 9,
                               weight: cell.isToday ? .semibold : .regular, color: cell.isToday ? ink : meta,
                               at: CGPoint(x: p.x - 18, y: p.y))
            }
            if cell.isToday {
                context.setFillColor(indigo)
                context.fillEllipse(in: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3))
            }
        }
    }
}

// MARK: - Week

private struct WeekPage: View {
    let input: PilaTimeInput
    let week: WeekTimeChartData
    let matrix: TimeMatrix
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @Environment(\.telemetryStaticRender) private var staticRender

    private struct Selection: Equatable {
        let row: Int
        var hour: Int?
        var coordinate: PilaGridCoord? { hour.map { PilaGridCoord(col: $0, row: row) } }
    }

    @State private var hover: Selection?
    @State private var pin: Selection?
    private var focus: Selection? { hover ?? pin }

    var body: some View {
        let symbols = mondayFirstWeekdaySymbols(loc)
        let peakDay = week.rows.max { $0.totalSeconds < $1.totalSeconds }
        TimeCards(input: input, metrics: [
            (loc("timeWeekTotal"), TimeLogic.formatDurationShort(week.weekTotal)),
            (loc("timeDailyAvg"), TimeLogic.formatDurationShort(week.avgTotal)),
            (loc("timeLongest"), TimeLogic.formatDurationShort(week.longestSec))
        ]) {
            VStack(spacing: 5) {
                hourAxis.padding(.leading, 49)
                HStack(spacing: 4) {
                    VStack(spacing: 0) {
                        ForEach(week.rows, id: \.dayKey) { row in
                            rowLabel(row, symbol: symbols[row.index])
                        }
                    }
                    MatrixView(grid: matrix.grid, focus: focus?.coordinate) { cell in
                        let next = cell.map { Selection(row: $0.row, hour: $0.col) }
                        if hover != next { hover = next }
                    } onSelect: { cell in
                        pin = Selection(row: cell.row, hour: cell.col)
                        input.actions.onSelectDay(cell.dayKey)
                    }
                }
                .frame(height: CGFloat(week.rows.count) * 17)
                if let row = week.rows.first(where: { $0.index == focus?.row }) ?? peakDay {
                    inspection(row, symbol: symbols[row.index])
                }
            }
        } rhythm: {
            VStack(spacing: 0) {
                ForEach(week.rows, id: \.dayKey) { row in
                    dayRow(row, symbol: symbols[row.index], maximum: peakDay?.totalSeconds ?? 0)
                }
            }
        }
        .onDisappear { hover = nil }
    }

    private var hourAxis: some View {
        GeometryReader { proxy in
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                monoText(String(format: "%02d", hour), 8.5, color: theme.pila.readableMetaInk)
                    .position(x: max(5, min(proxy.size.width - 5, proxy.size.width * CGFloat(hour) / 24)), y: 5)
            }
        }
        .frame(height: 10)
    }

    private func rowLabel(_ row: WeekTimeRowData, symbol: String) -> some View {
        let highlighted = row.isToday || focus?.row == row.index
        let label = String(format: "%02d ", row.index + 1) + symbol.uppercased()
        return HStack(spacing: 3) {
            monoText(label, 8.5, weight: highlighted ? .semibold : .regular,
                     color: highlighted ? theme.pila.inkPrimary : theme.pila.readableMetaInk)
            if row.isToday { Circle().fill(theme.pila.glowIndigo).frame(width: 3, height: 3) }
        }
        .frame(width: 45, height: 17, alignment: .leading)
    }

    private func inspection(_ row: WeekTimeRowData, symbol: String) -> some View {
        let interval = TimeMatrix.interval(in: row.intervals, hour: focus?.hour)
        let peakInterval = week.longestSec > 0 && interval?.durationSeconds == week.longestSec
        let peakHour = matrix.peakIntensity > 0 && matrix.grid.cells.contains {
            $0.row == row.index && $0.col == focus?.hour && $0.intensity == matrix.peakIntensity
        }
        return TimeReadout(label: "\(symbol.uppercased()) · \(shortMonthDay(row.dayKey))",
                           seconds: interval?.durationSeconds ?? row.totalSeconds,
                           interval: interval, peak: peakInterval || peakHour)
    }

    private func dayRow(_ row: WeekTimeRowData, symbol: String, maximum: Int) -> some View {
        let selection = Selection(row: row.index)
        let label = "\(symbol) \(shortMonthDay(row.dayKey)) · \(TimeLogic.formatDurationShort(row.totalSeconds))"
        return RhythmRow(index: row.index, label: symbol.uppercased(), seconds: row.totalSeconds,
                         maximum: maximum, today: row.isToday, focused: focus?.row == row.index)
            .modifier(TelemetryStaticSafeActionModifier(
                isStaticRender: staticRender, cursorToken: "pila-day-\(row.dayKey)", enabled: true,
                helpText: label, a11yLabel: label, isSelected: pin?.row == row.index,
                onHoverChanged: { inside in
                    if inside { hover = selection }
                    else if hover == selection { hover = nil }
                }, onActivate: {
                    pin = selection
                    input.actions.onSelectDay(row.dayKey)
                }
            ))
    }
}

// MARK: - Month

private struct MonthProjection {
    struct Week {
        let label: String
        let total, activeDays: Int
    }

    let grid: PilaCalendarField
    let weeks: [Week]
    let total, average, longest: Int
    let peakDay: String?

    init(input: PilaTimeInput, data: TimeData) {
        let monthPrefix = String(format: "%04d-%02d-", input.viewingYear, input.viewingMonth)
        let rows = TimeLogic.weeksOfMonth(year: input.viewingYear, month: input.viewingMonth)
            .map(TimeLogic.weekDayKeys)
        let days = data.days
        let keys = rows.flatMap { $0 }.filter { $0.hasPrefix(monthPrefix) }
        let peak = keys.max { (days[$0]?.totalSeconds ?? 0) < (days[$1]?.totalSeconds ?? 0) }
        let maximum = peak.flatMap { days[$0]?.totalSeconds } ?? 0
        peakDay = maximum > 0 ? peak : nil
        total = TimeLogic.totalSeconds(in: days, dayKeys: keys)
        longest = TimeLogic.longestIntervalSeconds(in: days, dayKeys: keys)

        var cells = [TimeMatrix.Cell]()
        var breakdown = [Week]()
        for (row, week) in rows.enumerated() {
            let inMonth = week.filter { $0.hasPrefix(monthPrefix) }
            guard let first = inMonth.first, let last = inMonth.last else { continue }
            let label = "\(shortMonthDay(first))–\(shortMonthDay(last))"
            breakdown.append(Week(label: label, total: TimeLogic.totalSeconds(in: days, dayKeys: inMonth),
                                  activeDays: inMonth.filter { (days[$0]?.totalSeconds ?? 0) > 0 }.count))
            // Preserve the original weekday offsets, leaving padding absent
            // from both drawing and hit testing even if adjacent data exists.
            for (col, key) in week.enumerated() where key.hasPrefix(monthPrefix) {
                let seconds = max(0, days[key]?.totalSeconds ?? 0)
                cells.append(.init(col: col, row: row, dayKey: key,
                                   intensity: Double(seconds) / Double(max(1, maximum)),
                                   isToday: key == input.todayKey))
            }
        }
        weeks = breakdown
        average = total / max(1, breakdown.reduce(0) { $0 + $1.activeDays })
        grid = PilaCalendarField(columns: 7, rows: rows.count, cells: cells)
    }
}

private struct MonthPage: View {
    let input: PilaTimeInput
    let data: TimeData
    let month: MonthProjection
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    @State private var hoveredDay: String?

    var body: some View {
        let symbols = mondayFirstWeekdaySymbols(loc)
        let selected = month.grid.cells.first { $0.dayKey == hoveredDay }
        let peakWeek = month.weeks.map(\.total).max() ?? 0
        TimeCards(input: input, metrics: [
            (loc("timeMonthTotal"), TimeLogic.formatDurationShort(month.total)),
            (loc("timeDailyAvg"), TimeLogic.formatDurationShort(month.average)),
            (loc("timeLongest"), TimeLogic.formatDurationShort(month.longest))
        ]) {
            VStack(spacing: 5) {
                HStack(spacing: 0) {
                    ForEach(symbols.indices, id: \.self) { i in
                        monoText(symbols[i].uppercased(), 8.5, color: theme.pila.readableMetaInk, tracking: 0.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                MatrixView(grid: month.grid, focus: selected.map { PilaGridCoord(col: $0.col, row: $0.row) }) { cell in
                    if hoveredDay != cell?.dayKey { hoveredDay = cell?.dayKey }
                } onSelect: { cell in
                    input.actions.onSelectDay(cell.dayKey)
                }
                .frame(height: CGFloat(month.grid.rows) * 23)
                let key = hoveredDay ?? month.peakDay
                let day = key.flatMap { data.days[$0] }
                TimeReadout(label: key.map { TimeDateFormatters.displayDate($0, languageCode: loc.language.rawValue) }
                                ?? loc("pilaAllZeroPeriod"),
                            seconds: day?.totalSeconds ?? 0,
                            interval: TimeMatrix.interval(in: day?.intervals ?? []),
                            peak: key != nil && key == month.peakDay)
            }
        } rhythm: {
            VStack(spacing: 0) {
                ForEach(month.weeks.indices, id: \.self) { index in
                    let week = month.weeks[index]
                    RhythmRow(index: index, label: week.label, seconds: week.total, maximum: peakWeek,
                              activeDays: week.activeDays, focused: selected?.row == index)
                }
            }
        }
        .onDisappear { hoveredDay = nil }
    }
}

// MARK: - Year

private struct YearPage: View {
    let input: PilaTimeInput
    let yearField: PilaYearHalftoneField
    let secondsByDay: [String: Int]
    @Environment(\.localizer) private var loc

    var body: some View {
        let summary = TimeLogic.yearSummary(days: secondsByDay, year: input.viewingYear)
        let labels = TimeLogic.monthLabelColumns(year: input.viewingYear)
        TimeCards(input: input, metrics: [
            (loc("timeYearTotal"), TimeLogic.formatDurationShort(summary.totalSeconds)),
            (loc("timeActiveDays"), String(format: loc("daysUnitFmt"), summary.activeDays)),
            (loc("timeStreak"), String(format: loc("daysUnitFmt"), summary.longestStreakDays))
        ]) {
            YearChart(yearField: yearField, labels: labels, secondsByDay: secondsByDay,
                      onSelect: input.actions.onSelectDay)
        } rhythm: {
            MonthBarcode(slots: Self.monthSlots(field: yearField, todayKey: input.todayKey),
                         onSelect: input.actions.onSelectDay)
        }
    }

    // The path already resolves the earliest maximum in each active month.
    // Use that day as the slot's identity so readout and click agree even on ties.
    static func monthSlots(field: PilaYearHalftoneField, todayKey: String) -> [PilaCalendarBarInput] {
        var totals = [Int](repeating: 0, count: 12)
        for cell in field.cells where cell.isInYear && cell.seconds > 0 {
            guard let key = cell.dayKey,
                  let date = AppDate.parseDayKeyComponents(key, minYear: field.year, maxYear: field.year) else { continue }
            totals[date.month - 1] += cell.seconds
        }
        return (1...12).map { month in
            let first = AppDate.formatDayKey(year: field.year, month: month, day: 1)
            let prefix = first.prefix(7)
            let target = field.peakPathDayKeys.first { $0.hasPrefix(prefix) } ?? first
            return PilaCalendarBarInput(dayKey: target, dayOfMonth: month, value: Double(totals[month - 1]),
                                        isFuture: first > todayKey, isToday: todayKey.hasPrefix(prefix))
        }
    }
}

private struct YearChart: View {
    let yearField: PilaYearHalftoneField
    let labels: [(month: Int, col: Int)]
    let secondsByDay: [String: Int]
    let onSelect: (String) -> Void
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @State private var hoveredDay: String?

    var body: some View {
        let meta = theme.pila.readableMetaInk
        let peak = yearField.peakPathDayKeys.max { (secondsByDay[$0] ?? 0) < (secondsByDay[$1] ?? 0) }
        let key = hoveredDay ?? peak
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let pitch = proxy.size.width / CGFloat(max(1, yearField.columnCount))
                ForEach(labels, id: \.month) { label in
                    monoText(shortMonthNames[label.month - 1], 8.5, color: meta)
                        .fixedSize().offset(x: CGFloat(label.col) * pitch)
                }
            }
            .frame(height: 10)
            .padding(.leading, 14)
            HStack(spacing: 4) {
                VStack(spacing: 0) {
                    ForEach(0..<yearField.rowCount, id: \.self) { row in
                        monoText([0: "M", 2: "W", 4: "F"][row] ?? "", 8.5, color: meta)
                            .frame(width: 10, height: 14)
                    }
                }
                PilaHalftoneFieldView(field: .calendar(PilaCalendarField(year: yearField)), cornerRadius: 0,
                                       onHoverDay: { hoveredDay = $0 }, onSelectDay: onSelect)
            }
            .frame(height: CGFloat(yearField.rowCount) * 14)
            TimeReadout(label: key.map { TimeDateFormatters.displayDate($0, languageCode: loc.language.rawValue) }
                            ?? loc("pilaAllZeroPeriod"),
                        seconds: key.flatMap { secondsByDay[$0] } ?? 0,
                        peak: key.map(yearField.peakPathDayKeys.contains) ?? false)
        }
        .onDisappear { hoveredDay = nil }
    }
}

private struct MonthBarcode: View {
    let slots: [PilaCalendarBarInput]
    let onSelect: (String) -> Void
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
    @State private var hoveredMonth: String?

    var body: some View {
        GeometryReader { proxy in
            let bars = PilaBarcodeLayout.build(slots: slots, availableWidth: proxy.size.width)
            let selected = bars.first { $0.dayKey == hoveredMonth } ?? bars.first(where: \.isPeak)
            VStack(spacing: 7) {
                PilaPillBarcodeView(bars: bars, onHoverDay: { hoveredMonth = $0 }, onSelectDay: onSelect)
                    .frame(height: 34)
                HStack(spacing: 0) {
                    ForEach(bars, id: \.dayOfMonth) { bar in
                        monoText(shortMonthNames[bar.dayOfMonth - 1], 8.5,
                                 weight: bar.isPeak ? .bold : .regular, color: theme.pila.readableMetaInk)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 12)
                if let selected {
                    let slot = slots[selected.dayOfMonth - 1]
                    TimeReadout(label: shortMonthNames[selected.dayOfMonth - 1], seconds: Int(slot.value),
                                peak: selected.isPeak, tone: .warm)
                } else {
                    TimeReadout(label: loc("pilaAllZeroPeriod"), seconds: 0, tone: .warm)
                }
            }
        }
        .frame(height: 86)
        .onDisappear { hoveredMonth = nil }
    }
}
