import Foundation

extension PilaWeekdayInk {
    func onHover(_ hovered: Bool) -> Self {
        hovered && self == .inkQuiet ? .ink : self
    }
}

// MARK: - Week inspection

struct TimeInteractionScope: Hashable, Sendable {
    let usageFilter: UsageSourceFilter
    let effectiveSourcesMask: Int
    let deviceScopeRevision: UInt64
}

struct PilaTimeScope: Equatable, Sendable {
    let interaction: TimeInteractionScope
    let visualMode: TelemetryVisualMode
}

typealias PilaTimeInspection = ChartInspectionState<PilaTimeScope, PilaTimeSelection>

extension ChartInspectionState where Scope == PilaTimeScope, Target == PilaTimeSelection {
    // SwiftUI evaluates the new body before delivering scope changes.
    func selection(in current: PilaTimeScope, week: [String]) -> PilaTimeSelection? {
        guard current == scope, current.visualMode == .pila else { return nil }
        return target?.inWeek(week)
    }
}

struct PilaTimeSelection: Equatable, Sendable {
    let dayKey: String
    var hour: Int?

    func weekIndex(in weeks: [Date]) -> Int? {
        weeks.firstIndex { TimeLogic.weekDayKeys(monday: $0).contains(dayKey) }
    }

    func inWeek(_ keys: [String]) -> Self? {
        keys.contains(dayKey) ? self : nil
    }

    static func overlap(_ interval: ActiveInterval, hour: Int) -> Int {
        guard (0..<24).contains(hour) else { return 0 }
        let start = max(interval.startSec, hour * 3600)
        let end = min(interval.endSec, (hour + 1) * 3600)
        return end > start ? end - start : 0
    }

    static func activeSeconds(in intervals: [ActiveInterval], hour: Int) -> Int {
        intervals.reduce(0) { min(3600, $0 + overlap($1, hour: hour)) }
    }

    static func activeMinutes(_ seconds: Int) -> Int {
        seconds > 0 ? min(60, max(1, Int((Double(seconds) / 60).rounded()))) : 0
    }

    static func interval(in intervals: [ActiveInterval], hour: Int? = nil) -> ActiveInterval? {
        guard let hour else { return intervals.max { $0.durationSeconds < $1.durationSeconds } }
        // Only positive intersections compete. Full duration breaks ties within the cell.
        var best: ActiveInterval?
        var maximum = 0
        for interval in intervals {
            let seconds = overlap(interval, hour: hour)
            guard seconds > 0 else { continue }
            if seconds > maximum || (seconds == maximum && interval.durationSeconds > (best?.durationSeconds ?? 0)) {
                best = interval
                maximum = seconds
            }
        }
        return best
    }

    struct Readout: Equatable, Sendable {
        let interval: ActiveInterval?
        let seconds: Int
        let isPeak: Bool
        var hourMinutes: Int?
        var duration: String {
            if let hourMinutes { return "\(hourMinutes)m" }
            return seconds == 0 ? "0m" : TimeLogic.formatDurationShort(seconds)
        }
    }

    func readout(intervals: [ActiveInterval], dayTotal: Int, weekLongest: Int, peakHour: Bool) -> Readout {
        let interval = Self.interval(in: intervals, hour: hour)
        if let hour {
            let sum = Self.activeSeconds(in: intervals, hour: hour)
            return Readout(interval: interval, seconds: sum, isPeak: sum > 0 && peakHour,
                           hourMinutes: Self.activeMinutes(sum))
        }
        let seconds = interval?.durationSeconds ?? dayTotal
        let peak = interval != nil && seconds > 0 && seconds == weekLongest
        return Readout(interval: interval, seconds: seconds, isPeak: peak)
    }
}

// MARK: - Monday-first year grid

public struct PilaYearHalftoneCell: Hashable, Sendable {
    func dotRadius(maxRadius: Double) -> Double {
        guard seconds > 0 else { return 0.6 }
        return 1 + max(0, maxRadius - 1) * sqrt(normalizedIntensity)
    }

    public let col, row: Int
    public let dayKey: String?
    public let isInYear: Bool
    public let seconds: Int
    public let normalizedIntensity: Double
    public let isPeakNode, isToday: Bool
}

public struct PilaYearHalftoneField: Hashable, Sendable {
    public let year, columnCount: Int
    public let rowCount = 7
    public let cells: [PilaYearHalftoneCell]
    public let peakPathDayKeys: [String]
    public let peakPathPoints: [PilaGridCoord]

