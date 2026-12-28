import SwiftUI

// The chart and readout subscribe in their leaves. Crossing a cell never
// invalidates the page, reprojects telemetry or redraws the cached base.
@MainActor private final class TimeHoverChannels: ObservableObject {
    let week = PilaChartHoverChannel<PilaGridCoord>()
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
    @Environment(\.pilaHoverPreview) private var preview
    @Environment(\.localizer) private var loc
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var panelVisible

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.router === rhs.router && lhs.snapshot == rhs.snapshot
    }

    private var interactive: Bool { panelVisible && !staticRender }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PilaTypeSelector(options: TimeRange.allCases, selection: snapshot.timeRange,
                             onSelect: { if interactive { router.actions.onSelectRange($0) } },
                             label: { $0.label(loc) })
                .padding(.horizontal, 22)
            content
        }
        .padding(.horizontal, 12)
        .allowsHitTesting(interactive)
        .onChange(of: interactive) { if !$0 { hover.clear() } }
        .onChange(of: snapshot.timeRange) { _ in hover.clear() }
        .onChange(of: snapshot.context.effectiveUsageSources) { _ in hover.clear() }
        .onChange(of: snapshot.context.usageFilter) { _ in hover.clear() }
        .onChange(of: snapshot.context.deviceScopeRevision) { _ in hover.clear() }
        .onDisappear { hover.clear() }
    }

    private var weekInspection: PilaChartHoverChannel<PilaGridCoord> {
        guard staticRender, case .week(let point) = preview else { return hover.week }
        let channel = PilaChartHoverChannel<PilaGridCoord>()
        channel.update(point)
        return channel
    }

    // A confirmed zero-filled calendar is still navigable. Retain usable
    // observations across background loads and show any failure in the footer.
    @ViewBuilder private var content: some View {
        switch snapshot.timeRange {
        case .week:
            if let week = snapshot.weekChartData, let grid = snapshot.weekGrid, week.rows.count == 7 {
                WeekPage(snapshot: snapshot, router: router, week: week, grid: grid,
                         channel: weekInspection, interactive: interactive)
            } else { stateCard }
        case .month:
            if let grid = snapshot.monthGrid, let last = grid.cells.last(where: \.isInMonth) {
                MonthPage(snapshot: snapshot, router: router, grid: grid, rows: last.row + 1,
                          channel: hover.month, interactive: interactive)
            } else { stateCard }
        case .year:
            if let grid = snapshot.yearGrid, grid.columnCount > 0 {
                YearPage(snapshot: snapshot, router: router, grid: grid, channel: hover.year,
                         months: hover.columns, interactive: interactive)
            } else { stateCard }
        }
    }

    @ViewBuilder private var stateCard: some View {
        let title = snapshot.timeRange.label(loc)
        if snapshot.isLoading {
            PilaSkeletonCard(title: title, labels: snapshot.timeRange == .year ?
                [loc("timeYearTotal"), loc("timeActiveDays"), loc("timeStreak")] :
                [title, loc("timeDailyAvg"), loc("timeLongest")], faceId: "time-loading")
        } else if snapshot.loadFailed {
            PilaStateCard(state: .network, title: title, description: loc("pilaTimeRetryHint"),
                          candidate: .init(id: "time-load-failure", priority: .p1, semantic: .coral,
                                           faceId: "time-error")) {
                if interactive { router.actions.onRetry() }
            }
        } else {
            PilaStateCard(state: .empty, title: title,
                          description: PilaType.uppercase(loc("pilaAllZeroPeriod"), language: loc.language),
                          faceId: "time-empty")
        }
    }
}

struct PilaTimeFooter: View {
    let partial, estimated, merged, failed: Bool
    let retry: () -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        if partial || estimated || merged || failed {
            VStack(alignment: .leading, spacing: 0) {
                if failed {
                    HStack(spacing: 16) {
                        PilaAlertKey(text: loc("pilaLoadFailed"))
                        PilaLink(title: loc("retry"), action: retry)
                    }
                }
                if partial { note(loc("timePartialSourcesNote"), type: .value) }
                if estimated { note(loc("timeEstimatedNote"), type: .quiet) }
                if merged { note(loc("pilaTimeMerged"), type: .label) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 34)
        }
    }

    private func note(_ text: String, type: PilaType) -> some View {
        type.text(PilaType.uppercase(text, language: loc.language), language: loc.language)
            .foregroundStyle(type == .label ? theme.pila.inkMuted : type == .quiet ? theme.pila.inkQuiet : theme.pila.ink)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: type.lineHeight)
    }
}

// MARK: - Shared register

private func timeDuration(_ seconds: Int) -> String {
    if seconds < 3600 { return seconds > 0 ? "\(max(1, seconds / 60))M" : "0M" }
    return PilaType.uppercase(TimeLogic.formatDurationShort(seconds))
}

private func timeDay(_ key: String, language: AppLanguage) -> String {
    PilaType.uppercase(TimeDateFormatters.displayDate(key, languageCode: language.rawValue), language: language)
}

private func monthNames(_ language: AppLanguage, short: Bool) -> [String] {
    var calendar = AppDate.gregorian
    calendar.locale = Locale(identifier: language.rawValue)
    return short ? calendar.shortStandaloneMonthSymbols : calendar.standaloneMonthSymbols
}

