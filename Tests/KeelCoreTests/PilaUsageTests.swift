import Foundation
import Testing
@testable import KeelCore

extension PilaPrimitivesTests {
    @Test("Year barcode caps visual width and preserves the full hit area")
    func yearBarcode() {
        let slots = (1...12).map { PilaCalendarBarInput(dayKey: AppDate.formatDayKey(year: 2026, month: $0, day: 1),
                                                       dayOfMonth: $0, value: Double($0)) }
        let bars = PilaBarcodeLayout.build(slots: slots, availableWidth: 368)
        var edge = 0.0
        for bar in bars {
            #expect(bar.width > 0 && bar.width <= 14)
            #expect(abs(bar.x + bar.width / 2 - (bar.hitMinX + bar.hitMaxX) / 2) < 1e-8)
            #expect(bar.hitMinX == edge)
            #expect(PilaBarcodeLayout.hitTest(x: edge, bars: bars) == bar)
            #expect(PilaBarcodeLayout.hitTest(x: bar.hitMaxX.nextDown, bars: bars) == bar)
            edge = bar.hitMaxX
        }
        #expect(edge == 368)
    }

    @Test("Real calendar slots conserve width and contiguous hit intervals")
    func barcodes() {
        for (month, count) in [("2026-02", 28), ("2024-02", 29), ("2026-04", 30), ("2026-01", 31)] {
            for width in [0.1, 137.3, 368] {
                let slots = (1...count).map { day in
                    PilaCalendarBarInput(dayKey: month + String(format: "-%02d", day), dayOfMonth: day,
                                         value: day == 7 ? 9 : 2, isMissing: day == 1,
                                         isFuture: day > 14, isToday: day == 14)
                }
                let bars = PilaBarcodeLayout.build(slots: slots.reversed(), availableWidth: width)
                #expect(bars.map(\.dayKey) == slots.map(\.dayKey))
                #expect(bars.filter(\.isPeak).map(\.dayOfMonth) == [7])
                #expect(bars[0].isMissing && bars[13].isToday && bars[14].isFuture)
                #expect(bars[0].alpha != bars[14].alpha)
                var edge = 0.0
                for bar in bars {
                    #expect(bar.hitMinX == edge)
                    #expect(bar.x >= edge && bar.width > 0 && bar.x + bar.width <= bar.hitMaxX)
                    #expect(abs(2 * bar.x + bar.width - bar.hitMinX - bar.hitMaxX) < 1e-9)
                    #expect(PilaBarcodeLayout.hitTest(x: edge, bars: bars) == bar)
                    #expect(PilaBarcodeLayout.hitTest(x: bar.hitMaxX.nextDown, bars: bars) == bar)
                    edge = bar.hitMaxX
                }
                #expect(edge == width)
                #expect(PilaBarcodeLayout.hitTest(x: width, bars: bars) == bars.last)
                #expect(PilaBarcodeLayout.hitTest(x: width.nextUp, bars: bars) == nil)
                #expect(PilaBarcodeLayout.hitTest(x: .nan, bars: bars) == nil)
            }
        }
    }

    @Test("Sparse input, uniform, zero and invalid values preserve positions")
    func sparse() {
        func slot(_ day: Int, _ value: Double) -> PilaCalendarBarInput {
            .init(dayKey: String(format: "2026-01-%02d", day), dayOfMonth: day, value: value)
        }
        let sparse = PilaBarcodeLayout.build(slots: [slot(1, 2), slot(31, 7)], availableWidth: 310)
        #expect(sparse.count == 31)
        #expect(sparse.filter(\.isMissing).count == 29)
        #expect(sparse.last?.hitMinX == 300)
        for value in [0, -1, 2, Double.nan, .infinity, .greatestFiniteMagnitude] {
            let bars = PilaBarcodeLayout.build(slots: (1...31).map { slot($0, value) }, availableWidth: 310)
            #expect(bars.map(\.dayKey) == sparse.map(\.dayKey))
            #expect(Set(bars.map(\.width)).count == 1)
            #expect(bars.allSatisfy { $0.width > 0 && $0.alpha.isFinite && $0.normalizedValue.isFinite })
            #expect(bars.allSatisfy { $0.normalizedValue == (value.isFinite && value > 0 ? 1 : 0) })
        }
        for width in [0, -1, Double.infinity, .nan] {
            #expect(PilaBarcodeLayout.build(slots: [slot(1, 1)], availableWidth: width).isEmpty)
        }
    }
}

