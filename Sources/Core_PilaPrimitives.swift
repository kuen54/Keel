import Foundation

public struct PilaPoint2D: Equatable, Hashable, Sendable {
    public let x, y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

// MARK: - Perforations in the negative space beside the bridge

public enum PilaSeamAxis: String, Hashable, Sendable { case horizontalSeam, verticalSeam }

public struct PilaBridgeTicketMetrics: Hashable, Sendable {
    public let axis: PilaSeamAxis
    public let outerCornerRadius, seamGap, bridgeLength, bridgeFilletRadius: Double
    public let dotDiameter, dotBridgeClearance, dotOuterMargin, targetSlotCoverage: Double

    public init(axis: PilaSeamAxis = .horizontalSeam, outerCornerRadius: Double = 13,
                seamGap: Double = 11, bridgeLength: Double = 20, bridgeFilletRadius: Double = 5.5,
                dotDiameter: Double = 1.4, dotBridgeClearance: Double = 10, dotOuterMargin: Double = 14,
                targetSlotCoverage: Double = 0.71) {
        func length(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        self.axis = axis
        self.outerCornerRadius = length(outerCornerRadius)
        self.seamGap = length(seamGap)
        self.bridgeLength = length(bridgeLength)
        self.bridgeFilletRadius = length(bridgeFilletRadius)
        self.dotDiameter = length(dotDiameter)
        self.dotBridgeClearance = length(dotBridgeClearance)
        self.dotOuterMargin = length(dotOuterMargin)
        self.targetSlotCoverage = min(1, length(targetSlotCoverage))
    }
}

public struct PilaBridgeTicketDotSegments: Hashable, Sendable {
    public let leadingDots, trailingDots: [PilaPoint2D]
    public let leadingCoverage, trailingCoverage, bridgeStart, bridgeEnd: Double
}

public enum PilaBridgeTicketGeometry {
    /// splitOffset is the centerline of the cut, measured from the top or left.
    public static func dotSegments(inWidth width: Double, height: Double, splitOffset: Double,
                                   metrics m: PilaBridgeTicketMetrics) -> PilaBridgeTicketDotSegments {
        let horizontal = m.axis == .horizontalSeam
        let length = horizontal ? width : height
        let depth = horizontal ? height : width
        let slot = length.isFinite ? max(0, (length - m.bridgeLength) / 2) : 0
        let end = length.isFinite ? max(0, length - slot) : 0
        let radius = m.dotDiameter / 2
        let outer = m.dotOuterMargin + radius
        let inner = slot - max(m.dotBridgeClearance, min(m.bridgeFilletRadius, m.seamGap / 2)) - radius
        let span = min(inner - outer, slot * m.targetSlotCoverage)
        guard depth.isFinite, splitOffset.isFinite, splitOffset >= m.seamGap / 2,
              splitOffset <= depth - m.seamGap / 2, m.seamGap >= m.dotDiameter,
              radius > 0, span >= m.dotDiameter else {
            return .init(leadingDots: [], trailingDots: [], leadingCoverage: 0, trailingCoverage: 0,
                         bridgeStart: slot, bridgeEnd: end)
        }

        let intervals = Int(min(512, max(1, (span / max(9, m.dotDiameter)).rounded(.down))))
        let first = outer + (inner - outer - span) / 2
        func point(_ offset: Double) -> PilaPoint2D {
            horizontal ? .init(x: offset, y: splitOffset) : .init(x: splitOffset, y: offset)
        }
        let offsets = (0...intervals).map { first + span * (Double($0) / Double(intervals)) }
        return .init(leadingDots: offsets.map(point), trailingDots: offsets.reversed().map { point(length - $0) },
                     leadingCoverage: span / slot, trailingCoverage: span / slot, bridgeStart: slot, bridgeEnd: end)
    }

    public static func dotCenters(inWidth width: Double, height: Double, splitOffset: Double,
                                  metrics: PilaBridgeTicketMetrics) -> [PilaPoint2D] {
        let segments = dotSegments(inWidth: width, height: height, splitOffset: splitOffset, metrics: metrics)
        return segments.leadingDots + segments.trailingDots
    }
}

// MARK: - Dot matrices (most significant bit on the left)

public enum PilaDotGlyphKind: String, CaseIterable, Hashable, Sendable {
    case at, braces, cube, prompt, signal, hourglass, directory, flag, sparkle, power
}

public enum PilaDotGlyphCatalog {
    public static func rows(for kind: PilaDotGlyphKind) -> [UInt16] {
        switch kind {
        case .at:
            return [0b000000000, 0b001111100, 0b010000010, 0b010111010, 0b010101010,
                    0b010111100, 0b010000000, 0b001111100, 0b000000000]
        case .braces:
            return [0b000000000, 0b011000110, 0b010000010, 0b010000010, 0b110000011,
                    0b010000010, 0b010000010, 0b011000110, 0b000000000]
        case .cube:
            return [0b000010000, 0b001101100, 0b010000010, 0b011000110, 0b010111010,
                    0b010010010, 0b010010010, 0b001101100, 0b000010000]
        case .prompt:
            return [0b000000000, 0b011000000, 0b001100000, 0b000110000, 0b000110000,
                    0b001100000, 0b011000000, 0b000001110, 0b000000000]
        case .signal:
            return [0b000000000, 0b000000010, 0b000000010, 0b000001010, 0b000001010,
                    0b000101010, 0b000101010, 0b010101010, 0b000000000]
        case .hourglass:
            return [0b000000000, 0b011111110, 0b001000100, 0b000101000, 0b000010000,
                    0b000101000, 0b001111100, 0b011111110, 0b000000000]
        case .directory:
            return [0b000000000, 0b011100000, 0b011111110, 0b011111110, 0b010000010,
                    0b010000010, 0b010000010, 0b011111110, 0b000000000]
        case .flag:
            return [0b000000000, 0b011100000, 0b011111110, 0b011111110, 0b010011110,
                    0b010000000, 0b010000000, 0b010000000, 0b000000000]
        case .sparkle:
            return [0b000000000, 0b000010000, 0b000010000, 0b000111000, 0b011111110,
                    0b000111000, 0b000010000, 0b000010000, 0b000000000]
        case .power:
            return [0b000010000, 0b001010100, 0b010010010, 0b010010010, 0b010000010,
                    0b010000010, 0b010000010, 0b001111100, 0b000000000]
        }
    }

    public static func grid(for kind: PilaDotGlyphKind) -> [[Bool]] {
        rows(for: kind).map { mask in (0..<9).map { mask & (1 << (8 - $0)) != 0 } }
    }
}

public struct PilaGridCoord: Hashable, Sendable {
    public let col, row: Int

    public init(col: Int, row: Int) {
        self.col = col
        self.row = row
    }
}

public enum PilaDotStampFont {
    public struct Layout: Hashable, Sendable {
        public let points: [PilaGridCoord]
        public let width, height: Int
    }

    // Seven five-bit scanlines per character. Unsupported input advances one blank cell.
    private static let rows: [Character: [Int]] = [
        "0": [14,17,17,21,17,17,14], "1": [4,12,4,4,4,4,14],
        "2": [14,17,1,2,4,8,31], "3": [30,1,1,14,1,1,30],
        "4": [2,6,10,18,31,2,2], "5": [31,16,16,30,1,1,30],
        "6": [14,16,16,30,17,17,14], "7": [31,1,2,4,8,8,8],
        "8": [14,17,17,14,17,17,14], "9": [14,17,17,15,1,1,14],
        "A": [14,17,17,31,17,17,17], "B": [30,17,17,30,17,17,30],
        "C": [14,17,16,16,16,17,14], "D": [30,17,17,17,17,17,30],
        "E": [31,16,16,30,16,16,31], "F": [31,16,16,30,16,16,16],
        "G": [14,17,16,23,17,17,14], "H": [17,17,17,31,17,17,17],
        "I": [14,4,4,4,4,4,14], "J": [7,2,2,2,2,18,12],
        "K": [17,18,20,24,20,18,17], "L": [16,16,16,16,16,16,31],
        "M": [17,27,21,21,17,17,17], "N": [17,25,25,21,19,19,17],
        "O": [14,17,17,17,17,17,14], "P": [30,17,17,30,16,16,16],
        "Q": [14,17,17,17,21,18,13], "R": [30,17,17,30,20,18,17],
        "S": [15,16,16,14,1,1,30], "T": [31,4,4,4,4,4,4],
        "U": [17,17,17,17,17,17,14], "V": [17,17,17,17,17,10,4],
        "W": [17,17,17,21,21,21,10], "X": [17,17,10,4,10,17,17],
        "Y": [17,17,10,4,4,4,4], "Z": [31,1,2,4,8,16,31],
        "%": [25,26,2,4,8,11,19], "-": [0,0,0,31,0,0,0],
        ".": [0,0,0,0,0,0,4], ":": [0,0,4,0,4,0,0],
        "/": [1,1,2,4,8,16,16], "+": [0,4,4,31,4,4,0]
    ]