private struct TimeHero<Rows: View>: View {
    let title: String
    let seconds: Int
    var weekLabel: String?
    @ViewBuilder let rows: () -> Rows
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                PilaType.title.text(title, language: loc.language)
                Spacer(minLength: 0)
                if let weekLabel {
                    let key = PilaType.uppercase(loc("timeTab"), language: loc.language)
                    PilaType.label.text("\(key) // \(weekLabel)", language: loc.language)
                        .foregroundStyle(theme.pila.inkMuted)
                        .fixedSize()
                    PilaOrb(candidate: .init(id: "time-week", priority: .p4, semantic: .indigo,
                                             faceId: "time-week-hero"))
                }
            }
            .frame(height: 24)
            .padding(.bottom, 8)
            PilaDotNumerals(String(format: "%.1f", Double(seconds) / 3600), unit: "HR")
                .frame(height: 17)
            VStack(alignment: .leading, spacing: 0) { rows() }
        }
        .foregroundStyle(theme.pila.ink)
    }
}

private struct TimeMetric: View {
    let key, value: String
    var note: String?
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            label(key).frame(width: 104, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                PilaType.value.text(value, language: loc.language).fixedSize().frame(height: 17)
                if let note { label(note) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func label(_ text: String) -> some View {
        PilaType.label.text(PilaType.uppercase(text, language: loc.language), language: loc.language)
            .foregroundStyle(theme.pila.inkMuted)
            .fixedSize().frame(height: 17)
    }
}

// MARK: - Static fields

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

    var dimensions: (cols: Int, rows: Int, columnMajor: Bool) {
        switch self {
        case .week: return (24, 7, false)
        case .month(let grid, let rows): return (grid.columnCount, rows, false)
        case .year(let grid): return (grid.columnCount, grid.rowCount, true)
        }
    }

    func dayKey(_ point: PilaGridCoord) -> String? {
        switch self {
        case .week(let grid): return grid.cell(dayIndex: point.row, hour: point.col)?.dayKey
        case .month(let grid, _): return grid.cell(col: point.col, row: point.row)?.dayKey
        case .year(let grid): return grid.cell(col: point.col, row: point.row)?.dayKey
        }
    }

    func geometry(in size: CGSize) -> FieldGeometry {
        let dx = size.width / CGFloat(dimensions.cols)
        let dy = size.height / CGFloat(dimensions.rows)
        switch self {
        case .week: return FieldGeometry(dx: dx, dy: dy, radius: 3.5)
        case .month: return FieldGeometry(dx: dx, dy: dy, radius: 5, offset: 11)
        case .year: return FieldGeometry(dx: dx, dy: dy, radius: 2.3)
        }
    }
}

private struct FieldGeometry {
    let dx, dy, radius: CGFloat
    var offset: CGFloat = 0

    func center(_ col: Int, _ row: Int) -> CGPoint {
        CGPoint(x: (CGFloat(col) + 0.5) * dx + offset, y: (CGFloat(row) + 0.5) * dy)
    }

    func ring(_ coord: PilaGridCoord) -> CGRect {
        let point = center(coord.col, coord.row)
        let r = min(min(dx, dy) * 0.45, radius + 2)
        return pilaCircle(point.x, point.y, r * 2)
    }
}

private struct TimeArtwork: View, Equatable {
    let field: TimeField
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private struct Key: Hashable {
        let geometry: TimeField.Key
        let theme: AGYTheme.CacheKey
        let language: AppLanguage
        let family: CGMonoFontFamily
        let tracking: CGFloat
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.field.key == rhs.field.key }

    var body: some View {
        let key = Key(geometry: field.key, theme: theme.cacheKey, language: loc.language,
                      family: .geistMono, tracking: PilaType.quiet.tracking)
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: key, width: proxy.size.width, height: proxy.size.height, draw: draw)
        }
    }

    private func draw(_ context: CGContext, size: CGSize) {
        let geometry = field.geometry(in: size)
        let colors = theme.pila
        let gridInk = resolveCGColor(colors.inkWhisper, isDark: theme.isDark)
        let activeInk = resolveCGColor(colors.inkSolid, isDark: theme.isDark)

        func dot(_ p: CGPoint, radius: CGFloat, color: CGColor) {
            context.setFillColor(color)
            context.fillEllipse(in: pilaCircle(p.x, p.y, radius * 2))
        }

        switch field {
        case .week(let grid):
            for cell in grid.cells {
                let p = geometry.center(cell.hour, cell.dayIndex)
                dot(p, radius: 0.8, color: gridInk)
                if cell.hourActiveSeconds > 0 {
                    dot(p, radius: geometry.radius * sqrt(cell.normalizedIntensity), color: activeInk)
                }
            }
        case .month(let grid, let rows):
            let ink = resolveCGColor(colors.ink, isDark: theme.isDark)
            let quiet = resolveCGColor(colors.inkQuiet, isDark: theme.isDark)
            for cell in grid.cells where cell.isInMonth && cell.row < rows {
                guard let day = cell.dayOfMonth else { continue }
                let p = geometry.center(cell.col, cell.row)
                let type: PilaType = cell.isToday ? .emphasis : .quiet
                CachedCGTextLineStore.shared.draw(
                    in: context, text: String(day), size: type.size, weight: type.weight,
                    color: cell.isToday ? ink : quiet, at: CGPoint(x: p.x - 10, y: p.y), anchor: .trailing,
                    tracking: type.tracking, tabular: true, family: .geistMono,
                    language: loc.language, isIncreasedContrast: theme.isIncreasedContrast
                )
                if cell.isToday { dot(CGPoint(x: p.x - 26, y: p.y), radius: 2, color: ink) }
                if cell.seconds > 0 {
                    dot(p, radius: geometry.radius * sqrt(cell.normalizedIntensity), color: activeInk)
                }
            }
        case .year(let grid):
            // Area encodes duration. Distinguish the peak from the rest of
            // the field when the two halftone inks gain extra contrast.
            let dense = resolveCGColor(colors.halftoneDense, isDark: theme.isDark)
            for cell in grid.cells where cell.isInYear {
                let ink = colors.isIncreasedContrast && cell.normalizedIntensity == 1 ? activeInk : dense
                dot(geometry.center(cell.col, cell.row), radius: cell.dotRadius(maxRadius: geometry.radius),
                    color: cell.seconds > 0 ? ink : gridInk)
            }
        }
    }
}