    public static func build(year: Int, secondsByDay: [String: Int], todayKey: String? = nil) -> Self {
        let last = AppDate.formatDayKey(year: year, month: 12, day: 31)
        guard (2...9999).contains(year), let start = TimeLogic.yearGridStartMonday(year: year),
              let end = TimeLogic.gridPosition(dayKey: last, startMonday: start) else {
            return Self(year: year, columnCount: 0, cells: [], peakPathDayKeys: [], peakPathPoints: [])
        }
        let columns = end.col + 1
        let prefix = String(last.prefix(5))
        var keys = [String?](repeating: nil, count: columns * 7)
        // One positive maximum per month, earliest day wins ties.
        var monthly = [String: String]()
        var peak = 0
        for index in keys.indices {
            guard let key = TimeLogic.dayKey(col: index / 7, row: index % 7, startMonday: start),
                  key.hasPrefix(prefix) else { continue }
            keys[index] = key
            let seconds = secondsByDay[key] ?? 0
            let month = String(key.prefix(7))
            if seconds > (monthly[month].flatMap { secondsByDay[$0] } ?? 0) {
                monthly[month] = key
                peak = max(peak, seconds)
            }
        }
        let trail = monthly.values.sorted()
        let points = trail.compactMap { key in
            TimeLogic.gridPosition(dayKey: key, startMonday: start).map { PilaGridCoord(col: $0.col, row: $0.row) }
        }
        let cells = keys.enumerated().map { index, key -> PilaYearHalftoneCell in
            let seconds = max(0, key.flatMap { secondsByDay[$0] } ?? 0)
            return .init(col: index / 7, row: index % 7, dayKey: key, isInYear: key != nil,
                         seconds: seconds, normalizedIntensity: Double(seconds) / Double(max(1, peak)),
                         isPeakNode: key.map(trail.contains) ?? false, isToday: key != nil && key == todayKey)
        }
        return Self(year: year, columnCount: columns, cells: cells, peakPathDayKeys: trail, peakPathPoints: points)
    }

    public func hitTest(col: Int, row: Int) -> String? {
        guard (0..<columnCount).contains(col), (0..<rowCount).contains(row) else { return nil }
        return cells[col * rowCount + row].dayKey
    }
}

// MARK: - Civil time grids

public struct PilaTimeNowMarkerLayout: Hashable, Sendable {
    public let fraction, clampedLabelFraction: Double
    public let clockLabel: String
    public let hiddenFixedTicks: Set<Int>

    public static func build(
        dayKey: String, todayKey: String, now: Date, calendar: Calendar = AppDate.gregorian,
        axisWidth: Double = 296, clockWidth: Double, tickWidth: Double
    ) -> Self? {
        guard dayKey == todayKey, !todayKey.isEmpty, now.timeIntervalSince1970.isFinite,
              clockWidth > 0, tickWidth > 0, axisWidth.isFinite,
              axisWidth >= clockWidth, axisWidth >= tickWidth else { return nil }
        let time = calendar.dateComponents([.hour, .minute], from: now)
        guard let hour = time.hour, let minute = time.minute else { return nil }
        // The tape is a civil clock, even on days with 23 or 25 elapsed hours.
        let fraction = Double(hour * 60 + minute) / 1440
        let label = String(format: "%02d:%02d", hour, minute)
        // Compare measured, edge-clamped centers with a 3pt gap.
        let labelHalfWidth = clockWidth / 2
        let tickHalfWidth = tickWidth / 2
        let labelX = min(axisWidth - labelHalfWidth, max(labelHalfWidth, fraction * axisWidth))
        var hidden: Set<Int> = []
        for tick in [0, 6, 12, 18, 24] {
            let tickX = min(axisWidth - tickHalfWidth, max(tickHalfWidth, Double(tick) / 24 * axisWidth))
            if abs(tickX - labelX) < labelHalfWidth + tickHalfWidth + 3 { hidden.insert(tick) }
        }
        return Self(fraction: fraction, clampedLabelFraction: labelX / axisWidth,
                    clockLabel: label, hiddenFixedTicks: hidden)
    }
}

public struct PilaDayTimelineSegment: Hashable, Sendable {
    func tapeMark(width: Double) -> (start: Double, end: Double, isTick: Bool) {
        let start = startFraction * width
        let end = endFraction * width
        return (start, end, end - start < 1.5)
    }

    public let startMinute, endMinute, startFraction, endFraction: Double
    public let interval: ActiveInterval
}