    public static func glyphPoints(for text: String) -> Layout {
        var points = [PilaGridCoord]()
        let upper = text.uppercased()
        for (index, character) in upper.enumerated() {
            guard let glyph = rows[character] else { continue }
            for (row, mask) in glyph.enumerated() {
                for col in 0..<5 where mask & (1 << (4 - col)) != 0 {
                    points.append(.init(col: index * 6 + col, row: row))
                }
            }
        }
        return Layout(points: points, width: max(0, upper.count * 6 - 1), height: 7)
    }
}

// MARK: - Calendar barcode

public struct PilaCalendarBarInput: Hashable, Sendable {
    public let dayKey: String
    public let dayOfMonth: Int
    public let value: Double
    public let isMissing, isFuture, isToday: Bool

    public init(dayKey: String, dayOfMonth: Int, value: Double, isMissing: Bool = false,
                isFuture: Bool = false, isToday: Bool = false) {
        self.dayKey = dayKey
        self.dayOfMonth = dayOfMonth
        self.value = value
        self.isMissing = isMissing
        self.isFuture = isFuture
        self.isToday = isToday
    }

    fileprivate var measured: Double {
        isMissing || isFuture || !value.isFinite ? 0 : max(0, value)
    }
}

public struct PilaBarcodeBar: Hashable, Sendable {
    public let dayKey: String
    public let dayOfMonth: Int
    public let x, width, hitMinX, hitMaxX, normalizedValue, alpha: Double
    public let isMissing, isFuture, isToday, isPeak: Bool
}

public enum PilaBarcodeLayout {
    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double) -> [PilaBarcodeBar] {
        guard availableWidth.isFinite, availableWidth > 0 else { return [] }
        let days = orderedSlots(slots, fillInternalDayGaps: true)
        let peak = days.map(\.measured).max() ?? 0
        let count = Double(days.count)
        guard count > 0, availableWidth / count * 0.25 > 0 else { return [] }
        return days.enumerated().map { index, day in
            let lo = availableWidth * (Double(index) / count)
            let hi = availableWidth * (Double(index + 1) / count)
            let value = peak > 0 ? day.measured / peak : 0
            // Scale the entire width range together so wide year slots retain their rhythm.
            let peakWidth = min(14, availableWidth / count * 0.84)
            let width = peakWidth * ((0.26 + 0.58 * sqrt(value)) / 0.84)
            let alpha = day.isFuture ? 0.14 : day.isMissing ? 0.24 : 0.46 + 0.54 * value
            return PilaBarcodeBar(dayKey: day.dayKey, dayOfMonth: day.dayOfMonth,
                                  x: lo + (hi - lo - width) / 2, width: width, hitMinX: lo, hitMaxX: hi,
                                  normalizedValue: value, alpha: alpha, isMissing: day.isMissing,
                                  isFuture: day.isFuture, isToday: day.isToday, isPeak: peak > 0 && day.measured == peak)
        }
    }

    fileprivate static func orderedSlots(_ slots: [PilaCalendarBarInput], fillInternalDayGaps: Bool) -> [PilaCalendarBarInput] {
        var days = slots.sorted { $0.dayOfMonth < $1.dayOfMonth }
        // Complete internal gaps for sparse inputs. Preserve explicit shorter periods.
        if fillInternalDayGaps, let first = days.first, let last = days.last, first.dayOfMonth >= 1, last.dayOfMonth <= 31,
           last.dayOfMonth - first.dayOfMonth + 1 > days.count,
           let date = AppDate.parseDayKeyComponents(first.dayKey, minYear: 1, maxYear: 9999),
           days.allSatisfy({ $0.dayKey.prefix(7) == first.dayKey.prefix(7) }) {
            let supplied = Dictionary(days.map { ($0.dayOfMonth, $0) }, uniquingKeysWith: { a, _ in a })
            days = (first.dayOfMonth...last.dayOfMonth).map { day in
                supplied[day] ?? .init(dayKey: AppDate.formatDayKey(year: date.year, month: date.month, day: day),
                                       dayOfMonth: day, value: 0, isMissing: true)
            }
        }
        return days
    }