extension PilaFoundationTests {
    @Test func dailyColumns() {
        for (month, count) in [("2026-02", 28), ("2024-02", 29), ("2026-04", 30), ("2026-01", 31)] {
            let slots = (1...count).map { day in
                PilaCalendarBarInput(dayKey: month + String(format: "-%02d", day), dayOfMonth: day,
                                     value: Double(day), isFuture: day > 3, isToday: day == 3)
            }
            for width in [0.1, 137.3, 368.0] {
                let layout = PilaDailyColumnLayout.build(slots: slots.reversed(), availableWidth: width)
                #expect(layout.columns.count == count)
                #expect(Set(layout.columns.map(\.width)).count == 1)
                #expect(layout.maxValue == 3 && layout.activeAverageValue == 2)
                #expect(layout.activeAverageFraction == 2.0 / 3)
                #expect(layout.peakColumn?.dayOfMonth == 3 && layout.peakColumn?.isToday == true)
                #expect(layout.columns.last?.state == .future && layout.columns.last?.heightFraction == 0)
                #expect(layout.geometryDigest == PilaDailyColumnLayout.build(slots: slots, availableWidth: width).geometryDigest)
                for col in layout.columns {
                    #expect(layout.hitTest(x: col.hitMinX) == col)
                    #expect(layout.hitTest(x: col.hitMaxX.nextDown) == col)
                }
                #expect(layout.hitTest(x: width) == layout.columns.last)
                for x in [-1, width.nextUp, .nan, .infinity] { #expect(layout.hitTest(x: x) == nil) }
            }
        }
        func slot(_ day: Int, _ value: Double) -> PilaCalendarBarInput {
            .init(dayKey: "2026-04-0\(day)", dayOfMonth: day, value: value)
        }
        let sparse = [slot(4, 10), slot(1, 5), slot(3, 0)]
        let layout = PilaDailyColumnLayout.build(slots: sparse, availableWidth: 310, focusedValues: [2, 7, 1])
        #expect(layout.hasFocusedOverlay)
        #expect(layout.columns.map(\.state) == [.value, .missing, .zero, .value])
        #expect(layout.columns.map(\.heightFraction) == [0.5, 0, 0, 1])
        #expect(layout.columns.map(\.focusedHeightFraction) == [0.5, 0, 0, 0.2])
        #expect(layout == PilaDailyColumnLayout.build(slots: sparse, availableWidth: 310,
            focusedValuesByDayKey: ["2026-04-01": 5, "2026-04-04": 2]))
        #expect(layout.geometryDigest == PilaDailyColumnLayout.build(slots: sparse, availableWidth: 310).geometryDigest)
        for model in 1...6 {
            let plot = PilaDailyColumnLayout.build(slots: sparse, availableWidth: 310, focusedValues: [Double(model)])
            #expect(plot.geometryDigest == layout.geometryDigest)
        }
        let zero = PilaDailyColumnLayout.build(slots: [slot(1, 0), slot(2, .nan)], availableWidth: 50)
        #expect(zero.peakColumn == nil && zero.activeAverageFraction == 0)
        let months = PilaDailyColumnLayout.buildYearMonths(year: 2026, monthlyValues: Array(repeating: 1, count: 12),
                                                           availableWidth: 368, currentMonth: 7)
        #expect(months.columns.map(\.dayOfMonth) == Array(1...12))
        #expect(months.columns.last?.dayKey == "2026-12-01" && months.columns.last?.state == .future)
        #expect(months.peakColumn?.dayOfMonth == 1)
        let emptyMonths = PilaDailyColumnLayout.buildYearMonths(year: 2026, monthlyValues: Array(repeating: 0, count: 12),
                                                                availableWidth: 368, currentMonth: 7)
        for col in emptyMonths.columns {
            let hit = emptyMonths.hitTest(x: col.x + col.width / 2)
            #expect(hit?.state == (col.dayOfMonth <= 7 ? .zero : .future))
        }
    }

    @Test func matrix() throws {
        let models = (1...8).map { n in
            ModelUsage(id: "m\(n)", name: "M\(n)", cost: Double(9 - n), messages: 2,
                       inputTokens: 100, outputTokens: 1, cacheRead: n * 1000)
        }
        let layout = PilaTokenMatrixLayout.build(models: models)
        #expect(layout.rows.count == 6 && layout.columns.map(\.channel) == TokenChannel.allCases)
        #expect(layout.rows.prefix(5).map(\.id) == ["m8", "m7", "m6", "m5", "m4"])
        let other = try #require(layout.rows.last)
        #expect(other.focusTarget.memberIds == ["m1", "m2", "m3"])
        #expect(other.totalTokens == 6303)
        #expect(layout.maxCellValue == 8000)
        #expect(layout.totalTokens == models.reduce(0) { $0 + $1.totalTokens })
        #expect(layout.totalTokens == layout.columns.reduce(0) { $0 + $1.totalTokens })
        #expect(layout.inputCacheHitPercent == UsageTelemetryLogic.cacheHitPercent(input: 800, cacheRead: 36000))
        #expect(layout.inputCacheHitPercent != layout.columns[0].shareOfTotal * 100)
        for cell in layout.rows.flatMap(\.cells) {
            #expect(layout.cell(row: cell.rowIndex, col: cell.colIndex) == cell)
            #expect(abs(cell.radiusNorm * cell.radiusNorm - Double(cell.value) / 8000) < 1e-12)
            #expect(cell.isZero == (cell.channel == .cacheWrite))
            #expect(cell.isTinyNonZero == (cell.value > 0 && cell.value <= 100))
            #expect(cell.shareOfRow == Double(cell.value) / Double(layout.rows[cell.rowIndex].totalTokens))
            #expect(cell.shareOfTotal == Double(cell.value) / Double(layout.totalTokens))
        }
        #expect(layout.cell(row: -1, col: 2) == nil && layout.cell(row: 5, col: 4) == nil)
        #expect(layout.geometryDigest == PilaTokenMatrixLayout.build(models: models.reversed()).geometryDigest)
        #expect(layout.geometryDigest != PilaTokenMatrixLayout.build(models: Array(models.dropFirst())).geometryDigest)
        #expect(PilaTokenMatrixLayout.build(models: []).inputCacheHitPercent == nil)
    }
}

