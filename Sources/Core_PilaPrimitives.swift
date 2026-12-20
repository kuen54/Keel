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
        var days = slots.sorted { $0.dayOfMonth < $1.dayOfMonth }
        // Complete internal gaps for sparse inputs. Preserve explicit shorter periods.
        if let first = days.first, let last = days.last, first.dayOfMonth >= 1, last.dayOfMonth <= 31,
           last.dayOfMonth - first.dayOfMonth + 1 > days.count,
           let date = AppDate.parseDayKeyComponents(first.dayKey, minYear: 1, maxYear: 9999) {
            let supplied = Dictionary(days.map { ($0.dayOfMonth, $0) }, uniquingKeysWith: { a, _ in a })
            days = (first.dayOfMonth...last.dayOfMonth).map { day in
                supplied[day] ?? .init(dayKey: AppDate.formatDayKey(year: date.year, month: date.month, day: day),
                                       dayOfMonth: day, value: 0, isMissing: true)
            }
        }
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
        return max(0, min(interval.endSec, (hour + 1) * 3600) - max(interval.startSec, hour * 3600))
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
        var duration: String { seconds == 0 ? "0m" : TimeLogic.formatDurationShort(seconds) }
    }

    func readout(intervals: [ActiveInterval], dayTotal: Int, weekLongest: Int, peakHour: Bool) -> Readout {
        let interval = Self.interval(in: intervals, hour: hour)
        let seconds = interval?.durationSeconds ?? (hour == nil ? dayTotal : 0)
        let peak = interval != nil && seconds > 0 && (seconds == weekLongest || (hour != nil && peakHour))
        return Readout(interval: interval, seconds: seconds, isPeak: peak)
    }
}

// MARK: - Monday-first year grid

public struct PilaYearHalftoneCell: Hashable, Sendable {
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
        let candidates = p.orderedRowKeys.compactMap { row -> Candidate? in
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
        }.sorted { a, b in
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