    public static func hitTest(x: Double, bars: [PilaBarcodeBar]) -> PilaBarcodeBar? {
        guard x.isFinite else { return nil }
        if let last = bars.last, x == last.hitMaxX { return last }
        return bars.first { $0.hitMinX <= x && x < $0.hitMaxX }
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

// MARK: - Live path

public enum PilaLiveStatusTone: String, Hashable, Sendable {
    case error, waiting, running, done, idle

    fileprivate var priority: Int {
        switch self {
        case .error: return 0
        case .waiting: return 1
        case .running: return 2
        case .done: return 3
        case .idle: return 4
        }
    }

    var breathes: Bool { self == .running || self == .waiting }

    fileprivate var isActive: Bool { self == .error || self == .waiting || self == .running }

    fileprivate static func tone(_ item: DelegationItem) -> Self {
        if item.urgency == .error || item.state.isFault { return .error }
        if item.urgency != .none || item.liveStatus == .waiting || item.state.needsParentInput { return .waiting }
        if item.isRunningOrStalled { return .running }
        return item.state == .done ? .done : .idle
    }

    fileprivate static func tone(_ group: LiveRootGroupProjection) -> Self {
        let session = group.session
        let urgency = max(session.effectiveBubbledUrgency, group.orphanDelegation?.urgency ?? .none)
        if session.hasError || urgency == .error { return .error }
        if session.needsAttention || urgency != .none { return .waiting }
        if session.status == .busy { return .running }
        return group.isDoneUnseen ? .done : .idle
    }
}

public struct PilaLivePathInput: Equatable, Sendable {
    public let projection: LiveProjection
    public let selectedRowKey: LiveRowKey?
    public let expandedParentKeys: Set<SessionKey>
    public let liveTPS: LiveTPSSnapshot
    public let titlesByKey: [SessionKey: String]

    func title(for group: LiveRootGroupProjection) -> String {
        CoreKit.nonEmpty(titlesByKey[group.id]) ?? CoreKit.nonEmpty(group.session.title) ?? group.workspaceLabel
    }

    func delegationTitle(for item: DelegationItem) -> String {
        let snapshotTitle = item.childSessionKey.flatMap { CoreKit.nonEmpty(titlesByKey[$0]) }
        return snapshotTitle ?? item.title ?? item.liveActivity ?? CoreKit.nonEmpty(item.key.jobId) ?? item.childSource.displayName
    }

    func delegationDisplay(for item: DelegationItem) -> (title: String, detail: String?) {
        let title = delegationTitle(for: item)
        var parts = [String]()
        for case let part? in [item.errorSummary, item.phaseCue, item.waitingToolName, item.liveActivity]
            where part != title && !parts.contains(part) {
            parts.append(part)
        }
        return (title, parts.isEmpty ? nil : parts.joined(separator: " · "))
    }

    public init(projection: LiveProjection, selectedRowKey: LiveRowKey? = nil,
                expandedParentKeys: Set<SessionKey> = [], liveTPS: LiveTPSSnapshot = .idle,
                titlesByKey: [SessionKey: String] = [:]) {
        self.projection = projection
        self.selectedRowKey = selectedRowKey
        self.expandedParentKeys = expandedParentKeys
        self.liveTPS = liveTPS
        self.titlesByKey = titlesByKey
    }
}

public enum PilaLiveNodeIdentity: Hashable, Sendable {
    case root(sessionKey: SessionKey)
    case delegation(delegationKey: DelegationKey, parentSessionKey: SessionKey, childSessionKey: SessionKey?)

    fileprivate var order: (Int, String, String, Int) {
        switch self {
        case .root(let key): return (0, key.source.rawValue, key.rawId, 0)
        case .delegation(let key, _, _): return (1, key.childSource.rawValue, key.jobId, key.round)
        }
    }
}

public struct PilaLivePathNode: Hashable, Sendable {
    public let rowKey: LiveRowKey
    public let identity: PilaLiveNodeIdentity
    public let indexLabel, title: String
    public let statusTone: PilaLiveStatusTone
    public let xNorm, yNorm: Double
    public let isPrimaryAccent, isSelected: Bool
}

public struct PilaLiveHalftoneDot: Hashable, Sendable {
    public let xNorm, yNorm, radiusNorm, density: Double
}

public struct PilaLivePathLayout: Hashable, Sendable {
    public let visibleNodes: [PilaLivePathNode]
    public let overflowCount, totalCandidateCount: Int
    public let primaryAccentTone: PilaLiveStatusTone?

    private struct Candidate: Equatable, Sendable {
        let key: LiveRowKey
        let identity: PilaLiveNodeIdentity
        let title: String
        let tone: PilaLiveStatusTone
    }

    public static func build(input: PilaLivePathInput) -> Self {
        let p = input.projection
        // The projection already applies source, filter, expansion and child pinning rules.
        var candidates = p.orderedRowKeys.compactMap { row -> Candidate? in
            switch row {
            case .root(let key):
                guard let group = p.rootGroupByKey[key] else { return nil }
                return Candidate(key: row, identity: .root(sessionKey: key),
                                 title: input.title(for: group),
                                 tone: .tone(group))
            case .delegation(let key):
                guard let item = p.delegationByKey[key], let parent = p.parentKeyByRowKey[row] else { return nil }
                let id = PilaLiveNodeIdentity.delegation(delegationKey: key, parentSessionKey: parent,
                                                         childSessionKey: item.childSessionKey)
                return Candidate(key: row, identity: id, title: input.delegationTitle(for: item),
                                 tone: .tone(item))
            case .more: return nil
            }
        }
        candidates.sort { a, b in
            if a.tone != b.tone { return a.tone.priority < b.tone.priority }
            return a.identity.order < b.identity.order
        }
        var visible = Array(candidates.prefix(5))
        if let selected = input.selectedRowKey, let pin = candidates.dropFirst(5).first(where: { $0.key == selected }) {
            visible[4] = pin
        }
        let primary = visible.first { $0.key == input.selectedRowKey && $0.tone.isActive }
            ?? visible.first { $0.tone.isActive }
        // Route follows the angled turns of the Path reference. Short routes stay centered.
        let anchors: [(Double, Double)]
        switch visible.count {
        case 0: anchors = []
        case 1: anchors = [(0.50, 0.50)]
        case 2: anchors = [(0.28, 0.67), (0.72, 0.33)]
        case 3: anchors = [(0.18, 0.58), (0.72, 0.35), (0.46, 0.82)]
        case 4: anchors = [(0.16, 0.55), (0.45, 0.47), (0.31, 0.14), (0.79, 0.21)]
        default: anchors = [(0.16, 0.50), (0.45, 0.46), (0.31, 0.14), (0.79, 0.17), (0.46, 0.84)]
        }
        let nodes = visible.enumerated().map { index, candidate in
            PilaLivePathNode(rowKey: candidate.key, identity: candidate.identity, indexLabel: "0\(index + 1)",
                             title: candidate.title, statusTone: candidate.tone,
                             xNorm: anchors[index].0, yNorm: anchors[index].1,
                             isPrimaryAccent: candidate.key == primary?.key, isSelected: candidate.key == input.selectedRowKey)
        }
        return Self(visibleNodes: nodes, overflowCount: candidates.count - nodes.count,
                    totalCandidateCount: candidates.count, primaryAccentTone: primary?.tone)
    }

    /// The field spans the entire pane. Radius is expressed as a fraction of a grid pitch.
    public func halftoneGrid(cols: Int, rows: Int) -> [PilaLiveHalftoneDot] {
        guard cols > 1, rows > 1, cols <= 1_000_000 / rows else { return [] }
        var dots = [PilaLiveHalftoneDot]()
        dots.reserveCapacity(cols * rows)
        for row in 0..<rows {
            let y = Double(row) / Double(rows - 1)
            for col in 0..<cols {
                let x = Double(col) / Double(cols - 1)
                var density = 0.0
                for node in visibleNodes {
                    let dx = (x - node.xNorm) / 0.10
                    let dy = (y - node.yNorm) / 0.135
                    density += exp(-0.5 * (dx * dx + dy * dy))
                }
                density = min(1, density)
                dots.append(.init(xNorm: x, yNorm: y, radiusNorm: (0.85 + 1.75 * density) / 5.5, density: density))
            }
        }
        return dots
    }
}

// MARK: - Contact physics

public struct PilaMetaballSpec: Hashable, Sendable {
    public let r1, r2, distanceRatio, halfNeckRatio, holeRatio, tiltDegrees: Double

    public init(r1: Double = 6.5, r2: Double = 6.2, distanceRatio: Double = 3.65,
                halfNeckRatio: Double = 0.36, holeRatio: Double = 0.13, tiltDegrees: Double = -22) {
        self.r1 = r1
        self.r2 = r2
        self.distanceRatio = distanceRatio
        self.halfNeckRatio = halfNeckRatio
        self.holeRatio = holeRatio
        self.tiltDegrees = tiltDegrees
    }
}

public struct PilaMetaballGeometry: Hashable, Sendable {
    public struct Cubic: Hashable, Sendable {
        public let start, control1, control2, end: PilaPoint2D
    }

    public let center1, center2: PilaPoint2D
    public let r1, r2, distance, halfNeck, holeRadius1, holeRadius2: Double
    public let upper, lower: Cubic?
    public var hasBridge: Bool { upper != nil && lower != nil }

    /// Origin at the midpoint of the two centers, positive y down.
    public static func solve(_ spec: PilaMetaballSpec = .init()) -> Self {
        func bounded(_ value: Double, _ limit: Double) -> Double {
            value.isFinite ? min(limit, max(0, value)) : 0
        }
        let r1 = bounded(spec.r1, 1e6)
        let r2 = bounded(spec.r2, 1e6)
        let mean = (r1 + r2) / 2
        let d = mean * bounded(spec.distanceRatio, 1e6)
        let neck = mean * bounded(spec.halfNeckRatio, 1)
        let hole = bounded(spec.holeRatio, 1)
        let angle = spec.tiltDegrees.isFinite ? spec.tiltDegrees.truncatingRemainder(dividingBy: 360) * .pi / 180 : 0
        let c = cos(angle), s = sin(angle)
        func point(_ x: Double, _ y: Double) -> PilaPoint2D {
            .init(x: x * c - y * s, y: x * s + y * c)
        }
        // Equal contact heights give a horizontal tangent at t=1/2. Solving the
        // cubic midpoint for the two handles fixes the waist exactly at neck.
        func bridge(sign: Double) -> Cubic? {
            let y = min(r1, r2) * 0.68
            guard d > r1 + r2, d <= mean * 6, neck > 0, neck < y, y > 1e-9 else { return nil }
            let cy = (4 * neck - y) / 3
            let x1 = sqrt(r1 * r1 - y * y), x2 = sqrt(r2 * r2 - y * y)
            let a = x1 - d / 2, b = d / 2 - x2
            // The radius vector is perpendicular to each Bezier handle.
            let u = a + (y - cy) * y / x1
            let v = b - (y - cy) * y / x2
            guard u < v else { return nil }
            return Cubic(start: point(a, sign * y), control1: point(u, sign * cy),
                         control2: point(v, sign * cy), end: point(b, sign * y))
        }
        return Self(center1: point(-d / 2, 0), center2: point(d / 2, 0), r1: r1, r2: r2, distance: d,
                    halfNeck: neck, holeRadius1: r1 * hole, holeRadius2: r2 * hole,
                    upper: bridge(sign: -1), lower: bridge(sign: 1))
    }
}

// MARK: - Stable artwork identities

/// FNV-1a, with fixed little-endian words and length-prefixed UTF-8 strings.
/// Computed once during layout. Never use Swift's per-process hashValue for artwork.
public struct PilaGeometryDigest: Hashable, Sendable {
    public private(set) var value: UInt64 = 0xcbf29ce484222325

    public init() {}

    private mutating func append(_ byte: UInt8) {
        value = (value ^ UInt64(byte)) &* 0x100000001b3
    }

    public mutating func combine(_ word: UInt64) {
        var little = word.littleEndian
        withUnsafeBytes(of: &little) { bytes in
            for byte in bytes { append(byte) }
        }
    }

    public mutating func combine(_ number: Int) { combine(UInt64(bitPattern: Int64(number))) }
    public mutating func combine(_ flag: Bool) { append(flag ? 1 : 0) }
    public mutating func combine(_ number: Double) {
        combine(number.isFinite && number != 0 ? number.bitPattern : UInt64(0))
    }

    public mutating func combine(_ text: String) {
        combine(text.utf8.count)
        for byte in text.utf8 { append(byte) }
    }
}

extension Point2D: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(x)
        hasher.combine(y)
    }
}

extension ActiveInterval: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(startSec)
        hasher.combine(endSec)
        hasher.combine(model)
    }
}

// MARK: - Open quota dial

public struct PilaDotNumeralDot: Hashable, Sendable {
    public let x, y, diameter: Double

    fileprivate var minX: Double { x - diameter / 2 }
    fileprivate var maxX: Double { x + diameter / 2 }
}

public struct PilaDotNumeralLayout: Hashable, Sendable {
    public let value: Int
    public let dialDiameter, digitPitch, digitDotDiameter, percentPitch, percentDotDiameter: Double
    public let digitDots, percentDots: [PilaDotNumeralDot]
    public var allDots: [PilaDotNumeralDot] { digitDots + percentDots }
    public let digitMinX, digitMaxX, totalMinX, totalMaxX, minRingClearance: Double
    public let trimmedLeadingColumns: Int
    public let geometryDigest: UInt64