@Suite("Pila v3.6 · bilateral aperture")
struct PilaV36ApertureTests {
    private func day(_ d: Int, _ value: Double, missing: Bool = false, future: Bool = false,
                     today: Bool = false) -> PilaCalendarBarInput {
        .init(dayKey: String(format: "2026-12-%02d", d), dayOfMonth: d, value: value,
              isMissing: missing, isFuture: future, isToday: today)
    }

    @Test func statesAndGeometry() throws {
        let inputs = [day(1, 0), day(2, 20), day(3, 100, missing: true), day(4, 10, today: true),
                      day(5, 200, future: true)]
        let chart = PilaBilateralApertureLayout.build(slots: inputs.reversed(), availableWidth: 100)
        #expect(chart.slots.map(\.state) == [.zero, .value, .missing, .value, .future])
        #expect(chart.slots.map(\.openingFraction) == [0, 1, 0, 0.5, 0])
        #expect(chart.peakSlot?.index == 1 && chart.todaySlot?.index == 3)
        #expect(chart.keyLabelIndices == [0, 1, 3, 4])
        #expect(chart.activeSpanMaxX == 80 && chart.maxValue == 20)
        #expect(chart.activeAverageValue == 15 && chart.activeAverageOpeningFraction == 0.75)
        let mean = try #require(chart.averageBounds(midY: 31, maxHalfHeight: 28))
        #expect(mean.upperY == 10 && mean.lowerY == 52)
        for slot in chart.slots {
            let bounds = chart.openingBounds(for: slot, midY: 31, maxHalfHeight: 28)
            #expect(31 - bounds.topY == bounds.bottomY - 31)
            #expect(bounds.bottomY - 31 == 28 * slot.openingFraction)
            #expect(chart.innerShutterBounds(for: slot, midY: 31, maxHalfHeight: 28) == nil)
        }
        let tied = PilaBilateralApertureLayout.build(slots: [day(1, 20, today: true), day(2, 20)], availableWidth: 30)
        #expect(tied.slots.filter(\.isPeak).map(\.index) == [0])
        #expect(tied.keyLabelIndices == [0, 1])
        let zero = PilaBilateralApertureLayout.build(slots: [day(1, .nan), day(2, -1)], availableWidth: 60)
        #expect(zero.peakSlot == nil && zero.activeAverageValue == 0)
        #expect(zero.averageBounds(midY: 31, maxHalfHeight: 28) == nil)
    }