// MARK: - One accessible control per coordinate field

private struct TimeGrid: View {
    let field: TimeField
    let todayKey: String
    let interactive: Bool
    let start: PilaGridCoord
    var selection: PilaGridCoord?
    var selectedRow: Int?
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    let readout: (PilaGridCoord) -> String
    let onSelect: (PilaGridCoord) -> Void
    @FocusState private var focused: Bool
    @Environment(\.agyTheme) private var theme

    private var current: PilaGridCoord { channel.target ?? selection ?? start }

    var body: some View {
        if interactive {
            Button {
                if accepts(current) { onSelect(current) }
            } label: { artwork }
                .buttonStyle(.plain)
                .focused($focused)
                .overlay {
                    GeometryReader { proxy in
                        Color.clear.contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let point) = phase {
                                    channel.update(target(at: point, size: proxy.size))
                                } else { channel.clear() }
                            }
                            .onTapGesture { point in
                                guard let hit = target(at: point, size: proxy.size) else { return }
                                focused = true
                                channel.update(hit)
                                onSelect(hit)
                            }
                    }
                }
                .onMoveCommand { direction in
                    switch direction {
                    case .left: move(.left)
                    case .right: move(.right)
                    case .up: move(.up)
                    case .down: move(.down)
                    default: break
                    }
                }
                .onExitCommand {
                    focused = false
                    channel.clear()
                }
                .onChange(of: focused) { if !$0 { channel.clear() } }
                .onDisappear { channel.clear() }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: readout(current)))
                .accessibilityAction { if accepts(current) { onSelect(current) } }
                .accessibilityAdjustableAction { move($0 == .increment ? .next : .previous) }
        } else {
            artwork.accessibilityHidden(true)
        }
    }

    private var artwork: some View {
        let point = channel.target ?? selection ?? (focused ? start : nil)
        let fade: Bool = {
            if case .month = field { return false } // Keep calendar text at Q contrast.
            return point != nil || selectedRow != nil
        }()
        return TimeArtwork(field: field).equatable()
            .opacity(fade ? 0.35 : 1)
            .overlay {
                if point != nil || selectedRow != nil {
                    Canvas { context, size in
                        let geometry = field.geometry(in: size)
                        if case .week(let grid) = field, let row = point?.row ?? selectedRow {
                            let hours = point.map { $0.col...$0.col } ?? 0...23
                            for hour in hours {
                                guard let cell = grid.cell(dayIndex: row, hour: hour), cell.hourActiveSeconds > 0 else { continue }
                                let center = geometry.center(hour, row)
                                let diameter = geometry.radius * 2 * sqrt(cell.normalizedIntensity)
                                context.fill(Path(ellipseIn: pilaCircle(center.x, center.y, diameter)),
                                             with: .color(theme.pila.inkSolid))
                            }
                        }
                        guard let point else { return }
                        if case .year(let grid) = field, let cell = grid.cell(col: point.col, row: point.row) {
                            let center = geometry.center(point.col, point.row)
                            let d = cell.dotRadius(maxRadius: geometry.radius) * 2
                            context.fill(Path(ellipseIn: pilaCircle(center.x, center.y, d)), with: .color(theme.pila.ink))
                        }
                        context.stroke(Path(ellipseIn: geometry.ring(point)), with: .color(theme.pila.ink), lineWidth: 0.75)
                    }
                }
            }
    }

    private func accepts(_ point: PilaGridCoord) -> Bool {
        guard let key = field.dayKey(point) else { return false }
        return key >= "1970-01-01" && key <= todayKey
    }

    private func target(at point: CGPoint, size: CGSize) -> PilaGridCoord? {
        guard size.width > 0, size.height > 0,
              let col = PilaTimeGridLayout.index(point.x / size.width, count: field.dimensions.cols),
              let row = PilaTimeGridLayout.index(point.y / size.height, count: field.dimensions.rows)
        else { return nil }
        let target = PilaGridCoord(col: col, row: row)
        return accepts(target) ? target : nil
    }

    private func move(_ direction: PilaTimeGridLayout.Move) {
        let grid = field.dimensions
        if let next = PilaTimeGridLayout.moving(current, direction, columns: grid.cols, rows: grid.rows,
                                                columnMajor: grid.columnMajor, accepts: accepts) {
            channel.update(next)
        }
    }
}

// MARK: - Week

private struct WeekPage: View {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    let week: WeekTimeChartData
    let grid: PilaTimeWeekGridLayout
    let channel: PilaChartHoverChannel<PilaGridCoord>
    let interactive: Bool
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme
    var gate = PilaMotionGate()

    private var denominator: String {
        switch week.averageDivisor {
        case .elapsed: return loc("pilaTimeElapsedDays")
        case .valid: return loc("pilaTimeValidDays")
        }
    }

