import Foundation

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

// MARK: - Daily readouts and snapshot transitions

/// PilaDailySeries.days already indexes the original records, including their
/// cliff estimates. Keep a single source of truth for hover and VoiceOver.
public typealias PilaDailyPoint = DailyUsage

extension PilaDailyPoint {
    public func pilaCliffDetail(isModelFocused: Bool, countFormat: String) -> String? {
        guard cacheCliffs > 0 else { return nil }
        let count = String(format: countFormat, cacheCliffs)
        return Self.pilaCliffDetail(count, cost: isModelFocused ? 0 : cacheCliffCost)
    }

    static func pilaCliffDetail(_ count: String, cost: Double) -> String {
        guard cost.isFinite, cost > 0 else { return count }
        return count + " · +" + CurrencyFormatting.formatTabular(cost)
    }
}

/// G5 micro footers keep both phrases intact, including the numeric suffix.
struct PilaUsageFooterMetrics: Equatable, Sendable {
    let stacked: Bool
    var height: Double { stacked ? 28 : 14 }
    var cacheStripHeight: Double { 40 + 17 + 8 + 9 + 8 + height }

    init(leftWidth: Double, rightWidth: Double) {
        stacked = leftWidth + 12 + rightWidth > 352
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

// MARK: - Page scope and attribution

struct PilaUsageScope: Equatable, Sendable {
    let selection: UsagePeriodScope
    let disabledOptions: Set<UsagePeriodScope>

    init(_ selected: UsagePeriodScope?) {
        selection = selected ?? .month
        disabledOptions = selected == nil ? [.today, .week] : []
    }

    func activeKeys(today: String) -> Set<String> {
        switch selection {
        case .month: return []
        case .today: return [today]
        case .week: return Set(ScanCalendarIdentity.weekDayKeys(containingDayKey: today))
        }
    }
}

extension PilaBarcodeLayout {
    var costPeakAccentIndex: Int? {
        guard mode == .bilateral, let peakSlot else { return nil }
        return solidSlot(at: peakSlot.index)?.index
    }
}

enum PilaWorkspaceAttribution: Equatable, Sendable {
    case knownSources, selectedShare(Double), none

    init(workspaces: [WorkspaceUsage], selected: String?, totalCost: Double, breakdown: UsageSourceBreakdown?) {
        if breakdown?.workspaceSharesAreApproximate == true || breakdown?.workspaceAttributionIsTop5Truncated == true {
            self = .knownSources
        } else if let selected, let item = workspaces.first(where: { $0.name == selected }),
                  totalCost.isFinite, totalCost > 0, item.cost.isFinite, item.cost >= 0 {
            self = .selectedShare(item.cost / totalCost)
        } else {
            self = .none
        }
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

    public func accentCell(focusedRowIndex: Int? = nil) -> PilaTokenMatrixCell? {
        // Column-major traversal preserves the first maximum in channel, then row order.
        var best: PilaTokenMatrixCell?
        for column in columns {
            for row in rows where focusedRowIndex == nil || row.index == focusedRowIndex {
                let cell = row.cells[column.index]
                guard !cell.isZero, !cell.isTinyNonZero, cell.value > (best?.value ?? 0) else { continue }
                best = cell
            }
        }
        return best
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

enum PilaTokenMatrixHoverTarget: Equatable, Sendable {
    case row(Int)
    case column(Int)
    case cell(row: Int, col: Int)

    var rowIndex: Int? {
        switch self {
        case .row(let row), .cell(let row, _): return row
        case .column: return nil
        }
    }

    var columnIndex: Int? {
        switch self {
        case .column(let col), .cell(_, let col): return col
        case .row: return nil
        }
    }

    func includes(row: Int, col: Int) -> Bool {
        (rowIndex ?? row) == row && (columnIndex ?? col) == col
    }
}

/// The hit bands, keyboard cursor and drawing use the same measured geometry.
struct PilaMatrixMetrics: Equatable, Sendable {
    let count: Int
    let nameWidth, pitch, header: Double
    let totalWidth = 52.0
    let rowHeight = 19.0
    let footer = 34.0
    var height: Double { rowHeight * Double(count) }
    var fullHeight: Double { header + height + footer }

    init(count: Int, longestName: Double, longestHeader: Double) {
        self.count = count
        nameWidth = min(110, max(72, ceil(longestName)))
        pitch = (352 - nameWidth - totalWidth) / 4
        header = longestHeader > pitch ? 34 : 17
    }

    func hit(x: Double, y: Double) -> PilaTokenMatrixHoverTarget? {
        guard count > 0, x >= 0, x < 352, y >= 0, y < fullHeight else { return nil }
        let inRows = y >= header && y < header + height
        let row = Int((y - header) / rowHeight)
        guard x >= nameWidth, x < 352 - totalWidth else { return inRows ? .row(row) : nil }
        let col = Int((x - nameWidth) / pitch)
        return inRows ? .cell(row: row, col: col) : .column(col)
    }

    func move(from target: PilaTokenMatrixHoverTarget?, rows: Int = 0, columns: Int = 0,
              steps: Int = 0) -> PilaTokenMatrixHoverTarget? {
        guard count > 0 else { return nil }
        let row = min(count - 1, max(0, (target?.rowIndex ?? 0) + rows))
        let col = min(3, max(0, (target?.columnIndex ?? 0) + columns))
        let index = min(count * 4 - 1, max(0, row * 4 + col + steps))
        return .cell(row: index / 4, col: index % 4)
    }
}

extension PilaTokenMatrixLayout {
    func focusTarget(at target: PilaTokenMatrixHoverTarget) -> ModelFocusTarget? {
        guard let i = target.rowIndex, rows.indices.contains(i) else { return nil }
        return rows[i].focusTarget
    }
}