    public static func build(value: Int, dialDiameter: Double = 128, includePercent: Bool = true,
                             ringRadiusNorm: Double = PilaDotRingDialLayout.ringRadiusNorm,
                             ringDotDiameterNorm: Double = 3.5 / 128.0) -> Self {
        let value = min(100, max(0, value))
        let diameter = dialDiameter.isFinite ? max(0, dialDiameter) : 0
        let center = diameter / 2
        let scale = diameter / 128
        let pitch = (value < 100 ? 4.5 : 3.5) * scale
        let dot = (value < 100 ? 2.5 : 2.0) * scale
        let unit = (value < 100 ? 3.0 : 2.5) * scale
        let percentDot = 1.5 * scale

        // Lay out the suffix from the trimmed digit ink, then center the entire readout.
        let points = PilaDotStampFont.glyphPoints(for: String(value)).points
        let left = points.map(\.col).min() ?? 0
        let right = points.map(\.col).max() ?? 0
        let middle = Double(left + right) / 2
        let digits = points.map { point in
            PilaDotNumeralDot(x: (Double(point.col) - middle) * pitch,
                              y: center + Double(point.row - 3) * pitch, diameter: dot)
        }
        let halfWidth = (Double(right) - middle) * pitch + dot / 2
        let start = halfWidth + unit + 0.75 * scale
        let percentPoints = includePercent ? PilaDotStampFont.glyphPoints(for: "%").points : []
        let percent = percentPoints.map { point in
            let x = start + Double(point.col) * unit
            let y = center + 3 * pitch + Double(point.row - 6) * unit
            return PilaDotNumeralDot(x: x, y: y, diameter: percentDot)
        }
        let allDots = digits + percent
        let minX = allDots.lazy.map(\.minX).min() ?? 0
        let maxX = allDots.lazy.map(\.maxX).max() ?? 0
        let offset = center - (minX + maxX) / 2
        func shifted(_ point: PilaDotNumeralDot) -> PilaDotNumeralDot {
            .init(x: point.x + offset, y: point.y, diameter: point.diameter)
        }
        let outermost = allDots.reduce(0.0) { radius, point in
            max(radius, hypot(point.x + offset - center, point.y - center) + point.diameter / 2)
        }
        let innerRadius = diameter * (max(0, ringRadiusNorm) - max(0, ringDotDiameterNorm) / 2)
        var digest = PilaGeometryDigest()
        digest.combine(value)
        digest.combine(diameter)
        digest.combine(includePercent)
        digest.combine(innerRadius)
        return Self(value: value, dialDiameter: diameter, digitPitch: pitch, digitDotDiameter: dot,
                    percentPitch: unit, percentDotDiameter: percentDot,
                    digitDots: digits.map(shifted), percentDots: percent.map(shifted),
                    digitMinX: offset - halfWidth, digitMaxX: offset + halfWidth,
                    totalMinX: minX + offset, totalMaxX: maxX + offset,
                    minRingClearance: innerRadius - outermost, trimmedLeadingColumns: left, geometryDigest: digest.value)
    }
}

extension PilaDotStampFont {
    public static func numeralLayout(for value: Int, dialDiameter: Double = 128, includePercent: Bool = true,
                                     ringRadiusNorm: Double = PilaDotRingDialLayout.ringRadiusNorm,
                                     ringDotDiameterNorm: Double = 3.5 / 128.0) -> PilaDotNumeralLayout {
        .build(value: value, dialDiameter: dialDiameter, includePercent: includePercent,
               ringRadiusNorm: ringRadiusNorm, ringDotDiameterNorm: ringDotDiameterNorm)
    }
}

public struct PilaRingDot: Hashable, Sendable {
    public let index: Int
    public let xNorm, yNorm, fillFraction: Double
}

extension PlanWindowSummary {
    var pilaRemaining: Int { remainingPercent ?? (100 - usedPercent) }
    var pilaCritical: Bool { pilaRemaining <= 5 || usedPercent >= 100 || alertLevel == .critical }
}

struct PilaPlanPresentationRisk: Equatable, Sendable {
    enum Kind: String, Sendable {
        case lowerEarlier = "pilaOtherPoolRiskNote"
        case hiddenEarlier = "pilaHiddenPoolEarlierRiskNote"
        case hiddenLow = "pilaHiddenPoolLowRiskNote"
        case hiddenUrgent = "pilaHiddenPoolUrgentRiskNote"
    }

    let window: PlanWindowSummary
    let kind: Kind
    var localizationKey: String { kind.rawValue }
}

extension PilaPlanWindows {
    func presentationRisk(isOverflowExpanded: Bool) -> PilaPlanPresentationRisk? {
        let visibleBands = isOverflowExpanded ? secondary.count : max(0, PilaPlanConstants.maxCollapsedWindows - primary.count)
        let hidden = secondary.dropFirst(visibleBands)
        // min(by:) retains the first pool on a full tie. Compare absolute
        // depletion times because different pools may have different samples.
        let candidate = hidden.lazy.filter {
            $0.pilaCritical || $0.pilaDepletion(updatedAt: updatedAt) != nil
        }.min { lhs, rhs in
            if lhs.pilaExhausted != rhs.pilaExhausted { return lhs.pilaExhausted }
            if lhs.pilaRemaining != rhs.pilaRemaining { return lhs.pilaRemaining < rhs.pilaRemaining }
            guard let time = lhs.pilaDepletion(updatedAt: updatedAt)?.time else { return false }
            return rhs.pilaDepletion(updatedAt: updatedAt).map { time < $0.time } ?? true
        }
        if let candidate {
            if candidate.pilaRemaining < 10 || candidate.usedPercent >= 100 {
                return .init(window: candidate, kind: .hiddenLow)
            }
            // Ranking by remaining quota can select a later depletion.
            return .init(window: candidate, kind: candidate.id == riskBanner?.id ? .hiddenEarlier : .hiddenUrgent)
        }
        guard let riskBanner else { return nil }
        return .init(window: riskBanner, kind: .lowerEarlier)
    }
}

struct PilaPlanFocus: Equatable, Sendable {
    private let candidates: [PlanWindowSummary]

    init(_ summaries: [PlanSourceSummary], single: Bool) {
        candidates = summaries.filter { $0.status == .ready }.flatMap {
            PilaPlanWindows($0, isSingleSource: single).primary
        }
    }

    // The live readout uses now + ETA. Keep source and dial order on ties.
    func winner(at now: Date) -> PlanWindowSummary? {
        var earliest = Date.distantFuture
        var winner: PlanWindowSummary?
        for window in candidates {
            if let depletion = window.pilaDepletion(updatedAt: nil, now: now), depletion.time < earliest {
                earliest = depletion.time
                winner = window
            }
        }
        return winner
    }
}

extension QuotaPaceSnapshot {
    var pilaRingPoint: Point2D { PilaDotRingDialLayout.markerPoint(expectedRemainingFraction) }
    func pilaTickX(width: Double) -> Double { 2 + max(0, width - 4) * expectedRemainingFraction }
}

public struct PilaDotRingDialLayout: Hashable, Sendable {
    public static let dotCount = 40
    public static let startAngleDeg = 130.0
    public static let sweepAngleDeg = 280.0
    public static let ringRadiusNorm = 0.39
    public static let urgentGlowRadiusNorm = 54.0 / 128.0

    public let dots: [PilaRingDot]
    public let remainingFraction: Double
    public let expectedRemainingFraction, paceDelta, earlyDepletionSeconds: Double?
    public let expectedMarkerPoint: Point2D?
    public let geometryDigest: UInt64

    public var lastFilledDotIndex: Int? { dots.last(where: { $0.fillFraction > 0 })?.index }

    public var urgentGlowPoint: Point2D? {
        lastFilledDotIndex.map { Self.point(Double($0) / Double(Self.dotCount - 1), radius: Self.urgentGlowRadiusNorm) }
    }

    public static func ceramicMixFactor(index: Int, endIndex: Int) -> Double {
        let t = Double(index) / Double(max(1, endIndex))
        let tail = max(0, 1 - (Double(endIndex) - Double(index)) / 4)
        return min(1, max(0, 0.77 * t + 0.23 * tail))
    }

    public func numeralLayout(dialDiameter: Double = 128, includePercent: Bool = true) -> PilaDotNumeralLayout {
        .build(value: Int((remainingFraction * 100).rounded()), dialDiameter: dialDiameter, includePercent: includePercent)
    }