    private var weekLabel: String {
        [week.dayKeys.first, week.dayKeys.last].compactMap { $0?.suffix(5) }
            .joined(separator: "–").replacingOccurrences(of: "-", with: ".")
    }

    private var selectedRow: WeekTimeRowData? {
        week.rows.first { $0.dayKey == snapshot.selection?.dayKey && $0.dayKey <= snapshot.todayKey }
    }

    private var selectedCell: PilaGridCoord? {
        guard let row = selectedRow, let hour = snapshot.selection?.hour, (0..<24).contains(hour) else { return nil }
        return PilaGridCoord(col: hour, row: row.index)
    }

    var body: some View {
        VStack(spacing: 10) {
            PilaTimePlanDuplex(primaryId: "time-week-hero", secondaryId: "time-week-field",
                               primaryKind: .register, secondaryKind: .chart, secondaryTone: .cool,
                               primaryHeight: 174, secondaryHeight: 40 + 17 + 6 + 7 * 24) {
                TimeHero(title: loc("timeWeek"), seconds: week.weekTotal, weekLabel: weekLabel) {
                    TimeMetric(key: loc("timeDailyAvg"), value: timeDuration(week.avgTotal), note: denominator)
                    TimeMetric(key: loc("timeLongest"), value: week.longestSec == 0 && week.weekTotal > 0 ?
                               "—" : timeDuration(week.longestSec))
                    WeekInspection(grid: grid, channel: channel)
                }
            } secondary: {
                // Opening the tape appends a sibling without shifting any row.
                field
            }
            if let row = selectedRow {
                DayTape(row: row, todayKey: snapshot.todayKey,
                        selection: selectedCell.flatMap { grid.cell(dayIndex: $0.row, hour: $0.col) },
                        interactive: interactive, close: router.actions.onClearDay)
                    .transition(.opacity)
            }
        }
        .pilaEscapeEntry(id: "time-selected-day", active: selectedRow != nil && interactive, ownerTrack: "track-b") {
            router.actions.onClearDay()
        }
        .animation(PilaMotion.gated(PilaMotion.surfaceMove, gate: gate), value: selectedRow != nil)
        .onChange(of: week.dayKeys) { _ in channel.clear() }
    }

    private var field: some View {
        let today = week.rows.first(where: \.isToday)
        let initial = selectedRow ?? today ?? week.rows.first { $0.dayKey >= "1970-01-01" } ?? week.rows[0]
        let symbols = mondayFirstWeekdaySymbols(loc)
        return VStack(spacing: 6) {
            TimeHourAxis().padding(.leading, 38).padding(.trailing, 54)
            HStack(spacing: 4) {
                edges(symbols: symbols, totals: false)
                TimeGrid(field: .week(grid), todayKey: snapshot.todayKey, interactive: interactive,
                         start: .init(col: 0, row: initial.index), selection: selectedCell,
                         selectedRow: selectedRow?.index, channel: channel, readout: accessibilityText) { point in
                    router.actions.onSelectDay(.init(dayKey: week.rows[point.row].dayKey, hour: point.col))
                }
                .overlay(alignment: .top) {
                    if let today {
                        TimeNowOverlay(dayKey: today.dayKey, todayKey: snapshot.todayKey,
                                       snapshotMinute: today.nowMin, tape: false)
                            .frame(height: 24).offset(y: CGFloat(today.index) * 24)
                    }
                }
                edges(symbols: symbols, totals: true)
            }
            .frame(height: 7 * 24)
        }
    }

    private func edges(symbols: [String], totals: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(week.rows, id: \.dayKey) { row in
                let day = PilaTimeSelection.fullDay(row.dayKey, today: snapshot.todayKey)
                let label = HStack(spacing: 6) {
                    if totals {
                        PilaType.value.text(timeDuration(row.totalSeconds)).foregroundStyle(theme.pila.ink)
                    } else {
                        if row.isToday { Circle().fill(theme.pila.ink).frame(width: 4, height: 4) }
                        let name = PilaType.uppercase(symbols[row.index], language: loc.language)
                        let ink = weekdayInk(day, isToday: row.isToday)
                        (row.isToday ? PilaType.emphasis : .label).text(name, language: loc.language)
                            .foregroundStyle(ink)
                    }
                }
                .fixedSize()
                .frame(width: totals ? 50 : 34, height: 24, alignment: totals ? .trailing : .leading)
                .contentShape(Rectangle())
                if interactive, let day {
                    if totals {
                        label.onTapGesture { router.actions.onSelectDay(day) }
                    } else {
                        Button { router.actions.onSelectDay(day) } label: { label }
                            .buttonStyle(.plain)
                            .modifier(PilaActionFocus())
                            .accessibilityLabel(Text(verbatim: timeDay(day.dayKey, language: loc.language)
                                + " · " + timeDuration(row.totalSeconds)))
                            .accessibilityAddTraits(day == snapshot.selection ? .isSelected : [])
                    }
                } else { label }
            }
        }
    }

    private func weekdayInk(_ day: PilaTimeSelection?, isToday: Bool) -> Color {
        switch PilaWeekdayInk.resolve(day: day, isToday: isToday, selection: snapshot.selection) {
        case .ink: theme.pila.ink
        case .inkQuiet: theme.pila.inkQuiet
        case .inkMuted: theme.pila.inkMuted
        }
    }

    private func accessibilityText(_ point: PilaGridCoord) -> String {
        guard let cell = grid.cell(dayIndex: point.row, hour: point.col) else { return loc("noData") }
        let date = timeDay(cell.dayKey, language: loc.language)
        let hour = hourText(cell, loc: loc)
        return [date, hour, sessionText(cell.containingInterval, loc: loc)].compactMap { $0 }.joined(separator: " · ")
    }
}

