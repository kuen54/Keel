import Foundation
import Testing
@testable import KeelCore

@Suite("Core_TimeLogic")
struct TimeLogicTests {

    @Test("formatDurationShort and formatClock handle edge boundaries")
    func durationAndClockFormatting() {
        #expect(TimeLogic.formatDurationShort(0) == "0min")
        #expect(TimeLogic.formatDurationShort(-10) == "0min")
        #expect(TimeLogic.formatDurationShort(15) == "1min")
        #expect(TimeLogic.formatDurationShort(1_920) == "32min")
        #expect(TimeLogic.formatDurationShort(3_600) == "1.0hr")
        #expect(TimeLogic.formatDurationShort(12_240) == "3.4hr")

        #expect(TimeLogic.formatClock(0) == "00:00")
        #expect(TimeLogic.formatClock(3_660) == "01:01")
        #expect(TimeLogic.formatClock(86_400) == "24:00")
    }

    @Test("heatLevel maps active seconds into 5 buckets (0..4)")
    func heatLevels() {
        #expect(TimeLogic.heatLevel(0) == 0)
        #expect(TimeLogic.heatLevel(1) == 1)
        #expect(TimeLogic.heatLevel(3_599) == 1)
        #expect(TimeLogic.heatLevel(3_600) == 2)
        #expect(TimeLogic.heatLevel(10_800) == 3)
        #expect(TimeLogic.heatLevel(21_600) == 4)
    }

    @Test("Week navigation, renderedDayKeys, and avgDivisor behave deterministically")
    func weekCalculations() throws {
        let weeks = TimeLogic.weeksOfMonth(year: 2026, month: 11)
        #expect(!weeks.isEmpty)
        let firstKeys = TimeLogic.weekDayKeys(monday: weeks[0])
        #expect(firstKeys.count == 7)
        #expect(firstKeys.contains("2026-11-01"))

        let idx = TimeLogic.weekIndex(of: weeks[1], in: weeks)
        #expect(idx == 1)

        // Mid-week Tuesday -> divisor is 2 (Mon + Tue)
        let sampleKeys = ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20", "2026-11-21", "2026-11-22"]
        #expect(TimeLogic.avgDivisor(dayKeys: sampleKeys, todayKey: "2026-11-17", renderedCount: 7) == 2)
        #expect(TimeLogic.weekAverageDivisor(dayKeys: sampleKeys, todayKey: "2026-11-17", renderedCount: 7) == .elapsed(2))
        #expect(TimeLogic.weekAverageDivisor(dayKeys: firstKeys, todayKey: "2026-11-30", renderedCount: 1) == .valid(1))
        // Past week -> renderedCount
        #expect(TimeLogic.avgDivisor(dayKeys: sampleKeys, todayKey: "2026-11-30", renderedCount: 5) == 5)
        // Future week -> 1
        #expect(TimeLogic.avgDivisor(dayKeys: sampleKeys, todayKey: "2026-11-10", renderedCount: 7) == 1)
    }

    @Test("53x7 Monday-first year grid round-trips day keys cleanly")
    func yearGridRoundTrip() throws {
        let startMonday = try #require(TimeLogic.yearGridStartMonday(year: 2026))
        let pos = try #require(TimeLogic.gridPosition(dayKey: "2026-11-16", startMonday: startMonday))
        #expect(pos.row == 0) // 2026-11-16 is a Monday -> row 0
        #expect(pos.col >= 0 && pos.col < 53)

        let roundTripped = TimeLogic.dayKey(col: pos.col, row: pos.row, startMonday: startMonday)
        #expect(roundTripped == "2026-11-16")

        // Invalid & sentinel keys rejected
        #expect(TimeLogic.date(fromDayKey: "0001-01-01") == nil)
        #expect(TimeLogic.date(fromDayKey: "2026-02-29") == nil)
    }

    @Test("Keyboard arrows preserve the other axis. VoiceOver traverses consecutive civil days")
    func inspectionOrder() {
        let sunday = PilaGridCoord(col: 3, row: 6)
        let monday = PilaGridCoord(col: 4, row: 0)
        func year(_ point: PilaGridCoord, _ move: PilaTimeGridLayout.Move) -> PilaGridCoord? {
            PilaTimeGridLayout.moving(point, move, columns: 54, rows: 7, columnMajor: true) {
                $0.col != 0 || $0.row == 6
            }
        }
        #expect(year(sunday, .next) == monday)
        #expect(year(monday, .previous) == sunday)
        #expect(year(sunday, .down) == nil)
        #expect(year(monday, .up) == nil)
        #expect(year(monday, .left) == PilaGridCoord(col: 3, row: 0))
        #expect(year(PilaGridCoord(col: 0, row: 6), .previous) == nil)
        #expect(year(PilaGridCoord(col: 53, row: 0), .right) == nil)

        let midnight = PilaGridCoord(col: 0, row: 1)
        let previous = PilaTimeGridLayout.moving(midnight, .previous, columns: 24, rows: 7,
                                                  columnMajor: false) { _ in true }
        #expect(previous == PilaGridCoord(col: 23, row: 0))
        #expect(PilaTimeGridLayout.moving(midnight, .left, columns: 24, rows: 7,
                                           columnMajor: false, accepts: { _ in true }) == nil)
    }

    @Test("Hour ink area uses a fixed 60-minute denominator even when no hour is full")
    func relativeAreaAndHitStrips() throws {
        let key = "2026-12-07"
        let monday = try #require(TimeLogic.date(fromDayKey: key))
        let grid = PilaTimeWeekGridLayout.build(monday: monday,
            days: [key: .init(intervals: [.init(startSec: 0, endSec: 900)], totalSeconds: 900)])
        #expect(grid.cells.first?.normalizedIntensity == 0.25)
        #expect(grid.hitTest(normX: 1.0 / 24, normY: 0)?.hour == 1)
        #expect(grid.hitTest(normX: (1.0 / 24).nextDown, normY: 0)?.hour == 0)
        #expect(grid.hitTest(normX: 0, normY: 1.0 / 7)?.dayIndex == 1)
        #expect(grid.hitTest(normX: 0, normY: (1.0 / 7).nextDown)?.dayIndex == 0)
    }
}