    private static func point(_ fraction: Double, radius: Double) -> Point2D {
        let angle = (startAngleDeg + sweepAngleDeg * fraction) * .pi / 180
        return Point2D(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
    }

    static func markerPoint(_ fraction: Double) -> Point2D {
        point(fraction, radius: 0.465)
    }

    public static func build(remainingFraction: Double, expectedRemainingFraction: Double? = nil,
                             secondsToReset: Double? = nil, secondsToExhaustion: Double? = nil) -> Self {
        let remaining = remainingFraction.isFinite ? min(1, max(0, remainingFraction)) : 0
        let expected = expectedRemainingFraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        let scaled = remaining * Double(dotCount)
        let dots = (0..<dotCount).map { index in
            let p = point(Double(index) / Double(dotCount - 1), radius: ringRadiusNorm)
            return PilaRingDot(index: index, xNorm: p.x, yNorm: p.y, fillFraction: min(1, max(0, scaled - Double(index))))
        }
        var early: Double?
        if let reset = secondsToReset, let eta = secondsToExhaustion,
           reset.isFinite, eta.isFinite, eta > 0, eta < reset {
            early = reset - eta
        }
        var digest = PilaGeometryDigest()
        digest.combine(remaining)
        digest.combine(expected ?? -1)
        // Countdown text lives outside the bitmap. Only the risk transition affects ink.
        digest.combine(early != nil)
        return Self(dots: dots, remainingFraction: remaining, expectedRemainingFraction: expected,
                    paceDelta: expected.map { remaining - $0 }, earlyDepletionSeconds: early,
                    expectedMarkerPoint: expected.map(markerPoint), geometryDigest: digest.value)
    }
}

// MARK: - Daily readouts and snapshot transitions

/// PilaDailySeries.days already indexes the original records, including their
/// cliff estimates. Keep a single source of truth for hover and VoiceOver.
public typealias PilaDailyPoint = DailyUsage

extension PilaDailyPoint {
    public func pilaCliffDetail(isModelFocused: Bool, countFormat: String) -> String? {
        guard cacheCliffs > 0 else { return nil }
        let count = String(format: countFormat, cacheCliffs)
        guard !isModelFocused, cacheCliffCost.isFinite, cacheCliffCost > 0 else { return count }
        return count + " · +" + CurrencyFormatting.formatTabular(cacheCliffCost)
    }
}

public struct PilaTodayEndpointTransitionKey: Hashable, Sendable {
    /// The usage snapshot's inspection key includes metric, period, scope, sources and device.
    public let inspectionKey: String
    public let todayKey: String
    public let scalePeak: Double
    public let isValidCompleteSnapshot: Bool

    public init(inspectionKey: String, todayKey: String, scalePeak: Double, isValidCompleteSnapshot: Bool) {
        self.inspectionKey = inspectionKey
        self.todayKey = todayKey
        self.scalePeak = scalePeak
        self.isValidCompleteSnapshot = isValidCompleteSnapshot
    }

    public static func shouldAnimateTodayEndpoint(
        previous: Self?, current: Self, previousValue: Double, currentValue: Double
    ) -> Bool {
        guard let previous, previous.isValidCompleteSnapshot, current.isValidCompleteSnapshot,
              !current.inspectionKey.isEmpty, previous.inspectionKey == current.inspectionKey,
              !current.todayKey.isEmpty, previous.todayKey == current.todayKey,
              previous.scalePeak.isFinite, previous.scalePeak > 0,
              current.scalePeak.isFinite, current.scalePeak > 0,
              abs(previous.scalePeak - current.scalePeak) <= 1e-9 else { return false }
        // The endpoint is cumulative. Corrections and out-of-scale data snap into place.
        return previousValue.isFinite && currentValue.isFinite
            && previousValue >= 0 && previousValue <= previous.scalePeak
            && currentValue > previousValue && currentValue <= current.scalePeak
    }
}

// MARK: - Fixed-scale calendar columns

public enum PilaDailyColumnState: String, Hashable, Sendable { case value, zero, missing, future }

public struct PilaDailyColumn: Hashable, Sendable {
    public let dayKey: String
    public let dayOfMonth: Int
    public let x, width, heightFraction, hitMinX, hitMaxX: Double
    public let state: PilaDailyColumnState
    public let isPeak, isToday: Bool
    public let value: Double
    public fileprivate(set) var focusedValue = 0.0
    public fileprivate(set) var focusedHeightFraction = 0.0
}

public struct PilaDailyColumnLayout: Hashable, Sendable {
    public let columns: [PilaDailyColumn]
    public let availableWidth, maxValue, activeAverageValue, activeAverageFraction: Double
    public let peakColumn: PilaDailyColumn?
    public let hasFocusedOverlay: Bool
    public let geometryDigest: UInt64
    private let indexByKey: [String: Int]

    public func column(dayKey: String) -> PilaDailyColumn? {
        indexByKey[dayKey].map { columns[$0] }
    }

    public func hitTest(x: Double) -> PilaDailyColumn? {
        guard x.isFinite, x >= 0, x <= availableWidth, !columns.isEmpty else { return nil }
        if x == availableWidth { return columns.last }
        let slotWidth = availableWidth / Double(columns.count)
        var i = min(columns.count - 1, Int(floor(x / slotWidth)))
        // Division may round across an edge by one ULP. Respect the published half-open bounds.
        if x < columns[i].hitMinX { i -= 1 }
        else if x >= columns[i].hitMaxX { i += 1 }
        return columns[i]
    }

    /// Positional focus follows the original input, before sorting or filling calendar gaps.
    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double,
                             focusedValues: [Double]? = nil, fillInternalDayGaps: Bool = true) -> Self {
        let lookup = focusedValues.map {
            Dictionary(zip(slots.map(\.dayKey), $0), uniquingKeysWith: { first, _ in first })
        }
        return build(slots: slots, availableWidth: availableWidth, focusedValuesByDayKey: lookup,
                     fillInternalDayGaps: fillInternalDayGaps)
    }

    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double,
                             focusedValuesByDayKey focus: [String: Double]?, fillInternalDayGaps: Bool = true) -> Self {
        let width = availableWidth.isFinite ? max(0, availableWidth) : 0
        let days = PilaBarcodeLayout.orderedSlots(slots, fillInternalDayGaps: fillInternalDayGaps)
        let pitch = width / Double(max(1, days.count))
        var digest = PilaGeometryDigest()
        digest.combine(width)
        guard !days.isEmpty, pitch * 0.25 > 0 else {
            return Self(columns: [], availableWidth: width, maxValue: 0, activeAverageValue: 0,
                        activeAverageFraction: 0, peakColumn: nil, hasFocusedOverlay: focus != nil,
                        geometryDigest: digest.value, indexByKey: [:])
        }
        let peak = days.map(\.measured).max() ?? 0
        let barWidth = min(14, pitch * 0.68)
        var active = 0, mean = 0.0
        var lookup = [String: Int]()
        let columns = days.enumerated().map { i, day -> PilaDailyColumn in
            let value = day.measured
            let state: PilaDailyColumnState = day.isFuture ? .future : day.isMissing ? .missing : value > 0 ? .value : .zero
            if value > 0 {
                active += 1
                mean += (value - mean) / Double(active)
            }
            let lo = Double(i) * pitch
            let hi = i == days.count - 1 ? width : Double(i + 1) * pitch
            lookup[day.dayKey] = i
            digest.combine(day.dayKey)
            digest.combine(day.dayOfMonth)
            digest.combine(state.rawValue)
            digest.combine(value)
            digest.combine(day.isToday)
            return .init(dayKey: day.dayKey, dayOfMonth: day.dayOfMonth, x: lo + (hi - lo - barWidth) / 2,
                         width: barWidth, heightFraction: peak > 0 ? value / peak : 0,
                         hitMinX: lo, hitMaxX: hi,
                         state: state, isPeak: peak > 0 && value == peak, isToday: day.isToday,
                         value: value)
        }
        let base = Self(columns: columns, availableWidth: width, maxValue: peak, activeAverageValue: mean,
                        activeAverageFraction: peak > 0 ? mean / peak : 0, peakColumn: columns.first(where: \.isPeak),
                        hasFocusedOverlay: false, geometryDigest: digest.value, indexByKey: lookup)
        return focus.map(base.focusing) ?? base
    }

    /// Reuse the same axis, calendar, hit index and bitmap key for all model contributions.
    func focusing(_ values: [String: Double]) -> Self {
        var overlay = columns
        for i in overlay.indices {
            let raw = values[overlay[i].dayKey] ?? 0
            let amount = raw.isFinite ? min(overlay[i].value, max(0, raw)) : 0
            overlay[i].focusedValue = amount
            overlay[i].focusedHeightFraction = maxValue > 0 ? amount / maxValue : 0
        }
        return Self(columns: overlay, availableWidth: availableWidth, maxValue: maxValue,
                    activeAverageValue: activeAverageValue, activeAverageFraction: activeAverageFraction,
                    peakColumn: peakColumn.flatMap { indexByKey[$0.dayKey].map { overlay[$0] } },
                    hasFocusedOverlay: true, geometryDigest: geometryDigest, indexByKey: indexByKey)
    }

    public static func buildYearMonths(year: Int, monthlyValues: [Double], availableWidth: Double,
                                       currentMonth: Int? = nil) -> Self {
        let slots = (1...12).map { month in
            PilaCalendarBarInput(dayKey: AppDate.formatDayKey(year: year, month: month, day: 1),
                dayOfMonth: month, value: month <= monthlyValues.count ? monthlyValues[month - 1] : 0,
                isMissing: month > monthlyValues.count, isFuture: month > (currentMonth ?? 12), isToday: month == currentMonth)
        }
        return build(slots: slots, availableWidth: availableWidth, fillInternalDayGaps: false)
    }
}

// MARK: - Bilateral mechanical aperture

public struct PilaBilateralApertureSlot: Hashable, Sendable {
    public let index: Int
    public let dayKey: String
    public let dayOfMonth: Int
    public let centerX, hitMinX, hitMaxX, channelWidth: Double
    public let state: PilaDailyColumnState
    public let value, openingFraction: Double
    public fileprivate(set) var focusedValue = 0.0
    public fileprivate(set) var focusedOpeningFraction = 0.0
    public let isPeak, isToday: Bool
}