private func hourText(_ cell: PilaTimeHourCell, loc: Localizer) -> String {
    let active = String(format: loc("pilaHourActiveFmt"), cell.hourActiveMinutes)
    return TimeLogic.formatClock(cell.hour * 3600) + " " + PilaType.uppercase(active, language: loc.language)
}

private func sessionText(_ interval: ActiveInterval?, loc: Localizer) -> String? {
    guard let interval else { return nil }
    let clocks = "\(TimeLogic.formatClock(interval.startSec))–\(TimeLogic.formatClock(interval.endSec))"
    return PilaType.uppercase(String(format: loc("pilaSessionSpanFmt"), clocks), language: loc.language)
}

private struct WeekInspection: View {
    let grid: PilaTimeWeekGridLayout
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            if let point = channel.target, let cell = grid.cell(dayIndex: point.row, hour: point.col) {
                PilaType.emphasis.text("\(shortMonthDay(cell.dayKey))  \(hourText(cell, loc: loc))", language: loc.language)
                if let session = sessionText(cell.containingInterval, loc: loc) {
                    PilaType.quiet.text(session, language: loc.language).foregroundStyle(theme.pila.inkQuiet)
                }
            }
        }
        .fixedSize()
        .frame(height: 17)
        .accessibilityHidden(true)
    }
}

// MARK: - Selected day, real activity only

private struct DayTape: View {
    let row: WeekTimeRowData
    let todayKey: String
    let selection: PilaTimeHourCell?
    let interactive: Bool
    let close: () -> Void
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let layout = PilaDayTimelineLayout.build(dayKey: row.dayKey, intervals: row.intervals)
        let interval = selection == nil ? PilaTimeSelection.interval(in: row.intervals) : selection?.containingInterval
        PilaCard(tone: .warm, faceId: "time-day-tape", kind: .register) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    let date = timeDay(row.dayKey, language: loc.language)
                    PilaType.value.text("\(date)  \(timeDuration(row.totalSeconds))", language: loc.language)
                    if let session = sessionText(interval, loc: loc) {
                        PilaType.quiet.text(session, language: loc.language).foregroundStyle(theme.pila.inkQuiet)
                    }
                    Spacer(minLength: 0)
                    closeLink
                }
                .frame(height: 24)
                if row.totalSeconds > 0 && layout.segments.isEmpty {
                    PilaType.quiet.text(PilaType.uppercase(loc("timeEstimatedNote"), language: loc.language),
                                        language: loc.language)
                        .foregroundStyle(theme.pila.inkQuiet)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let selection {
                        PilaType.value.text(hourText(selection, loc: loc), language: loc.language).frame(height: 17)
                    }
                    TapeArtwork(layout: layout).equatable()
                        .frame(height: 18)
                        .padding(.bottom, 17)
                        .overlay {
                            TimeNowOverlay(dayKey: row.dayKey, todayKey: todayKey, snapshotMinute: row.nowMin, tape: true)
                        }
                }
            }
            .foregroundStyle(theme.pila.ink)
        }
    }

    @ViewBuilder private var closeLink: some View {
        let text = "× " + PilaType.uppercase(loc("pilaTimeClose"), language: loc.language)
        let label = PilaType.value.text(text, language: loc.language).fixedSize()
            .frame(minHeight: 24).contentShape(Rectangle())
        if interactive {
            Button(action: close) { label }.buttonStyle(.plain)
        } else { label }
    }
}

private struct TapeArtwork: View, Equatable {
    let layout: PilaDayTimelineLayout
    @Environment(\.agyTheme) private var theme

    private struct Key: Hashable {
        let digest: UInt64
        let theme: AGYTheme.CacheKey
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.layout.geometryDigest == rhs.layout.geometryDigest }

    var body: some View {
        GeometryReader { proxy in
            CachedCGTelemetryArtwork(key: Key(digest: layout.geometryDigest, theme: theme.cacheKey),
                                     width: proxy.size.width, height: proxy.size.height) { context, size in
                context.setFillColor(resolveCGColor(theme.pila.hairline, isDark: theme.isDark))
                context.fill(CGRect(x: 0, y: size.height / 2, width: size.width, height: 0.5))
                context.setFillColor(resolveCGColor(theme.pila.inkSolid, isDark: theme.isDark))
                // Never mask after Now: a repeated civil hour may already have
                // recorded activity beyond the current position on this axis.
                for segment in layout.segments {
                    let mark = segment.tapeMark(width: size.width)
                    let rect = CGRect(x: mark.start, y: size.height / 2 - 3, width: mark.end - mark.start, height: 6)
                    context.addPath(Path(roundedRect: rect, cornerRadius: min(rect.width / 2, 3)).cgPath)
                }
                context.fillPath()
            }
        }
        .accessibilityHidden(true)
    }
}

private enum PilaTimeStaticMinute: EnvironmentKey {
    static let defaultValue: Int? = nil
}

extension EnvironmentValues {
    var pilaTimeStaticMinute: Int? {
        get { self[PilaTimeStaticMinute.self] }
        set { self[PilaTimeStaticMinute.self] = newValue }
    }
}