public struct PilaDayTimelineLayout: Hashable, Sendable {
    public let dayKey: String
    public let segments: [PilaDayTimelineSegment]
    public let totalSeconds: Int
    public let geometryDigest: UInt64

    public static func build(dayKey: String, intervals: [ActiveInterval]) -> Self {
        var digest = PilaGeometryDigest()
        var total = 0
        let sortedIntervals = intervals.sorted { $0.startSec < $1.startSec }
        var segments: [PilaDayTimelineSegment] = []
        segments.reserveCapacity(sortedIntervals.count)
        for item in sortedIntervals {
            let start = max(0, item.startSec)
            let end = min(86_400, item.endSec)
            guard end > start else { continue }
            total += end - start
            digest.combine(start)
            digest.combine(end)
            let interval = ActiveInterval(startSec: start, endSec: end, model: item.model)
            let segment = PilaDayTimelineSegment(
                startMinute: Double(start) / 60, endMinute: Double(end) / 60,
                startFraction: Double(start) / 86_400, endFraction: Double(end) / 86_400,
                interval: interval
            )
            segments.append(segment)
        }
        return Self(dayKey: dayKey, segments: segments, totalSeconds: total, geometryDigest: digest.value)
    }
}

public enum PilaTimeGridLayout {
    static func index(_ coordinate: Double, count: Int) -> Int? {
        guard count > 0, coordinate.isFinite, (0...1).contains(coordinate) else { return nil }
        return min(count - 1, Int(coordinate * Double(count)))
    }

    enum Move: Sendable, Equatable {
        case left, right, up, down, next, previous
    }

    /// Arrows stay on their axis. Adjustable actions traverse the calendar in
    /// chronological order, wrapping across weeks only for the linear actions.
    static func moving(_ point: PilaGridCoord, _ move: Move, columns: Int, rows: Int,
                       columnMajor: Bool, accepts: (PilaGridCoord) -> Bool) -> PilaGridCoord? {
        guard (0..<columns).contains(point.col), (0..<rows).contains(point.row) else { return nil }
        var col = point.col
        var row = point.row
        switch move {
        case .left: col -= 1
        case .right: col += 1
        case .up: row -= 1
        case .down: row += 1
        case .next, .previous:
            let step = move == .next ? 1 : -1
            if columnMajor {
                row += step
                if row < 0 { row = rows - 1; col -= 1 }
                if row == rows { row = 0; col += 1 }
            } else {
                col += step
                if col < 0 { col = columns - 1; row -= 1 }
                if col == columns { col = 0; row += 1 }
            }
        }
        let target = PilaGridCoord(col: col, row: row)
        guard (0..<columns).contains(col), (0..<rows).contains(row), accepts(target) else { return nil }
        return target
    }
}

public struct PilaTimeHourCell: Hashable, Sendable {
    public let dayIndex, hour: Int
    public let dayKey: String
    public let hourActiveSeconds, hourActiveMinutes: Int
    public let normalizedIntensity: Double
    public let containingInterval: ActiveInterval?
    public let isPeakHour, isToday: Bool
}

public struct PilaTimeWeekGridLayout: Hashable, Sendable {
    public let dayKeys: [String]
    public let dayTotals: [Int]
    public let cells: [PilaTimeHourCell]
    public let maxHourSeconds, weekLongestIntervalSeconds: Int
    public let geometryDigest: UInt64

    /// Prefer recorded activity up to civil Now. A repeated hour can leave
    /// the day's only activity later on the axis than the current clock.
    func accent(atMinute minute: Int) -> PilaGridCoord? {
        let hour = min(23, max(0, minute / 60))
        var latest: PilaGridCoord?
        for cell in cells.reversed() where cell.isToday && cell.hourActiveSeconds > 0 {
            let point = PilaGridCoord(col: cell.hour, row: cell.dayIndex)
            if cell.hour <= hour { return point }
            if latest == nil { latest = point }
        }
        return latest
    }

    public func cell(dayIndex: Int, hour: Int) -> PilaTimeHourCell? {
        guard dayKeys.indices.contains(dayIndex), (0..<24).contains(hour) else { return nil }
        return cells[dayIndex * 24 + hour]
    }

    public func hitTest(normX: Double, normY: Double) -> PilaTimeHourCell? {
        guard let hour = PilaTimeGridLayout.index(normX, count: 24),
              let day = PilaTimeGridLayout.index(normY, count: dayKeys.count) else { return nil }
        return cell(dayIndex: day, hour: hour)
    }