public struct PilaBilateralApertureLayout: Hashable, Sendable {
    public private(set) var slots: [PilaBilateralApertureSlot]
    public let availableWidth, slotPitch, maxValue, activeAverageValue, activeAverageOpeningFraction, activeSpanMaxX: Double
    public let keyLabelIndices: [Int]
    public let geometryDigest: UInt64
    public private(set) var hasFocusedOverlay = false
    public private(set) var focusDigest: UInt64 = 0
    private let indexByKey: [String: Int]
    private let peakIndex, todayIndex: Int?

    public var peakSlot: PilaBilateralApertureSlot? { peakIndex.map { slots[$0] } }
    public var todaySlot: PilaBilateralApertureSlot? { todayIndex.map { slots[$0] } }

    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double,
                             focusedValues: [Double]?, fillInternalDayGaps: Bool = true) -> Self {
        let lookup = focusedValues.map {
            Dictionary(zip(slots.map(\.dayKey), $0), uniquingKeysWith: { first, _ in first })
        }
        return build(slots: slots, availableWidth: availableWidth, focusedValuesByDayKey: lookup,
                     fillInternalDayGaps: fillInternalDayGaps)
    }

    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double,
                             focusedValuesByDayKey: [String: Double]? = nil, fillInternalDayGaps: Bool = true) -> Self {
        // Share calendar gap completion, state precedence, mean and hit intervals with daily columns.
        let calendar = PilaDailyColumnLayout.build(slots: slots, availableWidth: availableWidth,
                                                   fillInternalDayGaps: fillInternalDayGaps)
        let columns = calendar.columns
        let pitch = columns.isEmpty ? 0 : calendar.availableWidth / Double(columns.count)
        let channelWidth = min(6, max(2, pitch * 0.56))
        let peak = columns.firstIndex(where: \.isPeak)
        let today = columns.firstIndex(where: \.isToday)
        let labels = [columns.indices.first, peak, today, columns.indices.last].compactMap { $0 }
        var lookup = [String: Int]()
        let apertures = columns.enumerated().map { index, column in
            lookup[column.dayKey] = index
            return PilaBilateralApertureSlot(index: index, dayKey: column.dayKey, dayOfMonth: column.dayOfMonth,
                centerX: column.hitMinX + (column.hitMaxX - column.hitMinX) / 2,
                hitMinX: column.hitMinX, hitMaxX: column.hitMaxX, channelWidth: channelWidth,
                state: column.state, value: column.value, openingFraction: column.heightFraction,
                isPeak: index == peak, isToday: column.isToday)
        }
        let base = Self(slots: apertures, availableWidth: calendar.availableWidth, slotPitch: pitch,
                        maxValue: calendar.maxValue, activeAverageValue: calendar.activeAverageValue,
                        activeAverageOpeningFraction: calendar.activeAverageFraction,
                        activeSpanMaxX: columns.last(where: { $0.state != .future })?.hitMaxX ?? 0,
                        keyLabelIndices: Set(labels).sorted(), geometryDigest: calendar.geometryDigest,
                        indexByKey: lookup, peakIndex: peak, todayIndex: today)
        return focusedValuesByDayKey.map(base.focusing) ?? base
    }

    public func slot(dayKey: String) -> PilaBilateralApertureSlot? {
        indexByKey[dayKey].map { slots[$0] }
    }

    public func hitTest(x: Double) -> PilaBilateralApertureSlot? {
        guard x.isFinite, x >= 0, x <= availableWidth, !slots.isEmpty else { return nil }
        if x == availableWidth { return slots.last }
        var i = min(slots.count - 1, Int(x / slotPitch))
        // Correct a one-ULP division error against the actual half-open interval.
        if x < slots[i].hitMinX { i -= 1 }
        else if x >= slots[i].hitMaxX { i += 1 }
        return slots[i]
    }

    public func focusing(_ values: [String: Double]) -> Self {
        var overlay = self
        var digest = PilaGeometryDigest()
        digest.combine(geometryDigest)
        for slot in slots {
            let raw = values[slot.dayKey] ?? 0
            let amount = raw.isFinite ? min(slot.value, max(0, raw)) : 0
            overlay.slots[slot.index].focusedValue = amount
            overlay.slots[slot.index].focusedOpeningFraction = maxValue > 0 ? amount / maxValue : 0
            digest.combine(amount)
        }
        overlay.hasFocusedOverlay = true
        overlay.focusDigest = digest.value
        return overlay
    }

    public func openingBounds(for slot: PilaBilateralApertureSlot, midY: Double, maxHalfHeight: Double)
        -> (topY: Double, bottomY: Double) {
        let half = max(0, maxHalfHeight) * slot.openingFraction
        return (midY - half, midY + half)
    }

    public func averageBounds(midY: Double, maxHalfHeight: Double) -> (upperY: Double, lowerY: Double)? {
        guard activeAverageOpeningFraction > 0 else { return nil }
        let half = max(0, maxHalfHeight) * activeAverageOpeningFraction
        return (midY - half, midY + half)
    }

    func innerBlades(for slot: PilaBilateralApertureSlot, midY: Double, maxHalfHeight: Double)
        -> (top: Double, bottom: Double, thickness: Double)? {
        guard let inner = innerShutterBounds(for: slot, midY: midY, maxHalfHeight: maxHalfHeight) else { return nil }
        let bounds = openingBounds(for: slot, midY: midY, maxHalfHeight: maxHalfHeight)
        let half = min(midY - bounds.topY, bounds.bottomY - midY)
        guard half > 0 else { return nil }
        // Scale both the inset and blade on days smaller than a full stroke.
        let inset = min(0.35, half * 0.2)
        let thickness = min(1.3, max(0.85, half * 0.5), half * 0.6)
        let top = min(midY - thickness, max(bounds.topY + inset, inner.upperY - thickness))
        let bottom = max(midY, min(bounds.bottomY - inset - thickness, inner.lowerY))
        return (top, bottom, thickness)
    }

    public func innerShutterBounds(for slot: PilaBilateralApertureSlot, midY: Double, maxHalfHeight: Double)
        -> (upperY: Double, lowerY: Double)? {
        guard hasFocusedOverlay, slot.focusedOpeningFraction > 0 else { return nil }
        let half = max(0, maxHalfHeight) * slot.focusedOpeningFraction
        return (midY - half, midY + half)
    }
}

// MARK: - Token area matrix

public struct PilaTokenMatrixCell: Hashable, Sendable {
    public let rowIndex, colIndex: Int
    public let modelId: String
    public let channel: TokenChannel
    public let value: Int
    public let radiusNorm, shareOfRow, shareOfColumn, shareOfTotal: Double
    public let isTinyNonZero, isZero: Bool
}

public struct PilaTokenMatrixRow: Hashable, Sendable {
    public let index: Int
    public let id, label, shortCode: String
    public let focusTarget: ModelFocusTarget
    public let totalTokens: Int
    public let shareOfTotal: Double
    public let cells: [PilaTokenMatrixCell]
}

public struct PilaTokenMatrixColumn: Hashable, Sendable {
    public let index: Int
    public let channel: TokenChannel
    public let totalTokens: Int
    public let shareOfTotal: Double
}

public struct PilaTokenMatrixLayout: Hashable, Sendable {
    public static let tinyNonZeroRadiusThreshold = 0.14
    public let rows: [PilaTokenMatrixRow]
    public let columns: [PilaTokenMatrixColumn]
    public let totalTokens, maxCellValue: Int
    public let inputCacheHitPercent: Double?
    public let geometryDigest: UInt64

    public func cell(row: Int, col: Int) -> PilaTokenMatrixCell? {
        guard rows.indices.contains(row), columns.indices.contains(col) else { return nil }
        return rows[row].cells[col]
    }

    public static func build(models: [ModelUsage]) -> Self {
        let entries = InstrumentMath.tokenFlowDisplayEntries(models: models, maxModels: 6)
        let channels = TokenChannel.allCases
        let counts = entries.map { entry in
            channels.map { channel -> Int in
                switch channel {
                case .cacheRead: return max(0, entry.usage.cacheRead)
                case .input: return max(0, entry.usage.inputTokens)
                case .output: return max(0, entry.usage.outputTokens)
                case .cacheWrite: return max(0, entry.usage.cacheWrite)
                }
            }
        }
        let peak = counts.joined().max() ?? 0
        let totals = channels.indices.map { col in counts.reduce(0) { $0 + $1[col] } }
        let total = totals.reduce(0, +)
        func share(_ count: Int, _ denominator: Int) -> Double {
            denominator > 0 ? Double(count) / Double(denominator) : 0
        }
        let columns = channels.enumerated().map { col, channel in
            PilaTokenMatrixColumn(index: col, channel: channel, totalTokens: totals[col], shareOfTotal: share(totals[col], total))
        }
        var digest = PilaGeometryDigest()
        let rows = entries.enumerated().map { row, entry -> PilaTokenMatrixRow in
            let sum = counts[row].reduce(0, +)
            let id = entry.usage.id
            digest.combine(id)
            let cells = channels.enumerated().map { col, channel -> PilaTokenMatrixCell in
                let value = counts[row][col]
                digest.combine(value)
                let radius = sqrt(share(value, peak))
                return .init(rowIndex: row, colIndex: col, modelId: id, channel: channel, value: value,
                             radiusNorm: radius, shareOfRow: share(value, sum), shareOfColumn: share(value, totals[col]),
                             shareOfTotal: share(value, total), isTinyNonZero: value > 0 && radius < tinyNonZeroRadiusThreshold,
                             isZero: value == 0)
            }
            return .init(index: row, id: id, label: entry.usage.name, shortCode: entry.focusTarget.shortCode,
                         focusTarget: entry.focusTarget, totalTokens: sum, shareOfTotal: share(sum, total), cells: cells)
        }
        let hit = UsageTelemetryLogic.cacheHitPercent(input: totals[TokenChannel.input.rawValue],
                                                       cacheRead: totals[TokenChannel.cacheRead.rawValue])
        return Self(rows: rows, columns: columns, totalTokens: total, maxCellValue: peak,
                    inputCacheHitPercent: hit, geometryDigest: digest.value)
    }
}