    @Test(arguments: [28, 29, 30, 31])
    func hitIntervals(count: Int) {
        let inputs = (1...count).map { day($0, Double($0), future: $0 > 16) }
        for width in [0.1, 137.3, 368.0] {
            let chart = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: width)
            #expect(chart.slots.count == count)
            #expect(chart.activeSpanMaxX == chart.slotPitch * 16)
            #expect(chart.hitTest(x: 0) == chart.slots.first)
            #expect(chart.hitTest(x: width) == chart.slots.last)
            for slot in chart.slots {
                #expect(slot.channelWidth == min(6, max(2, chart.slotPitch * 0.56)))
                #expect(chart.slot(dayKey: slot.dayKey) == slot)
                #expect(chart.hitTest(x: slot.hitMinX) == slot)
                #expect(chart.hitTest(x: slot.centerX) == slot)
                #expect(chart.hitTest(x: slot.hitMaxX.nextDown) == slot)
                #expect(chart.hitTest(x: slot.hitMaxX)?.index == min(count - 1, slot.index + 1))
            }
            for x in [-1, width.nextUp, .nan, .infinity] { #expect(chart.hitTest(x: x) == nil) }
        }
        for width in [0.0, -1, .infinity, .nan] {
            let chart = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: width)
            #expect(chart.hitTest(x: 0) == nil && chart.keyLabelIndices.isEmpty)
        }
    }

    @Test func sparseModelFocus() throws {
        let inputs = [day(5, 20), day(1, 8), day(4, 10), day(3, 6)]
        let base = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: 300)
        let sparse = PilaBilateralApertureLayout.build(slots: inputs, availableWidth: 300, fillInternalDayGaps: false)
        #expect(base.slots[1].state == .missing && sparse.slots.count == 4)
        #expect(base.geometryDigest != sparse.geometryDigest)
        let focus = base.focusing(["2026-12-01": 9, "2026-12-02": 1, "2026-12-03": -2,
                                   "2026-12-04": .nan, "2026-12-05": 7])
        #expect(focus == .build(slots: inputs, availableWidth: 300, focusedValues: [7, 9, .nan, -2]))
        #expect(focus.geometryDigest == base.geometryDigest)
        #expect(focus.focusDigest != base.focusDigest && focus.focusDigest != focus.focusing([:]).focusDigest)
        #expect(!base.hasFocusedOverlay && focus.hasFocusedOverlay)
        #expect(focus.slots.map(\.focusedOpeningFraction) == [0.4, 0, 0, 0, 0.35])
        #expect(focus.peakSlot?.focusedValue == 7)
        for slot in focus.slots {
            #expect(slot.focusedOpeningFraction >= 0 && slot.focusedOpeningFraction <= slot.openingFraction)
            let inner = focus.innerShutterBounds(for: slot, midY: 31, maxHalfHeight: 20)
            if slot.focusedValue > 0 {
                let bounds = try #require(inner)
                #expect(31 - bounds.upperY == bounds.lowerY - 31)
                #expect(bounds.lowerY - 31 == slot.focusedValue)
            } else {
                #expect(inner == nil)
            }
        }
    }
}