    public static func build(monday: Date, days: [String: DayTimeUsage], todayKey: String? = nil) -> Self {
        build(dayKeys: TimeLogic.weekDayKeys(monday: monday), days: days, todayKey: todayKey)
    }

    public static func build(dayKeys: [String], days: [String: DayTimeUsage], todayKey: String? = nil) -> Self {
        let keys = (0..<7).map { dayKeys.indices.contains($0) ? dayKeys[$0] : "" }
        let totals = keys.map { max(0, days[$0]?.totalSeconds ?? 0) }
        var longest = 0
        var seconds = [Int]()
        var containing = [ActiveInterval?]()
        var digest = PilaGeometryDigest()
        for key in keys {
            digest.combine(key)
            digest.combine(key == todayKey)
            let intervals = days[key]?.intervals ?? []
            for item in intervals where item.endSec > item.startSec {
                longest = max(longest, min(86_400, max(0, item.endSec)) - max(0, item.startSec))
            }
            for hour in 0..<24 {
                let sum = PilaTimeSelection.activeSeconds(in: intervals, hour: hour)
                seconds.append(sum)
                containing.append(PilaTimeSelection.interval(in: intervals, hour: hour))
                digest.combine(sum)
            }
        }
        let peak = seconds.max() ?? 0
        let cells = seconds.enumerated().map { index, sum -> PilaTimeHourCell in
            let key = keys[index / 24]
            let minutes = PilaTimeSelection.activeMinutes(sum)
            return .init(dayIndex: index / 24, hour: index % 24, dayKey: key,
                         hourActiveSeconds: sum, hourActiveMinutes: minutes,
                         normalizedIntensity: Double(sum) / 3600, containingInterval: containing[index],
                         isPeakHour: sum > 0 && sum == peak, isToday: key == todayKey)
        }
        return Self(dayKeys: keys, dayTotals: totals, cells: cells, maxHourSeconds: peak,
                    weekLongestIntervalSeconds: longest, geometryDigest: digest.value)
    }
}

public struct PilaTimeMonthCell: Hashable, Sendable {
    public let col, row: Int
    public let dayKey: String?
    public let dayOfMonth: Int?
    public let isInMonth: Bool
    public let seconds: Int
    public let normalizedIntensity: Double
    public let isToday: Bool
}

/// Center the actual numeral and area mark together. A zero day has just
/// the numeral, without an invisible dot reserving space on its right.
struct PilaTimeMonthComposite: Equatable, Sendable {
    let numberTrailingX, dotCenterX: Double

    static func axis(column: Int, pitch: Double) -> Double {
        (Double(column) + 0.5) * pitch
    }

    init(column: Int, pitch: Double, numberWidth: Double, dotRadius: Double) {
        let axis = Self.axis(column: column, pitch: pitch)
        let gap: Double = dotRadius > 0 ? 5 : 0
        numberTrailingX = axis + (numberWidth - gap) / 2 - dotRadius
        dotCenterX = dotRadius > 0 ? numberTrailingX + gap + dotRadius : axis
    }
}

public struct PilaTimeMonthGridLayout: Hashable, Sendable {
    public let year, month: Int
    public let columnCount = 7, rowCount = 6
    public let cells: [PilaTimeMonthCell]
    public let weekTotals: [Int]
    public let activeDayCount, elapsedDayCount, monthTotalSeconds: Int
    public let geometryDigest: UInt64

    var accent: PilaGridCoord? {
        cells.first { $0.isToday && $0.seconds > 0 }.map { .init(col: $0.col, row: $0.row) }
    }

    public func cell(col: Int, row: Int) -> PilaTimeMonthCell? {
        guard (0..<columnCount).contains(col), (0..<rowCount).contains(row) else { return nil }
        return cells[row * columnCount + col]
    }

    public func hitTest(normX: Double, normY: Double) -> PilaTimeMonthCell? {
        guard let col = PilaTimeGridLayout.index(normX, count: columnCount),
              let row = PilaTimeGridLayout.index(normY, count: rowCount),
              let hit = cell(col: col, row: row), hit.isInMonth else { return nil }
        return hit
    }

    public static func build(year: Int, month: Int, days: [String: DayTimeUsage], todayKey: String? = nil) -> Self {
        build(year: year, month: month, secondsByDay: days.mapValues(\.totalSeconds), todayKey: todayKey)
    }