// MARK: - Chromatic halftone mist

public struct PilaLiveMistBead: Hashable, Sendable {
    public let sampleIndex: Int
    public let xNorm, valueNorm, rampMix: Double
    public let isLatest: Bool
}

public struct PilaLiveMistDot: Hashable, Sendable {
    public let x, y, diameter, density: Double
    public let chromaticOpacity, rampMix, mintSpillOpacity: Double
}

public struct PilaLiveHalftoneMistLayout: Hashable, Sendable {
    public let samples, slopes: [Double]
    public let currentTPS, peakSampleTPS, mintSpillRadiusPt: Double
    public let isActive: Bool
    public var isFlat: Bool { !isActive }
    public let frontierSampleCount, frontierStartIndex: Int
    public let frontierBeads: [PilaLiveMistBead]
    public let geometryDigest: UInt64

    public static func build(snapshot: LiveTPSSnapshot, isStale: Bool = false, capacity: Int = 20,
                             frontierSampleCount: Int = 4, mintSpillRadiusPt: Double = 16) -> Self {
        func rate(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        let snapshot = isStale ? .idle : snapshot.pilaPresentation
        let samples = snapshot.sparkline.suffix(min(20, max(1, capacity))).map(rate)
        let peak = samples.max() ?? 0
        let current = rate(snapshot.currentTPS)
        // A single positive observation is a bead at the right edge with a constant crest.
        let active = snapshot.isWorking && !snapshot.isPrefillThinking && current > 0 && peak > 0
        let count = min(20, max(1, frontierSampleCount))
        let start = max(0, samples.count - count)
        let spill = min(16, max(12, mintSpillRadiusPt))
        var slopes = Array(repeating: 0.0, count: samples.count)
        for j in samples.indices.dropFirst().dropLast() {
            let a = samples[j] - samples[j - 1]
            let b = samples[j + 1] - samples[j]
            guard a != 0, b != 0, a.sign == b.sign else { continue }
            // Harmonic mean 2ab/(a+b), factored to avoid overflow at extreme finite rates.
            let small = abs(a) < abs(b) ? a : b
            let large = abs(a) < abs(b) ? b : a
            slopes[j] = small / (0.5 + 0.5 * (small / large))
        }
        let last = samples.count - 1
        var beads: [PilaLiveMistBead] = []
        var digest = PilaGeometryDigest()
        digest.combine(active)
        // Flat artwork has no dependency on the stale history or readout.
        if active {
            beads.reserveCapacity(samples.count - start)
            for i in start..<samples.count {
                let x = last > 0 ? Double(i) / Double(last) : 1
                let mix = ramp(Double(i), start: start, count: count)
                beads.append(PilaLiveMistBead(sampleIndex: i, xNorm: x, valueNorm: samples[i] / peak,
                                             rampMix: mix, isLatest: i == last))
            }
            digest.combine(count)
            digest.combine(spill)
            for sample in samples { digest.combine(sample) }
        }
        return Self(samples: samples, slopes: slopes, currentTPS: current, peakSampleTPS: peak,
                    mintSpillRadiusPt: spill, isActive: active, frontierSampleCount: count, frontierStartIndex: start,
                    frontierBeads: beads, geometryDigest: digest.value)
    }

    public func interpolatedRate(atSamplePosition t: Double) -> Double {
        guard isActive else { return 0 }
        let last = samples.count - 1
        let position = min(Double(last), max(0, t))
        let i = Int(position)
        let u = position - Double(i)
        guard i < last, u > 0 else { return samples[i] }
        let y0 = samples[i], y1 = samples[i + 1]
        let blend = u * u * (3 - 2 * u)
        let tangent = (1 - u) * slopes[i] - u * slopes[i + 1]
        let value = (1 - blend) * y0 + blend * y1 + u * (1 - u) * tangent
        // Enforce the closed interval even at floating-point rounding boundaries.
        return min(max(y0, y1), max(min(y0, y1), value))
    }

    public func normalizedCrest(atNormalizedX xNorm: Double) -> Double {
        guard isActive else { return 0 }
        let t = min(1, max(0, xNorm)) * Double(samples.count - 1)
        return min(1, max(0, interpolatedRate(atSamplePosition: t) / peakSampleTPS))
    }

    private static func ramp(_ t: Double, start: Int, count: Int) -> Double {
        min(1, max(0, (t - Double(start)) / Double(max(1, count - 1))))
    }

    public func frontierChromaticWeight(atSamplePosition t: Double) -> (fade: Double, rampMix: Double) {
        guard isActive else { return (0, 0) }
        let fade = min(1, max(0, (t - Double(frontierStartIndex - 1)) / 0.95))
        return (fade, Self.ramp(t, start: frontierStartIndex, count: frontierSampleCount))
    }

    public func mintSpillWeight(distancePt: Double) -> Double {
        guard isActive else { return 0 }
        return min(1, max(0, (mintSpillRadiusPt - distancePt) / 7))
    }

    /// Includes the last partial row and column for clipping at the die-cut edges.
    public func sampleGrid(width: Double, height: Double, pitch: Double = 5.2) -> [PilaLiveMistDot] {
        guard width > 0, height > 0, pitch > 0, pitch.isFinite else { return [] }
        let columns = ceil(width / pitch) + 1
        let rows = ceil(height / pitch) + 1
        // Reject unrenderable grids before converting to Int or allocating the field.
        guard columns * rows <= 1_000_000 else { return [] }
        let xEnd = width - 12
        let yEnd = height * (0.91 - 0.77 * normalizedCrest(atNormalizedX: 1))
        var dots = [PilaLiveMistDot]()
        dots.reserveCapacity(Int(columns) * Int(rows))
        for col in 0..<Int(columns) {
            let x = 0.8 + Double(col) * pitch
            let xNorm = xEnd > 4 ? min(1, max(0, (x - 4) / (xEnd - 4))) : 1
            let t = xNorm * Double(max(0, samples.count - 1))
            let v = normalizedCrest(atNormalizedX: xNorm)
            let crest = height * (0.91 - 0.77 * v)
            let weight = frontierChromaticWeight(atSamplePosition: t)
            for row in 0..<Int(rows) {
                let y = Double(row) * pitch
                let dy = y - crest
                let dist = dy / (dy < 0 ? 13 + 5 * v : 19 + 14 * v)
                let density = (0.73 + 0.27 * v) * exp(-0.5 * dist * dist)
                let halo = weight.fade > 0 && x <= xEnd + 1 ? weight.fade * exp(-pow(dy / 9, 2)) : 0
                let spill = isActive && abs(x - xEnd) < mintSpillRadiusPt
                    ? mintSpillWeight(distancePt: hypot(x - xEnd, y - yEnd)) : 0
                dots.append(.init(x: x, y: y, diameter: 0.96 + 3.85 * density, density: density,
                                  chromaticOpacity: halo, rampMix: weight.rampMix, mintSpillOpacity: 0.96 * spill))
            }
        }
        return dots
    }
}

// MARK: - Independent throughput and session topology

public struct PilaThroughputBar: Hashable, Sendable {
    public let index: Int
    public let tps, heightFraction: Double
    public let isFrontier: Bool
}

public struct PilaThroughputBarsLayout: Hashable, Sendable {
    public let bars: [PilaThroughputBar]
    public let capacity: Int
    public let currentTPS, peakTPS, maxBarTPS: Double
    public let frontierIndex: Int?
    public let isWorking, isPrefillThinking, isObserved, isFilteredScope: Bool
    public let geometryDigest: UInt64

