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