private struct TimeAxisMetrics {
    let language: AppLanguage
    let increasedContrast: Bool

    func width(_ text: String, type: PilaType) -> CGFloat {
        ceil(CachedCGTextLineStore.shared.measure(
            text, size: type.size, weight: type.weight, tracking: type.tracking,
            tabular: true, family: .geistMono, language: language, isIncreasedContrast: increasedContrast
        ).width)
    }

    var tickWidth: CGFloat { width("00", type: .label) }
    var clockWidth: CGFloat { width("00:00", type: .emphasis) }
}

private struct TimeNowOverlay: View {
    let dayKey: String
    let todayKey: String
    let snapshotMinute: Int
    let tape: Bool
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc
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
                // Preserve the original minute cadence, scoped to the clock leaf.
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
        let minute = staticMinute ?? snapshotMinute
        guard (0..<1440).contains(minute), let day = AppDate.parseDayKeyComponents(todayKey) else { return nil }
        return calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day,
                                                  hour: minute / 60, minute: minute % 60))
    }

    private func marker(at date: Date?, width: CGFloat) -> PilaTimeNowMarkerLayout? {
        guard let date else { return nil }
        let local = calendar
        let today = ScanCalendarIdentity.make(now: date, timeZone: local.timeZone).localDayKey
        let metrics = TimeAxisMetrics(language: loc.language, increasedContrast: theme.isIncreasedContrast)
        return PilaTimeNowMarkerLayout.build(dayKey: dayKey, todayKey: today, now: date, calendar: local,
                                              axisWidth: width, clockWidth: metrics.clockWidth,
                                              tickWidth: metrics.tickWidth)
    }

    private func markings(_ marker: PilaTimeNowMarkerLayout?, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let marker {
                let thickness: CGFloat = tape ? 0.5 : 0.75
                let x = max(0, min(width - thickness, width * marker.fraction - thickness / 2))
                Rectangle().fill(theme.pila.ink)
                    .frame(width: thickness, height: tape ? 18 : 12)
                    .offset(x: x, y: tape ? 0 : 5)
                    .accessibilityHidden(true)
            }
            if tape { TimeHourAxis(marker: marker).offset(y: 18) }
        }
        .frame(width: width, height: tape ? 35 : 22, alignment: .topLeading)
    }
}

private struct TimeHourAxis: View {
    var marker: PilaTimeNowMarkerLayout?
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    var body: some View {
        GeometryReader { proxy in
            let half = TimeAxisMetrics(language: loc.language, increasedContrast: theme.isIncreasedContrast).tickWidth / 2
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                if marker?.hiddenFixedTicks.contains(hour) != true {
                    let x = max(half, min(proxy.size.width - half, proxy.size.width * CGFloat(hour) / 24))
                    PilaType.label.text(String(format: "%02d", hour))
                        .foregroundStyle(theme.pila.inkMuted)
                        .fixedSize().position(x: x, y: 8.5)
                }
            }
            if let marker {
                PilaType.emphasis.text(marker.clockLabel).foregroundStyle(theme.pila.ink)
                    .fixedSize().position(x: proxy.size.width * marker.clampedLabelFraction, y: 8.5)
            }
        }
        .frame(height: 17)
    }
}

// MARK: - Month

private struct MonthPage: View {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    let grid: PilaTimeMonthGridLayout
    let rows: Int
    let channel: PilaChartHoverChannel<PilaGridCoord>
    let interactive: Bool
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let selected = grid.cells.first { $0.isInMonth && $0.dayKey == snapshot.selection?.dayKey }
        let today = grid.cells.first(where: \.isToday)
        let peak = grid.cells.first { $0.normalizedIntensity == 1 }
        let fallback = selected ?? today ?? peak ?? grid.cells.first(where: \.isInMonth)
        let average = grid.monthTotalSeconds / max(1, grid.activeDayCount)
        let longest = TimeLogic.longestIntervalSeconds(in: snapshot.timeData?.days ?? [:],
                                                       dayKeys: grid.cells.compactMap(\.dayKey))
        let title = monthNames(loc.language, short: false)[grid.month - 1]
        PilaTimePlanDuplex(primaryId: "time-month-hero", secondaryId: "time-month-field",
                           primaryKind: .register, secondaryKind: .chart, secondaryTone: .cool,
                           primaryHeight: 182, secondaryHeight: 40 + 17 + 8 + CGFloat(rows) * 26) {
            TimeHero(title: title, seconds: grid.monthTotalSeconds) {
                TimeMetric(key: loc("pilaTimeActiveDayAvg"), value: grid.activeDayCount > 0 ? timeDuration(average) : "—",
                           note: loc("specimenDaysLabel"))
                TimeMetric(key: loc("timeLongest"), value: longest == 0 && grid.monthTotalSeconds > 0 ?
                           "—" : timeDuration(longest))
                MonthInspection(grid: grid, fallback: fallback, channel: channel)
            }
        } secondary: {
            if let fallback {
                calendar(start: .init(col: fallback.col, row: fallback.row))
            }
        }
        .onChange(of: grid.month) { _ in channel.clear() }
        .onChange(of: grid.year) { _ in channel.clear() }
    }

    private func calendar(start: PilaGridCoord) -> some View {
        let symbols = mondayFirstWeekdaySymbols(loc)
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(symbols.indices, id: \.self) { index in
                    PilaType.label.text(PilaType.uppercase(symbols[index], language: loc.language), language: loc.language)
                        .foregroundStyle(theme.pila.inkMuted).fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 17)
            .padding(.trailing, 60)
            HStack(spacing: 8) {
                TimeGrid(field: .month(grid, rows: rows), todayKey: snapshot.todayKey, interactive: interactive,
                         start: start, channel: channel, readout: { point in
                    guard let cell = grid.cell(col: point.col, row: point.row), let key = cell.dayKey else { return loc("noData") }
                    return timeDay(key, language: loc.language) + " · " + timeDuration(cell.seconds)
                }, onSelect: { point in
                    guard let key = grid.cell(col: point.col, row: point.row)?.dayKey else { return }
                    router.actions.onSelectDay(.init(dayKey: key))
                })
                VStack(spacing: 0) {
                    ForEach(0..<rows, id: \.self) { row in
                        PilaType.value.text(timeDuration(grid.weekTotals[row]))
                            .foregroundStyle(theme.pila.ink).fixedSize()
                            .frame(width: 52, height: 26, alignment: .trailing)
                    }
                }
            }
            .frame(height: CGFloat(rows) * 26)
        }
    }
}