extension PilaV36BoundaryTests {
    @Test func bladesStayInsideTinyOpenings() throws {
        let days = [100.0, 1, 0.01, 0.00001].enumerated().map { index, value in
            PilaCalendarBarInput(dayKey: "2026-12-0\(index + 1)", dayOfMonth: index + 1, value: value)
        }
        let chart = PilaBilateralApertureLayout.build(slots: days, availableWidth: 368,
                                                       focusedValues: [100, 0.5, 0.01, 0.000001])
        for day in chart.slots {
            let edge = chart.openingBounds(for: day, midY: 36, maxHalfHeight: 28)
            let blades = try #require(chart.innerBlades(for: day, midY: 36, maxHalfHeight: 28))
            #expect(blades.thickness > 0 && blades.top > edge.topY)
            #expect(blades.top + blades.thickness <= 36 && blades.bottom >= 36)
            #expect(blades.bottom + blades.thickness < edge.bottomY)
        }
    }
}

@Suite("Pila v1.2 · daily readouts and endpoints")
struct PilaV12DailyTests {
    @Test func cliffEstimateBelongsOnlyToTheWholeDay() throws {
        let first = DailyUsage(dateString: "2026-12-11", day: 11, cost: 5, totalTokens: 100, models: [],
                               cacheCliffs: 2, cacheCliffCost: 2.45)
        let second = DailyUsage(dateString: "2026-12-12", day: 12, cost: 2, totalTokens: 80, models: [], cacheCliffs: 1)
        let days: [String: PilaDailyPoint] = [first.dateString: first, second.dateString: second]
        let point = try #require(days["2026-12-11"])
        #expect(point.cacheCliffCost == 2.45)
        #expect(point.pilaCliffDetail(isModelFocused: false, countFormat: "CLIFF %d") == "CLIFF 2 · +$2.45")
        #expect(point.pilaCliffDetail(isModelFocused: true, countFormat: "CLIFF %d") == "CLIFF 2")
        #expect(days["2026-12-12"]?.pilaCliffDetail(isModelFocused: false, countFormat: "断崖 %d") == "断崖 1")
    }

    @Test func rejectsUnsupportedCliffAmounts() {
        for amount in [-1.0, 0, .nan, .infinity] {
            let point = PilaDailyPoint(dateString: "2026-12-11", day: 11, cost: 1, totalTokens: 10,
                                       models: [], cacheCliffs: 1, cacheCliffCost: amount)
            #expect(point.pilaCliffDetail(isModelFocused: false, countFormat: "CLIFF %d") == "CLIFF 1")
        }
        let empty = PilaDailyPoint(dateString: "2026-12-12", day: 12, cost: 1, totalTokens: 10,
                                   models: [], cacheCliffCost: 1)
        #expect(empty.pilaCliffDetail(isModelFocused: false, countFormat: "CLIFF %d") == nil)
    }

    private typealias Key = PilaTodayEndpointTransitionKey

    private func key(_ scope: String = "cost-month", today: String = "2026-12-21",
                     peak: Double = 100, complete: Bool = true) -> Key {
        Key(inspectionKey: scope, todayKey: today, scalePeak: peak, isValidCompleteSnapshot: complete)
    }

    @Test func endpointRequiresMatchingCompleteSnapshots() {
        let baseline = key()
        func animate(_ previous: Key?, _ current: Key) -> Bool {
            Key.shouldAnimateTodayEndpoint(previous: previous, current: current, previousValue: 12, currentValue: 14)
        }
        #expect(animate(baseline, baseline))
        #expect(animate(baseline, key(peak: 100 + 5e-10)))
        #expect(!animate(nil, baseline))
        let changes = [
            key("cost-week"), key("tokens-month"), key(today: "2026-12-22"), key(complete: false),
            key(peak: 101), key(peak: 100 + 2e-9), key(peak: 0), key(peak: .nan), key(peak: .infinity)
        ]
        for changed in changes {
            #expect(!animate(baseline, changed))
            #expect(!animate(changed, baseline))
        }
        #expect(!animate(key(complete: false), key(complete: false)))
    }

    @Test func endpointOnlyAnimatesRealIncreases() {
        func animate(_ from: Double, _ to: Double) -> Bool {
            Key.shouldAnimateTodayEndpoint(previous: key(), current: key(), previousValue: from, currentValue: to)
        }
        #expect(animate(0, 1))
        #expect(animate(50, 100))
        #expect(!animate(25, 25))
        #expect(!animate(25, 24))
        #expect(!animate(-1, 1))
        #expect(!animate(12, 101))
        #expect(!animate(.nan, 10))
        #expect(!animate(10, .infinity))
    }
}