    public static func build(year: Int, month: Int, secondsByDay: [String: Int], todayKey: String? = nil) -> Self {
        let valid = (1...9999).contains(year) && (1...12).contains(month)
        let count = valid ? AppDate.gregorianDaysInMonth(year: year, month: month) : 0
        let offset = valid ? AppDate.daysFromMonday(civilDays: AppDate.daysFromCivil(year: year, month: month, day: 1)) : 0
        let keys = (0..<count).map { AppDate.formatDayKey(year: year, month: month, day: $0 + 1) }
        let values = keys.map { max(0, secondsByDay[$0] ?? 0) }
        let peak = values.max() ?? 0
        var totals = [Int](repeating: 0, count: 6)
        var digest = PilaGeometryDigest()
        digest.combine(year)
        digest.combine(month)
        let cells = (0..<42).map { index -> PilaTimeMonthCell in
            let day = index - offset
            let inside = keys.indices.contains(day)
            let key = inside ? keys[day] : nil
            let value = inside ? values[day] : 0
            let today = inside && key == todayKey
            totals[index / 7] += value
            digest.combine(value)
            digest.combine(today)
            return .init(col: index % 7, row: index / 7, dayKey: key, dayOfMonth: inside ? day + 1 : nil,
                         isInMonth: inside, seconds: value, normalizedIntensity: Double(value) / Double(max(1, peak)),
                         isToday: today)
        }
        let elapsed = todayKey.map { today in keys.prefix { $0 <= today }.count } ?? count
        return Self(year: year, month: month, cells: cells, weekTotals: totals, activeDayCount: values.filter { $0 > 0 }.count,
                    elapsedDayCount: elapsed, monthTotalSeconds: totals.reduce(0, +), geometryDigest: digest.value)
    }
}

public struct PilaTimeYearGridLayout: Hashable, Sendable {
    public let year, columnCount: Int
    public let rowCount = 7
    public let cells: [PilaYearHalftoneCell]
    public let monthlyPeakPoints: [PilaGridCoord]
    public let monthlyPeakDayKeys: [String]
    public let hasPeakPolyline = false
    public let monthlyColumns: PilaDailyColumnLayout
    public let geometryDigest: UInt64

    var accent: PilaGridCoord? {
        cells.first { $0.isToday && $0.seconds > 0 }.map { .init(col: $0.col, row: $0.row) }
    }

    public func cell(col: Int, row: Int) -> PilaYearHalftoneCell? {
        guard (0..<columnCount).contains(col), (0..<rowCount).contains(row) else { return nil }
        return cells[col * rowCount + row]
    }

    public func hitTest(normX: Double, normY: Double) -> PilaYearHalftoneCell? {
        guard let col = PilaTimeGridLayout.index(normX, count: columnCount),
              let row = PilaTimeGridLayout.index(normY, count: rowCount),
              let hit = cell(col: col, row: row), hit.isInYear else { return nil }
        return hit
    }

    public static func build(year: Int, secondsByDay: [String: Int], todayKey: String? = nil,
                             monthlyColumnsWidth: Double = 368) -> Self {
        let field = PilaYearHalftoneField.build(year: year, secondsByDay: secondsByDay, todayKey: todayKey)
        let today = todayKey.flatMap { AppDate.parseDayKeyComponents($0, minYear: 1, maxYear: 9999) }
        let month = today.map { $0.year == year ? $0.month : $0.year < year ? 0 : 13 }
        let columns = PilaDailyColumnLayout.buildYearMonths(year: year,
            monthlyValues: InstrumentMath.yearMonthlyHours(days: secondsByDay, year: year),
            availableWidth: monthlyColumnsWidth, currentMonth: month)
        var digest = PilaGeometryDigest()
        digest.combine(year)
        digest.combine(columns.geometryDigest)
        for cell in field.cells {
            digest.combine(cell.seconds)
            digest.combine(cell.isToday)
        }
        return Self(year: year, columnCount: field.columnCount, cells: field.cells,
                    monthlyPeakPoints: field.peakPathPoints, monthlyPeakDayKeys: field.peakPathDayKeys,
                    monthlyColumns: columns, geometryDigest: digest.value)
    }
}

/// Only the translucent hover ink is bounded by civil Now. Recorded marks
/// and six-hour guides have no time cutoff, including on 25-hour days.
enum PilaTapeOverlay {
    static func highlight(hour: Int?, now: PilaTimeNowMarkerLayout?, width: Double) -> Range<Double>? {
        guard let hour, (0..<24).contains(hour), width.isFinite, width > 0 else { return nil }
        let start = Double(hour) / 24
        let end = min(Double(hour + 1) / 24, now?.fraction ?? 1)
        guard end > start else { return nil }
        return (width * start)..<(width * end)
    }
}