private struct MonthInspection: View {
    let grid: PilaTimeMonthGridLayout
    let fallback: PilaTimeMonthCell?
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    @Environment(\.localizer) private var loc

    var body: some View {
        let cell = channel.target.flatMap { grid.cell(col: $0.col, row: $0.row) } ?? fallback
        if let cell, let day = cell.dayKey {
            TimeMetric(key: loc("pilaTimeDay"), value: timeDay(day, language: loc.language) + " · " + timeDuration(cell.seconds))
                .accessibilityHidden(channel.target != nil)
        }
    }
}

// MARK: - Year

private struct YearPage: View {
    let snapshot: PilaTimeRenderSnapshot
    let router: PilaTimeRouter
    let grid: PilaTimeYearGridLayout
    let channel: PilaChartHoverChannel<PilaGridCoord>
    let months: PilaChartHoverChannel<String>
    let interactive: Bool
    @Environment(\.localizer) private var loc
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let summary = TimeLogic.yearSummary(days: snapshot.yearSecondsByDay ?? [:], year: grid.year)
        let peak = grid.cells.first { $0.normalizedIntensity == 1 }
        let selected = grid.cells.first { $0.isInYear && $0.dayKey == snapshot.selection?.dayKey }
        let fallback = selected ?? grid.cells.first(where: \.isToday) ?? peak ?? grid.cells.first(where: \.isInYear)
        let labels = monthNames(loc.language, short: true).map { PilaType.uppercase($0, language: loc.language) }
        let selection = selected?.dayKey.map { String($0.prefix(7)) + "-01" }
        VStack(spacing: 10) {
            PilaTimePlanDuplex(primaryId: "time-year-hero", secondaryId: "time-year-field",
                               primaryKind: .register, secondaryKind: .field, secondaryTone: .cool,
                               primaryHeight: 178, secondaryHeight: 138) {
                TimeHero(title: String(grid.year), seconds: summary.totalSeconds) {
                    TimeMetric(key: loc("timeActiveDays"), value: String(format: loc("daysUnitFmt"), summary.activeDays))
                    TimeMetric(key: loc("timeStreak"), value: String(format: loc("daysUnitFmt"), summary.longestStreakDays))
                    TimeMetric(key: loc("peakTag"), value: peak.map(readout) ?? "—")
                    YearInspection(grid: grid, channel: channel)
                }
            } secondary: {
                if let fallback {
                    calendar(labels: labels, selection: selection, start: .init(col: fallback.col, row: fallback.row))
                }
            }
            PilaCard(tone: .warm, faceId: "time-year-months", kind: .chart) {
                YearMonths(layout: barcode, labels: labels, selectedKey: selection,
                           channel: months, interactive: interactive, onSelect: router.onSelectMonth)
            }
        }
        .onChange(of: grid.year) { _ in
            channel.clear()
            months.clear()
        }
    }

    private var barcode: PilaBarcodeLayout {
        let inputs = grid.monthlyColumns.columns.map { column in
            PilaCalendarBarInput(dayKey: column.dayKey, dayOfMonth: column.dayOfMonth, value: column.value,
                                 isMissing: column.state == .missing, isFuture: column.state == .future,
                                 isToday: column.isToday)
        }
        return PilaBarcodeLayout.build(slots: inputs, availableWidth: 352, mode: .baseline, plotHeight: 48,
                                       fillInternalDayGaps: false)
    }

    private func readout(_ cell: PilaYearHalftoneCell) -> String {
        guard let key = cell.dayKey else { return loc("noData") }
        return timeDay(key, language: loc.language) + " · " + timeDuration(cell.seconds)
    }

    private func calendar(labels: [String], selection: String?, start: PilaGridCoord) -> some View {
        let symbols = mondayFirstWeekdaySymbols(loc)
        let index = Dictionary(grouping: grid.cells.filter(\.isInYear), by: { String(($0.dayKey ?? "").prefix(7)) })
        return VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(labels.indices, id: \.self) { i in
                    PilaType.label.text(labels[i], language: loc.language)
                        .foregroundStyle(theme.pila.inkMuted).fixedSize().frame(maxWidth: .infinity)
                }
            }
            .frame(height: 17)
            .padding(.leading, 28)
            HStack(spacing: 4) {
                VStack(spacing: 0) {
                    ForEach([0, 3, 6], id: \.self) { i in
                        PilaType.label.text(PilaType.uppercase(symbols[i], language: loc.language), language: loc.language)
                            .foregroundStyle(theme.pila.inkMuted).fixedSize()
                            .frame(width: 24, height: 17, alignment: .leading)
                    }
                }
                TimeGrid(field: .year(grid), todayKey: snapshot.todayKey, interactive: interactive, start: start,
                         channel: channel, readout: { point in
                    grid.cell(col: point.col, row: point.row).map(readout) ?? loc("noData")
                }, onSelect: { point in
                    guard let key = grid.cell(col: point.col, row: point.row)?.dayKey else { return }
                    router.actions.onSelectDay(.init(dayKey: key))
                })
                .frame(height: 42)
                .background {
                    YearMonthHighlight(grid: grid, index: index, selectedKey: selection, channel: channel, months: months)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

private struct YearInspection: View {
    let grid: PilaTimeYearGridLayout
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    @Environment(\.localizer) private var loc

    var body: some View {
        Group {
            if let point = channel.target, let cell = grid.cell(col: point.col, row: point.row), let key = cell.dayKey {
                TimeMetric(key: loc("pilaTimeDay"), value: timeDay(key, language: loc.language) + " · " + timeDuration(cell.seconds))
            } else { Color.clear }
        }
        .frame(height: 17)
        .accessibilityHidden(true)
    }
}

private struct YearMonthHighlight: View {
    let grid: PilaTimeYearGridLayout
    let index: [String: [PilaYearHalftoneCell]]
    let selectedKey: String?
    @ObservedObject var channel: PilaChartHoverChannel<PilaGridCoord>
    @ObservedObject var months: PilaChartHoverChannel<String>
    @Environment(\.agyTheme) private var theme

    var body: some View {
        let day = channel.target.flatMap { grid.cell(col: $0.col, row: $0.row)?.dayKey }
        if let key = months.target ?? day ?? selectedKey, let cells = index[String(key.prefix(7))] {
            Canvas { context, size in
                let geometry = TimeField.year(grid).geometry(in: size)
                var pads = Path()
                for cell in cells {
                    let rect = CGRect(x: CGFloat(cell.col) * geometry.dx, y: CGFloat(cell.row) * geometry.dy,
                                      width: geometry.dx, height: geometry.dy)
                    pads.addRect(rect)
                }
                context.fill(pads, with: .color(theme.pila.hoverWash))
            }
        }
    }
}

private struct YearMonths: View {
    let layout: PilaBarcodeLayout
    let labels: [String]
    let selectedKey: String?
    @ObservedObject var channel: PilaChartHoverChannel<String>
    let interactive: Bool
    let onSelect: (Int) -> Void
    @Environment(\.agyTheme) private var theme
    @Environment(\.localizer) private var loc

    private var selected: PilaBarcodeLayout.Slot? {
        (channel.target ?? selectedKey).flatMap { layout.slot(dayKey: $0) }
    }

    var body: some View {
        let active = selected ?? layout.todaySlot ?? layout.peakSlot
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 8) {
                if let active, !active.isPeak {
                    PilaType.emphasis.text(text(active), language: loc.language)
                }
                Spacer(minLength: 0)
                if let peak = layout.peakSlot {
                    PilaBadgeKey(text: loc("peakTag"))
                    PilaType.value.text(text(peak), language: loc.language)
                } else {
                    PilaType.quiet.text(PilaType.uppercase(loc("pilaAllZeroPeriod"), language: loc.language),
                                        language: loc.language)
                        .foregroundStyle(theme.pila.inkQuiet)
                }
            }
            .frame(height: 17)
            VStack(spacing: 0) {
                PilaBarcode(layout: layout, selectedDayKey: selected?.dayKey, onInspect: { slot in
                    if interactive { channel.update(slot?.dayKey) }
                }, onSelect: { slot in
                    if interactive { onSelect(slot.dayOfMonth) }
                }, readout: text)
                HStack(spacing: 0) {
                    ForEach(layout.slots, id: \.dayKey) { slot in
                        if slot.index == 0 || slot.index == layout.slots.count - 1 || slot.isPeak ||
                            slot.isToday || active?.dayKey == slot.dayKey {
                            month(slot, active: active?.dayKey == slot.dayKey)
                        } else {
                            Color.clear.frame(width: layout.slotPitch, height: 24)
                        }
                    }
                }
            }
        }
        .foregroundStyle(theme.pila.ink)
    }

    private func text(_ slot: PilaBarcodeLayout.Slot) -> String {
        labels[slot.index] + " · " + timeDuration(Int((slot.value * 3600).rounded()))
    }

    @ViewBuilder private func month(_ slot: PilaBarcodeLayout.Slot, active: Bool) -> some View {
        let enabled = slot.state != .future && slot.state != .missing
        let color = active ? theme.pila.ink : enabled ? theme.pila.inkQuiet : theme.pila.inkMuted
        let label = (active ? PilaType.emphasis : .quiet).text(labels[slot.index], language: loc.language)
            .foregroundStyle(color).fixedSize()
            .frame(width: layout.slotPitch, height: 24)
            .contentShape(Rectangle())
        if interactive && enabled {
            Button { onSelect(slot.dayOfMonth) } label: { label }
                .buttonStyle(.plain)
                .onHover { inside in
                    if inside { channel.update(slot.dayKey) }
                    else if channel.target == slot.dayKey { channel.clear() }
                }
                .accessibilityLabel(Text(verbatim: text(slot)))
        } else {
            label.disabled(!enabled)
        }
    }
}