    public static func build(snapshot: LiveTPSSnapshot, isFilteredScope: Bool = false, capacity: Int = 20) -> Self {
        let snapshot = snapshot.pilaPresentation
        func rate(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        let limit = min(20, max(1, capacity))
        let current = rate(snapshot.currentTPS)
        let generating = snapshot.isWorking && !snapshot.isPrefillThinking && current > 0
        let samples = snapshot.sparkline.suffix(limit).map(rate)
        let peak = samples.max() ?? 0
        let frontier = generating && (samples.last ?? 0) > 0 ? samples.count - 1 : nil
        var digest = PilaGeometryDigest()
        digest.combine(limit)
        let bars = samples.enumerated().map { index, tps in
            digest.combine(tps)
            return PilaThroughputBar(index: index, tps: tps, heightFraction: peak > 0 ? tps / peak : 0,
                                     isFrontier: index == frontier)
        }
        return Self(bars: bars, capacity: limit, currentTPS: current, peakTPS: rate(snapshot.peakTPS),
                    maxBarTPS: peak, frontierIndex: frontier, isWorking: snapshot.isWorking,
                    isPrefillThinking: snapshot.isPrefillThinking, isObserved: peak > 0,
                    isFilteredScope: isFilteredScope, geometryDigest: digest.value)
    }
}

public struct PilaTopologyNode: Hashable, Sendable {
    public let rowKey: LiveRowKey?
    public let label: String
    public let source: AgentSource
    public let statusTone: PilaLiveStatusTone
    public let isCrossSource: Bool
    public let childSessionKey: SessionKey?
    public let round: Int?
}

public struct PilaTopologyTrack: Hashable, Sendable {
    public let id: SessionKey
    public let rootRowKey: LiveRowKey?
    public let rootLabel: String
    public let rootSource: AgentSource
    public let rootTone: PilaLiveStatusTone
    public let branches: [PilaTopologyNode]
    public let swarmWorkerCount: Int
    public let isPassthroughCluster: Bool
}

public struct PilaTopologyStripLayout: Hashable, Sendable {
    public let tracks: [PilaTopologyTrack]
    public var shouldShowTopology: Bool { !tracks.isEmpty }
    public let attentionCount, totalActiveRoots: Int
    public let geometryDigest: UInt64

    public static func build(projection: LiveProjection, titlesByKey: [SessionKey: String] = [:]) -> Self {
        let titles = PilaLivePathInput(projection: projection, titlesByKey: titlesByKey)
        var tracks = [PilaTopologyTrack]()
        var digest = PilaGeometryDigest()

        func appendTrack(_ session: SessionInfo, title: String, tone: PilaLiveStatusTone,
                         items: [DelegationItem], relay: Bool) {
            let workers = relay ? 0 : session.swarmWorkerCount
            guard workers > 0 || !items.isEmpty else { return }
            digest.combine(relay)
            digest.combine(session.source.rawValue)
            digest.combine(tone.rawValue)
            digest.combine(workers)
            digest.combine(items.count)
            let branches = items.map { item in
                let status = PilaLiveStatusTone.tone(item)
                digest.combine(item.childSource.rawValue)
                digest.combine(status.rawValue)
                digest.combine(item.round)
                return PilaTopologyNode(rowKey: .delegation(item.key), label: titles.delegationTitle(for: item),
                                        source: item.childSource, statusTone: status,
                                        isCrossSource: session.source != item.childSource,
                                        childSessionKey: item.childSessionKey, round: item.round)
            }
            tracks.append(.init(id: session.sessionKey, rootRowKey: relay ? nil : .root(session.sessionKey),
                                rootLabel: title, rootSource: session.source, rootTone: tone, branches: branches,
                                swarmWorkerCount: workers, isPassthroughCluster: relay))
        }

        let groups = projection.attentionGroups + projection.workspaceSections.flatMap(\.groups)
        for group in groups {
            var items = group.allChildren
            if let orphan = group.orphanDelegation, !items.contains(where: { $0.key == orphan.key }) {
                items.append(orphan)
            }
            let state = group.originalParentState
            let tone: PilaLiveStatusTone = state.hasError ? .error :
                state.status == .waiting || state.isStalled ? .waiting :
                state.status == .busy ? .running : group.isDoneUnseen ? .done : .idle
            appendTrack(group.session, title: titles.title(for: group), tone: tone, items: items, relay: false)
        }

        // A filtered parent may have children in both attention and workspace sections.
        // Preserve first appearance and never expose a clickable filtered root.
        let relays = projection.attentionPassthroughRows + projection.workspaceSections.flatMap(\.passthroughRows)
        let clusters = Dictionary(grouping: relays, by: \.parentSessionKey)
        var visited = Set<SessionKey>()
        for row in relays where visited.insert(row.parentSessionKey).inserted {
            let items = clusters[row.parentSessionKey]?.map(\.item) ?? []
            appendTrack(row.parentSession, title: row.viaSource.displayName, tone: .idle, items: items, relay: true)
        }
        return Self(tracks: tracks, attentionCount: projection.filterCounts.waiting,
                    totalActiveRoots: projection.filteredLiveCount, geometryDigest: digest.value)
    }
}

public struct PilaLiveOverviewLayout: Hashable, Sendable {
    public let throughput: PilaThroughputBarsLayout
    public let topology: PilaTopologyStripLayout
    public var geometryDigest: UInt64 {
        var digest = PilaGeometryDigest()
        digest.combine(throughput.geometryDigest)
        digest.combine(topology.geometryDigest)
        return digest.value
    }

    public init(throughput: PilaThroughputBarsLayout, topology: PilaTopologyStripLayout) {
        self.throughput = throughput
        self.topology = topology
    }
}

// MARK: - Recorded replay phases

public struct PilaReplayPhaseRulerLayout: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case ttft, decode, tool, gateWait
    }

    public struct Segment: Hashable, Sendable {
        public let kind: Kind
        public let seconds, share: Double
        public let firstTickIndex, tickCount: Int
    }

    public let recordedTotalSec: Double
    public let tickBudget: Int
    public let segments: [Segment]
    public let digest: UInt64

    public static func build(
        ttftSec: Double, decodeSec: Double, toolSec: Double, gateWaitSec: Double,
        isSyntheticTrack: Bool, tickBudget: Int = 28
    ) -> Self? {
        guard !isSyntheticTrack else { return nil }
        let inputs: [(Kind, Double)] = [
            (.ttft, ttftSec), (.decode, decodeSec), (.tool, toolSec), (.gateWait, gateWaitSec)
        ]
        var phases: [(kind: Kind, seconds: Double)] = []
        var total = 0.0
        for (kind, seconds) in inputs where seconds.isFinite && seconds > 0 {
            phases.append((kind, seconds))
            total += seconds
        }
        guard phases.count >= 2, total.isFinite else { return nil }

        let budget = min(32, max(24, tickBudget))
        let drawable = budget - (phases.count - 1)
        // Guarantee each phase one tick. Allocate the rest to the largest
        // shortfall from its full quota, breaking ties in recorded phase order.
        var counts = [Int](repeating: 1, count: phases.count)
        var quotas: [Double] = []
        for phase in phases {
            quotas.append(phase.seconds / total * Double(drawable))
        }
        for _ in phases.count..<drawable {
            var best = 0
            for i in 1..<phases.count {
                if quotas[i] - Double(counts[i]) > quotas[best] - Double(counts[best]) {
                    best = i
                }
            }
            counts[best] += 1
        }

        var digest = PilaGeometryDigest()
        digest.combine(budget)
        var segments: [Segment] = []
        var start = 0
        for i in phases.indices {
            let phase = phases[i]
            let segment = Segment(kind: phase.kind, seconds: phase.seconds, share: phase.seconds / total,
                                  firstTickIndex: start, tickCount: counts[i])
            segments.append(segment)
            start += counts[i] + 1
            digest.combine(phase.kind.rawValue)
            digest.combine(phase.seconds)
            digest.combine(counts[i])
        }
        return Self(recordedTotalSec: total, tickBudget: budget, segments: segments, digest: digest.value)
    }
}

// MARK: - Civil time grids

public struct PilaTimeNowMarkerLayout: Hashable, Sendable {
    public let fraction, clampedLabelFraction: Double
    public let clockLabel: String
    public let hiddenFixedTicks: Set<Int>

    public static func build(
        dayKey: String, todayKey: String, now: Date, calendar: Calendar = AppDate.gregorian,
        axisWidth: Double = 296
    ) -> Self? {
        guard dayKey == todayKey, !todayKey.isEmpty, now.timeIntervalSince1970.isFinite,
              axisWidth.isFinite, axisWidth >= 30 else { return nil }
        let time = calendar.dateComponents([.hour, .minute], from: now)
        guard let hour = time.hour, let minute = time.minute else { return nil }
        // The tape is a civil clock, even on days with 23 or 25 elapsed hours.
        let fraction = Double(hour * 60 + minute) / 1440
        let label = String(format: "%02d:%02d", hour, minute)
        // 9pt monospaced labels reserve 15pt and 6pt on either side of
        // their centers. Compare the actual edge-clamped centers with a 3pt gap.
        let labelHalfWidth = 15.0
        let tickHalfWidth = 6.0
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
                         normalizedIntensity: Double(sum) / Double(max(1, peak)), containingInterval: containing[index],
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

public struct PilaTimeMonthGridLayout: Hashable, Sendable {
    public let year, month: Int
    public let columnCount = 7, rowCount = 6
    public let cells: [PilaTimeMonthCell]
    public let weekTotals: [Int]
    public let activeDayCount, elapsedDayCount, monthTotalSeconds: Int
    public let geometryDigest: UInt64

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
