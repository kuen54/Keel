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

    @Test("Week accent belongs to today's latest recorded hour up to Now, with civil clock fallback")
    func weekAccent() throws {
        let monday = try #require(TimeLogic.date(fromDayKey: "2026-12-28"))
        let today = "2027-01-01"
        let hours = [7, 10, 15, 23]
        let samples = hours.map { hour in
            ActiveInterval(startSec: hour * 3600, endSec: hour * 3600 + 1)
        }
        let days: [String: DayTimeUsage] = [
            "2026-12-31": .init(intervals: [.init(startSec: 0, endSec: 86400)], totalSeconds: 86400),
            today: .init(intervals: samples, totalSeconds: samples.count)
        ]
        let grid = PilaTimeWeekGridLayout.build(monday: monday, days: days, todayKey: today)
        for (minute, expected) in [(Int.min, 23), (6 * 60 + 59, 23), (7 * 60, 7), (9 * 60 + 59, 7),
                                   (10 * 60, 10), (14 * 60 + 59, 10), (15 * 60, 15), (Int.max, 23)] {
            #expect(grid.accent(atMinute: minute) == PilaGridCoord(col: expected, row: 4))
        }
        for key in ["2027-01-02", "2027-01-04"] {
            let omitted = PilaTimeWeekGridLayout.build(monday: monday, days: days, todayKey: key)
            #expect(omitted.accent(atMinute: 14 * 60) == nil)
        }
        let estimated = PilaTimeWeekGridLayout.build(monday: monday,
            days: [today: .init(intervals: [], totalSeconds: 3600)], todayKey: today)
        #expect(estimated.accent(atMinute: 10 * 60) == nil)
    }

    @Test("Only a positive in-period today receives the month or year accent")
    func calendarAccents() throws {
        let today = "2024-02-29"
        let data = [today: 1, "2024-02-27": 86400, "2024-02-28": 0]
        func month(_ key: String) -> PilaTimeMonthGridLayout {
            .build(year: 2024, month: 2, secondsByDay: data, todayKey: key)
        }
        func year(_ key: String) -> PilaTimeYearGridLayout {
            .build(year: 2024, secondsByDay: data, todayKey: key)
        }
        let day = try #require(month(today).accent)
        let yearDay = try #require(year(today).accent)
        #expect(month(today).cell(col: day.col, row: day.row)?.dayKey == today)
        #expect(year(today).cell(col: yearDay.col, row: yearDay.row)?.dayKey == today)
        for key in ["2024-02-28", "2024-02-26", "2025-02-28"] {
            #expect(month(key).accent == nil)
            #expect(year(key).accent == nil)
        }
        #expect(month("2024-03-01").accent == nil)
    }

    @Test("Weekday axes bisect each actual number and dot composite without crossing the column edge")
    func monthAlignment() {
        let pitch = 292.0 / 7
        for column in 0..<7 {
            let axis = PilaTimeMonthComposite.axis(column: column, pitch: pitch)
            #expect(axis == (Double(column) + 0.5) * pitch)
            for width in [6.2, 12.4, 14] {
                for radius in [0.0, 0.1, 2.5, 5.0] {
                    let mark = PilaTimeMonthComposite(column: column, pitch: pitch, numberWidth: width, dotRadius: radius)
                    let left = mark.numberTrailingX - width
                    let right = radius > 0 ? mark.dotCenterX + radius : mark.numberTrailingX
                    #expect(left > Double(column) * pitch)
                    #expect(right < Double(column + 1) * pitch)
                    #expect(abs((left + right) / 2 - axis) < 1e-9)
                    if radius > 0 {
                        #expect(abs(mark.dotCenterX - radius - mark.numberTrailingX - 5) < 1e-9)
                    }
                }
            }
        }
    }

    @Test("Weekday hover promotes quiet ink while future days remain disabled")
    func weekdayHover() {
        let today = "2026-12-16"
        let day = PilaTimeSelection.fullDay("2026-12-15", today: today)
        let ink = PilaWeekdayInk.resolve(day: day, isToday: false, selection: nil)
        #expect(ink.onHover(false) == .inkQuiet)
        #expect(ink.onHover(true) == .ink)
        #expect(PilaWeekdayInk.ink.onHover(true) == .ink)
        #expect(PilaWeekdayInk.inkMuted.onHover(true) == .inkMuted)
    }

    @Test("A stepped week can cross December and January but cannot advance beyond the week containing today")
    func civilYearBoundary() throws {
        let start = try #require(TimeLogic.date(fromDayKey: "2026-12-28"))
        let today = "2027-01-06"
        let destination = try #require(TimeLogic.steppedWeekMonday(from: start, offset: 1, upperBoundKey: today))
        #expect(TimeLogic.weekDayKeys(monday: destination).first == "2027-01-04")
        #expect(TimeLogic.steppedWeekMonday(from: destination, offset: 1, upperBoundKey: today) == nil)
        #expect(TimeLogic.steppedWeekMonday(from: destination, offset: -1, upperBoundKey: today) == start)
    }
}
