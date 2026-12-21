import Foundation
import Testing
@testable import KeelCore

@Suite("Pila v1.2 · civil clock")
struct PilaV12TimeTests {
    private let today = "2026-12-21"

    @Test func clockLabelAndFixedTicks() throws {
        let calendar = AppDate.utcGregorian
        let cases: [(Int, Int, String, Set<Int>)] = [
            (0, 0, "00:00", [0]), (6, 0, "06:00", [6]), (12, 0, "12:00", [12]),
            (15, 0, "15:00", []), (16, 29, "16:29", [18]), (23, 59, "23:59", [24])
        ]
        for width in [296.0, 368.0] {
            for (hour, minute, label, hidden) in cases {
                let components = DateComponents(year: 2026, month: 12, day: 21, hour: hour, minute: minute, second: 59)
                let now = try #require(calendar.date(from: components))
                let marker = try #require(PilaTimeNowMarkerLayout.build(
                    dayKey: today, todayKey: today, now: now, calendar: calendar, axisWidth: width))
                #expect(marker.clockLabel == label)
                #expect(marker.fraction == Double(hour * 60 + minute) / 1440)
                #expect(marker.hiddenFixedTicks == hidden)
                let x = marker.clampedLabelFraction * width
                if hour == 0 {
                    #expect(abs(x - 15) < 1e-9)
                } else if hour == 23 {
                    #expect(abs(x - (width - 15)) < 1e-9)
                } else {
                    #expect(abs(marker.clampedLabelFraction - marker.fraction) < 1e-9)
                }
            }
        }
    }

    @Test func historicalAndFutureDaysHaveNoMarker() {
        let now = Date(timeIntervalSince1970: 0)
        for day in ["2026-12-20", "2026-12-22"] {
            #expect(PilaTimeNowMarkerLayout.build(dayKey: day, todayKey: today, now: now) == nil)
        }
        #expect(PilaTimeNowMarkerLayout.build(dayKey: today, todayKey: today, now: now, axisWidth: 0) == nil)
    }

    @Test func daylightSavingGapAndRepeatedHour() throws {
        var calendar = AppDate.gregorian
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        func marker(_ day: String, month: Int, date: Int, utcHour: Int) throws -> PilaTimeNowMarkerLayout {
            let components = DateComponents(year: 2026, month: month, day: date, hour: utcHour, minute: 30)
            let now = try #require(AppDate.utcGregorian.date(from: components))
            return try #require(PilaTimeNowMarkerLayout.build(dayKey: day, todayKey: day, now: now, calendar: calendar))
        }

        let spring = try marker("2026-03-08", month: 3, date: 8, utcHour: 10)
        #expect(spring.clockLabel == "03:30")
        #expect(spring.fraction == 210.0 / 1440)
        let first = try marker("2026-11-01", month: 11, date: 1, utcHour: 8)
        let second = try marker("2026-11-01", month: 11, date: 1, utcHour: 9)
        #expect(first.clockLabel == "01:30")
        #expect(first.fraction == 90.0 / 1440)
        #expect(first == second)
    }
}

@Suite("Pila v1.2 · recorded phases")
struct PilaV12RulerTests {
    private typealias Ruler = PilaReplayPhaseRulerLayout

    private func build(_ ttft: Double, _ decode: Double, _ tool: Double, _ gate: Double,
                       budget: Int = 28, synthetic: Bool = false) -> Ruler? {
        Ruler.build(ttftSec: ttft, decodeSec: decode, toolSec: tool, gateWaitSec: gate,
                    isSyntheticTrack: synthetic, tickBudget: budget)
    }

    @Test func rejectsSyntheticAndUnmeasuredTracks() {
        #expect(build(1, 2, 3, 4, synthetic: true) == nil)
        #expect(build(0, 0, 0, 0) == nil)
        #expect(build(0, 1, 0, 0) == nil)
        #expect(build(.nan, .infinity, -1, 2) == nil)
        #expect(build(.greatestFiniteMagnitude, .greatestFiniteMagnitude, 1, 2) == nil)
    }

    @Test func invalidPhasesLeaveNoGapOrDuration() throws {
        let ruler = try #require(build(.nan, 4, .infinity, 1))
        #expect(ruler == build(0, 4, -1, 1))
        #expect(ruler.recordedTotalSec == 5)
        #expect(ruler.segments.map(\.kind) == [.decode, .gateWait])
        #expect(ruler.segments.map(\.seconds) == [4, 1])
        #expect(ruler.segments.map(\.share) == [0.8, 0.2])
    }

    @Test func everyPhaseSubsetAndBudget() throws {
        let kinds: [Ruler.Kind] = [.ttft, .decode, .tool, .gateWait]
        let durations = [0.00001, 25.0, 0.54, 4.0]
        for mask in 1...15 where mask.nonzeroBitCount >= 2 {
            var values = [Double](repeating: 0, count: 4)
            var expected: [Ruler.Kind] = []
            for index in kinds.indices where mask & (1 << index) != 0 {
                values[index] = durations[index]
                expected.append(kinds[index])
            }
            for requested in [Int.min] + Array(24...32) + [Int.max] {
                let ruler = try #require(build(values[0], values[1], values[2], values[3], budget: requested))
                #expect(ruler.tickBudget == min(32, max(24, requested)))
                #expect(ruler.segments.map(\.kind) == expected)
                #expect(ruler.recordedTotalSec == values.reduce(0, +))
                var end = 0
                var share = 0.0
                for segment in ruler.segments {
                    #expect(segment.firstTickIndex == (end == 0 ? 0 : end + 1))
                    #expect(segment.tickCount >= 1)
                    #expect(segment.share == segment.seconds / ruler.recordedTotalSec)
                    end = segment.firstTickIndex + segment.tickCount
                    share += segment.share
                }
                #expect(end == ruler.tickBudget)
                #expect(abs(share - 1) < 1e-12)
            }
        }
    }

    @Test func proportionalAllocationAndStableDigest() throws {
        let ruler = try #require(Ruler.build(ttftSec: 1.4, decodeSec: 14.2, toolSec: 5.8, gateWaitSec: 0.6,
                                             isSyntheticTrack: false))
        #expect(ruler.tickBudget == 28)
        #expect(ruler.recordedTotalSec == 22)
        #expect(ruler.segments.map(\.tickCount) == [2, 16, 6, 1])
        #expect(ruler.digest == 0x47bf130526f4c068)
        #expect(ruler.digest == build(1.4, 14.2, 5.8, 0.6)?.digest)
        #expect(ruler.digest != build(1.4, 14.2, 5.8, 0.6, budget: 29)?.digest)
        #expect(ruler.digest != build(1.4, 14.2, 5.8, 0.61)?.digest)
        let tie = try #require(build(1, 1, 0, 0))
        #expect(tie.segments.map(\.tickCount) == [14, 13])
        #expect(tie.digest != build(0, 0, 1, 1)?.digest)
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
