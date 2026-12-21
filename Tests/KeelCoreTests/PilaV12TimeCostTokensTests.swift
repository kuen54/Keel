import Foundation
import Testing
@testable import KeelCore

@Suite("Pila v1.2 · Time, Cost and Tokens")
struct PilaV12TimeCostTokensTests {
    private typealias Key = PilaTodayEndpointTransitionKey
    private let today = "2026-12-21"

    private func marker(day: String, now: Date, zone: TimeZone, width: Double = 296) -> PilaTimeNowMarkerLayout? {
        var calendar = AppDate.gregorian
        calendar.timeZone = zone
        let identity = ScanCalendarIdentity.make(now: now, timeZone: zone)
        return PilaTimeNowMarkerLayout.build(dayKey: day, todayKey: identity.localDayKey,
                                             now: now, calendar: calendar, axisWidth: width)
    }

    @Test func localMidnightRetiresPreviousRowBeforeSnapshotRefresh() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let components = DateComponents(year: 2026, month: 12, day: 21, hour: 16)
        let midnight = try #require(AppDate.utcGregorian.date(from: components))
        let before = try #require(marker(day: today, now: midnight.addingTimeInterval(-1), zone: zone))
        #expect(before.clockLabel == "23:59")
        #expect(before.hiddenFixedTicks == [24])
        #expect(marker(day: today, now: midnight, zone: zone) == nil)
        let next = try #require(marker(day: "2026-12-22", now: midnight, zone: zone))
        #expect(next.fraction == 0)
        #expect(next.hiddenFixedTicks == [0])
        #expect(next.clampedLabelFraction == 15.0 / 296)
    }

    @Test func daylightSavingJumpMatchesCivilTapeEdges() throws {
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let day = "2026-03-08"
        let components = DateComponents(year: 2026, month: 3, day: 8, hour: 7)
        let jump = try #require(AppDate.utcGregorian.date(from: components))
        let before = try #require(marker(day: day, now: jump.addingTimeInterval(-60), zone: zone))
        let after = try #require(marker(day: day, now: jump, zone: zone))
        let span = ActiveInterval(startSec: 119 * 60, endSec: 180 * 60)
        let tape = PilaDayTimelineLayout.build(dayKey: day, intervals: [span])
        let segment = try #require(tape.segments.first)
        #expect(before.fraction == segment.startFraction)
        #expect(after.fraction == segment.endFraction)
        #expect(after.clockLabel == "03:00")
    }

    @Test func repeatedHourKeepsEarlierInkAndLaterGuidesBeyondNow() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let day = "2026-11-01"
        let utc = DateComponents(year: 2026, month: 11, day: 1, hour: 9, minute: 10)
        let second = try #require(AppDate.utcGregorian.date(from: utc))
        let now = try #require(marker(day: day, now: second, zone: zone))
        let first = try #require(marker(day: day, now: second.addingTimeInterval(-30 * 60), zone: zone))
        let tape = PilaDayTimelineLayout.build(dayKey: day, intervals: [.init(startSec: 6000, endSec: 6480)])
        let mark = try #require(tape.segments.first?.tapeMark(width: 296))
        #expect(first.clockLabel == "01:40")
        #expect(now.clockLabel == "01:10")
        #expect(mark.start == first.fraction * 296)
        let highlight = try #require(PilaTapeOverlay.highlight(hour: 1, now: now, width: 296))
        #expect(highlight.upperBound == now.fraction * 296)
        #expect(highlight.upperBound < mark.start && mark.end > 22)
        for hour in [6, 12, 18] {
            #expect(PilaTapeOverlay.highlight(hour: hour, now: now, width: 296) == nil)
            #expect(!now.hiddenFixedTicks.contains(hour))
        }
        #expect(PilaTapeOverlay.highlight(hour: 18, now: nil, width: 240) == 180..<190)
        #expect(PilaTapeOverlay.highlight(hour: 24, now: now, width: 240) == nil)
    }

    @Test func pinnedMinuteIsStableAndCollisionUsesActualWidth() throws {
        let zone = AppDate.utcGregorian.timeZone
        let components = DateComponents(year: 2026, month: 12, day: 21, hour: 16, minute: 29)
        let pin = try #require(AppDate.utcGregorian.date(from: components))
        let fixed = try #require(marker(day: today, now: pin, zone: zone))
        #expect(fixed == marker(day: today, now: pin.addingTimeInterval(59), zone: zone))
        #expect(fixed.clockLabel == "16:29")
        #expect(fixed.hiddenFixedTicks == [18])
        let wider = try #require(marker(day: today, now: pin, zone: zone, width: 400))
        #expect(wider.hiddenFixedTicks.isEmpty)
        #expect(wider.fraction == fixed.fraction)
        #expect(!TelemetryAnimationGate.shouldAnimate(panelVisible: true, reduceMotion: false, staticRender: true))
        #expect(!TelemetryAnimationGate.shouldAnimate(panelVisible: false, reduceMotion: false, staticRender: false))
        #expect(!TelemetryAnimationGate.shouldAnimate(panelVisible: true, reduceMotion: true, staticRender: false))
    }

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