extension PilaV12TimeCostTokensTests {
    private typealias Key = PilaTodayEndpointTransitionKey

    private func inputs(_ amount: Double?) -> [PilaCalendarBarInput] {
        [
            PilaCalendarBarInput(dayKey: "2026-12-20", dayOfMonth: 20, value: 100),
            PilaCalendarBarInput(dayKey: today, dayOfMonth: 21, value: amount ?? 0,
                                 isMissing: amount == nil, isToday: true),
            PilaCalendarBarInput(dayKey: "2026-12-22", dayOfMonth: 22, value: 500, isFuture: true)
        ]
    }

    @Test func costAndTokenScalesStayFixedUntilTodaySetsANewPeak() throws {
        let initial = PilaBilateralApertureLayout.build(slots: inputs(25), availableWidth: 368)
        let old = try #require(initial.todaySlot)
        let previous = Key(inspectionKey: "cost-month", todayKey: today, scalePeak: initial.maxValue,
                           isValidCompleteSnapshot: true)
        for amount in [20.0, 25, 50, 100, 101] {
            let cost = PilaBilateralApertureLayout.build(slots: inputs(amount), availableWidth: 368)
            let tokens = PilaDailyColumnLayout.build(slots: inputs(amount), availableWidth: 368)
            let slot = try #require(cost.todaySlot)
            let column = try #require(tokens.column(dayKey: today))
            #expect(cost.maxValue == tokens.maxValue)
            #expect(slot.openingFraction == column.heightFraction)
            let next = Key(inspectionKey: "cost-month", todayKey: today, scalePeak: cost.maxValue,
                           isValidCompleteSnapshot: true)
            let animate = Key.shouldAnimateTodayEndpoint(previous: previous, current: next,
                                                        previousValue: old.value, currentValue: slot.value)
            #expect(animate == (amount == 50 || amount == 100))
            #expect(slot.isPeak == (amount > 100))
            if animate {
                #expect(cost.slots.first == initial.slots.first)
                #expect(cost.activeAverageValue != initial.activeAverageValue)
                let bounds = cost.openingBounds(for: slot, midY: 36, maxHalfHeight: 28)
                #expect(36 - bounds.topY == bounds.bottomY - 36)
                #expect(bounds.bottomY - 36 == 28 * column.heightFraction)
            }
        }
    }

    @Test func missingDayDoesNotAnimateAsRecordedZero() throws {
        for amount in [nil, 0.0] {
            let plot = PilaDailyColumnLayout.build(slots: inputs(amount), availableWidth: 368)
            let day = try #require(plot.column(dayKey: today))
            #expect(day.value == 0)
            let previous = Key(inspectionKey: "tokens", todayKey: today, scalePeak: plot.maxValue,
                               isValidCompleteSnapshot: day.state == .zero)
            let next = Key(inspectionKey: "tokens", todayKey: today, scalePeak: plot.maxValue,
                           isValidCompleteSnapshot: true)
            let animate = Key.shouldAnimateTodayEndpoint(previous: previous, current: next,
                                                        previousValue: day.value, currentValue: 1)
            #expect(animate == (amount != nil))
        }
    }

    @Test func focusedAndAggregateReadoutsNeverBorrowDayCost() {
        let day = DailyUsage(dateString: today, day: 21, cost: 100, totalTokens: 100, models: [],
                             cacheCliffs: 2, cacheCliffCost: 2.45)
        func detail(_ target: ModelFocusTarget?) -> String? {
            day.pilaCliffDetail(isModelFocused: target != nil, countFormat: "断崖 %d")
        }
        let aggregate = ModelFocusTarget(rowId: "other", memberIds: ["flash", "neon"], isAggregated: true)
        #expect(detail(nil) == "断崖 2 · +$2.45")
        #expect(detail(.single("argon")) == "断崖 2")
        #expect(detail(aggregate) == "断崖 2")
        #expect(detail(nil) == "断崖 2 · +$2.45")
    }
}
