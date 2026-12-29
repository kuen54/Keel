import Foundation
import Testing
@testable import KeelCore

extension PilaPrimitivesTests {
    @Test("Pila walks civil Mondays across months, years, leap days and DST")
    func civilWeekSteps() throws {
        let upper = "2026-12-14"
        for (a, b, count) in [
            ("2026-11-30", "2026-12-07", 1), ("2025-12-29", "2026-01-05", 1),
            ("2024-02-26", "2024-03-04", 1), ("2026-03-02", "2026-03-09", 1),
            ("2026-10-26", "2026-11-02", 1), ("2026-11-23", upper, 3),
        ] {
            let first = try #require(TimeLogic.date(fromDayKey: a))
            let last = try #require(TimeLogic.date(fromDayKey: b))
            #expect(TimeLogic.steppedWeekMonday(from: first, offset: count, upperBoundKey: upper) == last)
            #expect(TimeLogic.steppedWeekMonday(from: last, offset: -count, upperBoundKey: upper) == first)
        }
        let first = try #require(TimeLogic.date(fromDayKey: "1970-01-05"))
        let last = try #require(TimeLogic.date(fromDayKey: upper))
        let partial = try #require(TimeLogic.date(fromDayKey: "1969-12-29"))
        #expect(TimeLogic.steppedWeekMonday(from: partial, offset: 1, upperBoundKey: upper) == first)
        #expect(TimeLogic.steppedWeekMonday(from: first, offset: -1, upperBoundKey: upper) == nil)
        #expect(TimeLogic.steppedWeekMonday(from: first, offset: 1, upperBoundKey: "invalid") == nil)
        for offset in [Int.min, 0, 1, Int.max] {
            #expect(TimeLogic.steppedWeekMonday(from: last, offset: offset, upperBoundKey: upper) == nil)
        }
    }

    @Test("Week inspection never reports an unrelated interval for an empty hour")
    func weekInspection() {
        let day = "2026-12-08"
        let peak = ActiveInterval(startSec: 13 * 3600 + 59 * 60, endSec: 18 * 3600 + 40 * 60)
        let morning = ActiveInterval(startSec: 12 * 3600, endSec: 13 * 3600 + 20 * 60)
        func inspect(_ hour: Int?) -> PilaTimeSelection.Readout {
            PilaTimeSelection(dayKey: day, hour: hour).readout(intervals: [morning, peak], dayTotal: 21660,
                weekLongest: peak.durationSeconds, peakHour: false)
        }
        for hour in [0, 11, 19, 23] {
            let empty = inspect(hour)
            #expect(empty.interval == nil)
            #expect(empty.seconds == 0 && empty.duration == "0m")
            #expect(!empty.isPeak)
        }
        #expect(inspect(13).interval == morning)
        #expect(inspect(13).seconds == 1260 && inspect(13).duration == "21m")
        #expect(inspect(14).interval == peak)
        #expect(inspect(14).duration == "60m" && !inspect(14).isPeak)
        #expect(inspect(nil).interval == peak && inspect(nil).isPeak)
        let dayOnly = PilaTimeSelection(dayKey: day)
        #expect(dayOnly.readout(intervals: [], dayTotal: 120, weekLongest: 0, peakHour: false).seconds == 120)
        #expect(PilaTimeSelection(dayKey: day, hour: 1).readout(intervals: [], dayTotal: 120,
            weekLongest: 0, peakHour: true).seconds == 0)
    }

    @Test("Week pins disappear before scope synchronization and cannot return after a round trip")
    func weekPinScope() {
        func scope(_ filter: UsageSourceFilter = .all, mask: Int = 7, revision: UInt64 = 0,
                   mode: TelemetryVisualMode = .pila) -> PilaTimeScope {
            .init(interaction: .init(usageFilter: filter, effectiveSourcesMask: mask, deviceScopeRevision: revision),
                  visualMode: mode)
        }
        let original = scope()
        let pin = PilaTimeSelection(dayKey: "2026-12-08", hour: 13)
        for changed in [scope(.codex), scope(mask: 3), scope(revision: 1), scope(mode: .classic), scope(mode: .instrument)] {
            var inspection = PilaTimeInspection(scope: original, target: pin)
            #expect(inspection.selection(in: original, week: [pin.dayKey]) == pin)
            #expect(inspection.selection(in: changed, week: [pin.dayKey]) == nil)
            #expect(inspection.target == pin)
            inspection.syncScope(changed)
            #expect(inspection.target == nil)
            inspection.syncScope(original)
            #expect(inspection.selection(in: original, week: [pin.dayKey]) == nil)
        }
    }

    @Test("Month and year selection keeps a non-peak day until the week changes")
    func weekForwarding() throws {
        let monday = try #require(TimeLogic.date(fromDayKey: "2026-12-07"))
        let week = TimeLogic.weekDayKeys(monday: monday)
        let year = PilaYearHalftoneField.build(year: 2026, secondsByDay: [week[0]: 60, week[1]: 600], todayKey: week[6])
        let cell = try #require(year.cells.first { $0.dayKey == week[0] })
        let fromYear = try #require(year.hitTest(col: cell.col, row: cell.row))
        let weeks = TimeLogic.weeksOfMonth(year: 2026, month: 12)
        let scope = PilaTimeScope(interaction: .init(usageFilter: .all, effectiveSourcesMask: 7, deviceScopeRevision: 3),
                                  visualMode: .pila)
        for key in ["2026-12-07", fromYear] {
            let selection = PilaTimeSelection(dayKey: key)
            let target = try #require(selection.weekIndex(in: weeks))
            let destination = TimeLogic.weekDayKeys(monday: weeks[target])
            #expect(destination == week)
            var inspection = PilaTimeInspection(scope: scope)
            inspection.setTarget(selection)
            inspection.syncScope(scope)
            #expect(inspection.selection(in: scope, week: []) == nil)
            #expect(inspection.selection(in: scope, week: destination) == selection)
            let nextWeek = TimeLogic.weekDayKeys(monday: weeks[target + 1])
            #expect(inspection.selection(in: scope, week: nextWeek) == nil)
            inspection.reset()
            #expect(inspection.selection(in: scope, week: destination) == nil)
        }
    }

    @Test("Year padding never hits. Monthly peak trail uses the same Monday grid")
    func years() throws {
        for (year, columns, count) in [(2026, 53, 365), (2012, 54, 366)] {
            let first = "\(year)-01-01", last = "\(year)-12-31"
            let times = [first: 1, "\(year)-01-02": 1, last: 4, "2025-04-01": 800, "\(year)-06-30": -1]
            let field = PilaYearHalftoneField.build(year: year, secondsByDay: times, todayKey: last)
            let start = try #require(TimeLogic.yearGridStartMonday(year: year))
            #expect(field.columnCount == columns && field.rowCount == 7)
            #expect(field.cells.count == columns * 7)
            #expect(Set(field.cells.compactMap(\.dayKey)).count == count)
            #expect(field.cells.filter(\.isToday).compactMap(\.dayKey) == [last])
            #expect(field.peakPathDayKeys == [first, last])
            #expect(field.peakPathPoints.count == 2)
            for cell in field.cells {
                let day = field.hitTest(col: cell.col, row: cell.row)
                #expect(day == cell.dayKey)
                #expect((day != nil) == cell.isInYear)
                if let day {
                    #expect(day.hasPrefix("\(year)-"))
                    let pos = try #require(TimeLogic.gridPosition(dayKey: day, startMonday: start))
                    #expect(pos.col == cell.col && pos.row == cell.row)
                    #expect(cell.isPeakNode == field.peakPathDayKeys.contains(day))
                    #expect((0...1).contains(cell.normalizedIntensity))
                }
            }
            for (key, point) in zip(field.peakPathDayKeys, field.peakPathPoints) {
                #expect(field.hitTest(col: point.col, row: point.row) == key)
            }
            #expect(field.hitTest(col: columns, row: 0) == nil)
            #expect(field.hitTest(col: 0, row: -1) == nil)
        }
    }
}

extension PilaFoundationTests {
    @Test func openDial() throws {
        for (raw, full, tail) in [(0.0, 0, 0.0), (0.025, 1, 0), (0.5, 20, 0), (0.78, 31, 0.2),
                                  (1, 40, 0), (-1, 0, 0), (2, 40, 0), (.nan, 0, 0), (.infinity, 0, 0)] {
            let ring = PilaDotRingDialLayout.build(remainingFraction: raw)
            #expect(ring.dots.count == 40)
            #expect(ring.dots.filter { $0.fillFraction == 1 }.count == full)
            for dot in ring.dots {
                let expected = dot.index < full ? 1 : dot.index == full ? tail : 0
                #expect(abs(dot.fillFraction - expected) < 1e-12)
                #expect(abs(hypot(dot.xNorm - 0.5, dot.yNorm - 0.5) - 0.39) < 1e-12)
            }
            #expect(ring.dots[0].xNorm < 0.5 && ring.dots[39].xNorm > 0.5)
            #expect(ring.dots[0].yNorm > 0.5 && ring.dots[39].yNorm > 0.5)
            #expect(ring.expectedMarkerPoint == nil && ring.paceDelta == nil)
            #expect(ring.geometryDigest == PilaDotRingDialLayout.build(remainingFraction: ring.remainingFraction).geometryDigest)
        }
        func dial(_ eta: Double?, _ reset: Double? = 300, _ expected: Double = 0.5) -> PilaDotRingDialLayout {
            .build(remainingFraction: 0.75, expectedRemainingFraction: expected, secondsToReset: reset, secondsToExhaustion: eta)
        }
        let risk = dial(100)
        let point = try #require(risk.expectedMarkerPoint)
        #expect(abs(point.x - 0.5) < 1e-10 && abs(point.y - 0.035) < 1e-10)
        #expect(risk.paceDelta == 0.25 && risk.earlyDepletionSeconds == 200)
        #expect(dial(nil, nil, .nan).expectedMarkerPoint == nil)
        #expect(dial(100, 300, 2).expectedRemainingFraction == 1)
        #expect(dial(100, 300, -1).expectedRemainingFraction == 0)
        #expect(dial(100, 300, 0.4).geometryDigest != risk.geometryDigest)
        #expect(dial(nil).geometryDigest != risk.geometryDigest)
        for invalid: Double? in [nil, 0, -1, .nan, .infinity, 300, 301] {
            #expect(dial(invalid).earlyDepletionSeconds == nil)
            #expect(dial(301, invalid).earlyDepletionSeconds == nil)
        }
        var hashes = Set<UInt64>()
        for value in [-0.0, 0, .nan, .infinity, -.infinity] {
            var digest = PilaGeometryDigest()
            digest.combine(value)
            hashes.insert(digest.value)
        }
        #expect(hashes == [0xa8c7f832281a39c5])
    }

    @Test func hourCellsAndBand() throws {
        let key = "2026-12-07"
        let monday = try #require(TimeLogic.date(fromDayKey: key))
        let span = ActiveInterval(startSec: 13 * 3600 + 59 * 60, endSec: 18 * 3600 + 40 * 60)
        let short = [ActiveInterval(startSec: 0, endSec: 1), .init(startSec: 100, endSec: 189)]
        let grid = PilaTimeWeekGridLayout.build(monday: monday,
            days: [key: .init(intervals: [span] + short, totalSeconds: span.durationSeconds + 90)], todayKey: key)
        #expect(grid.cells.count == 168 && grid.dayTotals.count == 7)
        #expect(grid.weekLongestIntervalSeconds == span.durationSeconds && grid.maxHourSeconds == 3600)
        #expect(grid.cell(dayIndex: 0, hour: 0)?.hourActiveMinutes == 2)
        #expect(grid.accent(atMinute: 13 * 60) == .init(col: 13, row: 0))
        #expect(grid.accent(atMinute: 12 * 60) == .init(col: 0, row: 0))
        #expect(grid.accent(atMinute: 19 * 60) == .init(col: 18, row: 0))
        let first = try #require(grid.cell(dayIndex: 0, hour: 13))
        #expect(first.hourActiveMinutes == 1 && first.hourActiveSeconds == 60 && !first.isPeakHour)
        #expect(first.isToday && first.containingInterval == span)
        #expect(grid.cell(dayIndex: 0, hour: 14)?.hourActiveMinutes == 60)
        let empty = try #require(grid.cell(dayIndex: 0, hour: 19))
        #expect(empty.hourActiveMinutes == 0 && empty.containingInterval == nil && !empty.isPeakHour)
        #expect(grid.hitTest(normX: 13.5 / 24, normY: 0) == first)
        #expect(grid.hitTest(normX: 1, normY: 1) == grid.cells.last)
        #expect(grid.hitTest(normX: .nan, normY: 0) == nil && grid.cell(dayIndex: 0, hour: 24) == nil)
        let band = PilaDayTimelineLayout.build(dayKey: key, intervals: [span, .init(startSec: 86399, endSec: 90000),
            .init(startSec: -40, endSec: 60), .init(startSec: 2, endSec: 1), .init(startSec: 1, endSec: 1)])
        #expect(band.segments.map(\.startMinute) == [0, 839, 86399.0 / 60])
        #expect(band.segments.last?.endMinute == 1440 && band.segments.last?.endFraction == 1)
        #expect(band.totalSeconds == span.durationSeconds + 61)
    }

    @Test func calendarGrids() {
        let month = PilaTimeMonthGridLayout.build(year: 2024, month: 2,
            secondsByDay: ["2024-01-31": 999, "2024-02-01": 30, "2024-02-04": 70, "2024-02-05": 90, "2024-02-29": 50],
            todayKey: "2024-02-29")
        #expect(month.cells.count == 42 && month.activeDayCount == 4 && month.elapsedDayCount == 29)
        #expect(month.accent == .init(col: 3, row: 4))
        #expect(month.weekTotals == [100, 90, 0, 0, 50, 0] && month.monthTotalSeconds == 240)
        #expect(month.hitTest(normX: 0, normY: 0) == nil && month.cell(col: 7, row: 0) == nil)
        for cell in month.cells where cell.isInMonth {
            #expect(month.hitTest(normX: (Double(cell.col) + 0.5) / 7, normY: (Double(cell.row) + 0.5) / 6) == cell)
        }
        for (year, count) in [(2012, 54), (2026, 53)] {
            let times = ["\(year)-01-01": 3600, "\(year)-01-02": 3600, "\(year)-12-31": 1800]
            let grid = PilaTimeYearGridLayout.build(year: year, secondsByDay: times)
            #expect(grid.accent == nil)
            let lastDay = PilaTimeYearGridLayout.build(year: year, secondsByDay: times, todayKey: "\(year)-12-31")
            #expect(lastDay.accent?.col == count - 1)
            #expect(grid.columnCount == count && grid.cells.count == count * 7)
            #expect(!grid.hasPeakPolyline && grid.monthlyPeakDayKeys == ["\(year)-01-01", "\(year)-12-31"])
            #expect(grid.monthlyPeakPoints.compactMap { grid.cell(col: $0.col, row: $0.row)?.dayKey } == grid.monthlyPeakDayKeys)
            #expect(grid.monthlyColumns.columns.count == 12 && grid.monthlyColumns.columns.last?.heightFraction == 0.25)
            for cell in grid.cells {
                let hit = grid.hitTest(normX: (Double(cell.col) + 0.5) / Double(count), normY: (Double(cell.row) + 0.5) / 7)
                #expect(hit?.dayKey == cell.dayKey)
            }
            #expect(grid.cell(col: -1, row: 1) == nil && grid.hitTest(normX: 0, normY: 2) == nil)
        }
    }
}

@Suite("Pila v4.1 · dot ring")
struct PilaDotRingTests {
    @Test(arguments: [88.0, 112, 118, 128, 134, 144])
    func opticalBoundsAndWeights(diameter: Double) throws {
        let scale = diameter / 128
        for value in [0, 1, 5, 8, 11, 36, 78, 88, 99, 100] {
            let dial = PilaDotRingDialLayout.build(remainingFraction: Double(value) / 100)
            let stamp = dial.numeralLayout(dialDiameter: diameter)
            let bare = PilaDotStampFont.numeralLayout(for: value, dialDiameter: diameter, includePercent: false)
            let shift = stamp.digitMinX - bare.digitMinX
            #expect(shift < 0)
            #expect(stamp.digitDots == bare.digitDots.map {
                PilaDotNumeralDot(x: $0.x + shift, y: $0.y, diameter: $0.diameter)
            })
            #expect(bare.percentDots.isEmpty)
            #expect(stamp.geometryDigest != bare.geometryDigest)
            #expect(stamp.trimmedLeadingColumns == (String(value).hasPrefix("1") ? 1 : 0))
            let left = try #require(stamp.digitDots.map { $0.x - $0.diameter / 2 }.min())
            let right = try #require(stamp.digitDots.map { $0.x + $0.diameter / 2 }.max())
            #expect(abs(left - stamp.digitMinX) < 1e-9)
            #expect(abs(right - stamp.digitMaxX) < 1e-9)
            for layout in [stamp, bare] {
                let minX = try #require(layout.allDots.map { $0.x - $0.diameter / 2 }.min())
                let maxX = try #require(layout.allDots.map { $0.x + $0.diameter / 2 }.max())
                #expect(abs(minX - layout.totalMinX) < 1e-9)
                #expect(abs(maxX - layout.totalMaxX) < 1e-9)
                #expect(abs((minX + maxX) / 2 - diameter / 2) < 1e-9, "Value \(value)")
            }
            #expect(abs((bare.digitMinX + bare.digitMaxX) / 2 - diameter / 2) < 1e-9)
            #expect(stamp.digitPitch == (value < 100 ? 4.5 : 3.5) * scale)
            #expect(stamp.digitDotDiameter == max(1.4, (value < 100 ? 2.5 : 2.0) * scale))
            #expect(stamp.percentPitch == (value < 100 ? 3.0 : 2.5) * scale)
            #expect(stamp.percentDotDiameter == max(1.4, 1.5 * scale))
            #expect(stamp.digitDots.allSatisfy { $0.diameter == stamp.digitDotDiameter })
            #expect(stamp.percentDots.allSatisfy { $0.diameter == stamp.percentDotDiameter })
            let suffix = try #require(stamp.percentDots.map(\.x).min())
            #expect(abs(suffix - right - stamp.percentPitch - stamp.percentDotDiameter / 2) < 1e-9)
            #expect(stamp.percentDots.map(\.y).max() == stamp.digitDots.map(\.y).max())
            #expect(stamp.minRingClearance >= 3.7 * scale)
        }
    }

    @Test(arguments: [true, false])
    func entirePercentRange(includePercent: Bool) throws {
        for value in 0...100 {
            let stamp = PilaDotNumeralLayout.build(value: value, includePercent: includePercent)
            #expect(abs((stamp.totalMinX + stamp.totalMaxX) / 2 - 64) < 1e-9, "Value \(value)")
            let radius = try #require(stamp.allDots.map { hypot($0.x - 64, $0.y - 64) + $0.diameter / 2 }.max())
            #expect(abs(stamp.minRingClearance - (128 * 0.39 - 1.3 - radius)) < 1e-9)
            #expect(stamp.minRingClearance >= 3.7, "Value \(value)")
            #expect(stamp == PilaDotStampFont.numeralLayout(for: value, includePercent: includePercent))
        }
    }

    @Test func invalidNumeralInputs() {
        #expect(PilaDotNumeralLayout.build(value: -1) == .build(value: 0))
        #expect(PilaDotNumeralLayout.build(value: 101) == .build(value: 100))
        #expect(PilaDotNumeralLayout.build(value: 78, dialDiameter: .nan).minRingClearance == 0)
    }

    @Test func endpointAndRamp() throws {
        let empty = PilaDotRingDialLayout.build(remainingFraction: 0)
        #expect(empty.lastFilledDotIndex == nil)
        #expect(empty.urgentGlowPoint == nil)
        for (fraction, index) in [(0.001, 0), (0.08, 3), (0.36, 14), (0.78, 31), (1.0, 39)] {
            let dial = PilaDotRingDialLayout.build(remainingFraction: fraction)
            #expect(dial.lastFilledDotIndex == index)
            let point = try #require(dial.urgentGlowPoint)
            #expect(point.x == dial.dots[index].xNorm && point.y == dial.dots[index].yNorm)
            let angle = (130 + 280 * Double(index) / 39) * .pi / 180
            #expect(abs(point.x - 0.5 - cos(angle) * 0.39) < 1e-12)
            #expect(abs(point.y - 0.5 - sin(angle) * 0.39) < 1e-12)
        }
        let ramp = (0...39).map { PilaDotRingDialLayout.ceramicMixFactor(index: $0, endIndex: 39) }
        #expect(ramp.first == 0 && ramp.last == 1)
        #expect(ramp == ramp.sorted())
        #expect(abs(ramp[37] - (0.77 * 37 / 39 + 0.115)) < 1e-12)
        #expect(PilaDotRingDialLayout.ceramicMixFactor(index: 0, endIndex: 0) == 0.23)
    }
}

extension PilaV36BoundaryTests {
    @Test func exactTapeEdges() {
        let spans = [(0, 1), (2, 62), (63, 123), (130, 600), (86340, 86400)]
        let tape = PilaDayTimelineLayout.build(dayKey: "2026-12-16",
            intervals: spans.map { .init(startSec: $0.0, endSec: $0.1) })
        #expect(tape.segments.count == spans.count)
        var lastEnd = -1.0
        for (segment, span) in zip(tape.segments, spans) {
            let mark = segment.tapeMark(width: 368)
            #expect(mark.start == Double(span.0) / 86400 * 368)
            #expect(mark.end == Double(span.1) / 86400 * 368)
            #expect(mark.isTick == (span.1 - span.0 <= 60))
            #expect(mark.start > lastEnd)
            lastEnd = mark.end
        }
    }

    @Test func yearDotsKeepPositiveDaysDistinct() {
        let field = PilaYearHalftoneField.build(year: 2026,
            secondsByDay: ["2026-01-01": 1, "2026-01-02": 60, "2026-01-03": 86400])
        let cells = field.cells.filter(\.isInYear).sorted { $0.seconds < $1.seconds }
        let radii = cells.map { $0.dotRadius(maxRadius: 2.3) }
        #expect(radii == radii.sorted())
        #expect(radii.last == 2.3)
        #expect(zip(cells, radii).allSatisfy { $0.seconds > 0 ? $1 >= 1 : $1 <= 0.6 })
    }
}

@Suite("Pila v4.1 · Plan presentation")
struct PilaPlanPresentationTests {
    let now = Date(timeIntervalSince1970: 1_800_500_000)

    func window(_ id: String, source: AgentSource = .codex, remaining: Int = 40,
                eta: Double? = nil, age: Double = 0, reset: Double = 7200) -> PlanWindowSummary {
        let sample = now.addingTimeInterval(-age)
        let burn = eta.map {
            QuotaBurnProjection(burnPctPerHour: 10, projectedExhaustionAt: sample.addingTimeInterval($0),
                                secondsToExhaustion: $0, willExhaustBeforeReset: true)
        }
        return PlanWindowSummary(id: id, source: source, poolKind: source == .codex ? .codexScoped : .agyGemini5h,
            poolId: id, slot: 0, trackKey: id, label: id, durationSeconds: 18000, durationTag: "5H",
            isMain: false, observation: .observed, usedPercent: 100 - remaining, remainingPercent: remaining,
            resetAt: now.addingTimeInterval(reset), sampledAt: sample, pace: nil, burnProjection: burn)
    }

    func summary(_ windows: [PlanWindowSummary]) -> PlanSourceSummary {
        PlanSourceSummary(source: windows[0].source, status: .ready, isRefreshing: false, isOfflineCached: false,
                          notice: .none, planTier: nil, updatedAt: windows[0].sampledAt,
                          activeWindows: windows, expiredWindows: [])
    }

    @Test("The EARLY winner, ledger and source detail use one partition at the reset boundary")
    func deckEvaluationBoundary() throws {
        // Same provider-local ID across sources. Only AGY's instance is on the upper face.
        let agy = window("shared", source: .antigravity, remaining: 30, eta: 600, reset: 680)
        let codex = window("shared", remaining: 60, eta: 300, reset: 340)
        let tight = window("tight", remaining: 40)
        let extra = window("extra", remaining: 20)
        let inputs = [summary([agy]), summary([codex, tight, extra])]
        let deck = PilaPlanDeck(inputs, now: now)
        #expect(deck.winner == codex)
        #expect(deck.lamp == .warning)
        #expect(deck.columns.flatMap(\.upper) == [agy, tight])
        #expect(deck.columns.flatMap(\.lower) == [codex, extra])
        #expect(deck.columns[1].windows.primary == [codex, tight])
        #expect(deck.columns[1].windows.secondary == [extra])
        #expect(deck.columns.allSatisfy { $0.windows.evaluatedAt == now })
        #expect(deck.expanded(nil, visible: true) == nil)
        #expect(deck.expanded(.codex, visible: true) == .codex)
        let moved = PilaPlanDeck(inputs, now: now.addingTimeInterval(40))
        #expect(moved.winner == agy)
        #expect(moved.lamp == .focal(PlanWindowKey(agy)))
        let ended = PilaPlanDeck(inputs, now: now.addingTimeInterval(80))
        #expect(ended.winner == nil)
        #expect(ended.lamp == .healthy)
        let otherAlert = PilaOrbCandidate(id: "shell.live", role: .micro, priority: .p1, semantic: .rose,
                                          faceId: "shell.tabbar", specificity: 1)
        for sample in [deck, moved, ended] {
            let lamp = try #require(sample.lamp.candidate)
            #expect(lamp.faceId == "plan.quota" && lamp.cardId == "plan.quota")
            #expect(lamp.role == (sample.winner == agy ? .focalLamp : .lamp))
            #expect(lamp.semantic == (sample.winner == nil ? .mint : .coral))
            #expect(PilaOrbBudget.grants(for: [otherAlert, lamp]).contains(lamp.id))
        }
    }

    @Test("Every gauge diameter scales both the ring and the entire pace marker")
    func gaugeExtents() throws {
        let inputs = [summary([window("one")]), summary([window("two", source: .antigravity)]),
                      summary([window("three", source: .claudeCode)])]
        for (count, width, diameter) in [(1, 171.0, 128.0), (2, 168, 112), (3, 112, 88)] {
            let deck = PilaPlanDeck(Array(inputs.prefix(count)), now: now)
            let layout = PilaPlanGrid(deck)
            #expect(layout.width == width && layout.diameter == diameter)
            let metrics = PilaDotRingDialLayout.Metrics(dialDiameter: layout.diameter)
            #expect(metrics.markerDiameter == 5.5 * diameter / 128)
            #expect(metrics.markerStroke == diameter / 128)
            for step in 0...100 {
                let dial = PilaDotRingDialLayout.build(remainingFraction: 0.5, expectedRemainingFraction: Double(step) / 100)
                let point = try #require(dial.expectedMarkerPoint)
                let radius = hypot(point.x - 0.5, point.y - 0.5) * diameter
                #expect(radius + (metrics.markerDiameter + metrics.markerStroke) / 2 < diameter / 2)
            }
        }
    }

    @Test func focusFollowsLivePrimaryDials() {
        let cached = window("cached", eta: 2000, age: 900)
        let live = window("live", source: .antigravity, eta: 1800, reset: 1860)
        let pools = summary([cached, window("second"), window("band", eta: 10),
                             window("4"), window("5"), window("6"), window("hidden", eta: 1)])
        let focus = PilaPlanFocus([pools, summary([live])], single: false)
        #expect(focus.winner(at: now) == live)
        #expect(focus.winner(at: now.addingTimeInterval(60)) == cached)
        #expect(focus.winner(at: now.addingTimeInterval(5200)) == nil)
        #expect(PilaPlanFocus([pools], single: true).winner(at: now) == cached)
        let promoted = summary(Array(pools.activeWindows.prefix(4)))
        #expect(PilaPlanFocus([promoted], single: true).winner(at: now)?.id == "band")
    }

    @Test func hiddenCriticalPoolHasNoETA() {
        let safe = (1...6).map { window(String($0)) }
        let hidden = window("hidden", remaining: 5)
        #expect(hidden.burnProjection == nil)
        let pools = PilaPlanWindows(summary(safe + [hidden]), isSingleSource: true)
        #expect(pools.presentationRisk(isOverflowExpanded: false)?.window == hidden)
        #expect(pools.presentationRisk(isOverflowExpanded: true) == nil)
        let safePools = PilaPlanWindows(summary(safe + [window("safe")]), isSingleSource: false)
        #expect(safePools.presentationRisk(isOverflowExpanded: false) == nil)
    }

    @Test func hiddenSeverityBeforeETAAndStableTies() {
        let safe = (1...6).map { window(String($0)) }
        let eight = window("eight", remaining: 8)
        let two = window("two", remaining: 2)
        let zero = window("zero", remaining: 0)
        let later = window("later", remaining: 2, eta: 2100)
        let earlier = window("earlier", remaining: 2, eta: 2200, age: 200)
        let tied = window("tied", remaining: 2, eta: 2000)
        func winner(_ hidden: [PlanWindowSummary]) -> PlanWindowSummary? {
            PilaPlanWindows(summary(safe + hidden), isSingleSource: false)
                .presentationRisk(isOverflowExpanded: false)?.window
        }
        #expect(winner([eight, two]) == two)
        #expect(winner([eight, two, zero]) == zero)
        #expect(winner([two, later]) == later)
        #expect(winner([two, later, earlier, tied]) == earlier)
        #expect(winner([tied, earlier]) == tied)
        #expect(winner([window("urgent", remaining: 8, eta: 60), two]) == two)
        #expect(winner([zero, window("also-empty", remaining: 0)]) == zero)
    }

    @Test func hiddenDepletionRanksRemainingBeforeETARegardlessOfAlertLevel() {
        let safe = (1...6).map { window(String($0)) }
        let lower = window("lower", remaining: 15, eta: 3600)
        let earlier = window("earlier", remaining: 40, eta: 2100)
        let urgent = window("urgent", remaining: 40, eta: 600)
        #expect(!lower.pilaCritical && !earlier.pilaCritical && urgent.pilaCritical)
        for other in [earlier, urgent] {
            for hidden in [[lower, other], [other, lower]] {
                let pools = PilaPlanWindows(summary(safe + hidden), isSingleSource: false)
                let collapsed = pools.presentationRisk(isOverflowExpanded: false)
                #expect(collapsed?.window == lower && collapsed?.kind == .hiddenUrgent)
                #expect(collapsed?.localizationKey == "pilaHiddenPoolUrgentRiskNote")
                let expanded = pools.presentationRisk(isOverflowExpanded: true)
                #expect(expanded?.window == other && expanded?.kind == .lowerEarlier)
            }
        }
    }

    @Test func hiddenCriticalPrecedesVisibleRiskOnlyWhileCollapsed() {
        let visible = window("visible", eta: 2100)
        let shown = [window("primary", eta: 3600), window("2"), visible, window("4"), window("5"), window("6")]
        for remaining in [0, 2, 8] {
            let low = window("low", remaining: remaining)
            let pools = PilaPlanWindows(summary(shown + [low]), isSingleSource: false)
            let collapsed = pools.presentationRisk(isOverflowExpanded: false)
            #expect(collapsed?.window == low && collapsed?.kind == .hiddenLow)
            #expect(collapsed?.localizationKey == "pilaHiddenPoolLowRiskNote")
            let expanded = pools.presentationRisk(isOverflowExpanded: true)
            #expect(expanded?.window == (remaining == 0 ? low : visible))
            #expect(expanded?.kind == .lowerEarlier && expanded?.localizationKey == "pilaOtherPoolRiskNote")
        }
        let visibleOnly = PilaPlanWindows(summary(shown + [window("safe")]), isSingleSource: false)
        #expect(visibleOnly.presentationRisk(isOverflowExpanded: false)?.kind == .lowerEarlier)
    }

    @Test func riskCopyAndLayoutFollowDisclosure() {
        let shown = [window("primary", eta: 3600)] + (2...6).map { window(String($0)) }
        let earlier = window("earlier", eta: 2100)
        let hiddenETA = PilaPlanWindows(summary(shown + [earlier]), isSingleSource: false)
        let collapsed = hiddenETA.presentationRisk(isOverflowExpanded: false)
        #expect(collapsed?.kind == .hiddenEarlier && collapsed?.localizationKey == "pilaHiddenPoolEarlierRiskNote")
        #expect(hiddenETA.presentationRisk(isOverflowExpanded: true)?.kind == .lowerEarlier)

        let urgent = summary([window("primary", eta: 300)] + shown.dropFirst() + [window("urgent", eta: 600)])
        let urgentPools = PilaPlanWindows(urgent, isSingleSource: false)
        #expect(urgentPools.presentationRisk(isOverflowExpanded: false)?.kind == .hiddenUrgent)
        #expect(urgentPools.presentationRisk(isOverflowExpanded: true) == nil)
        for single in [false, true] {
            for expanded in [false, true] {
                for extra in [earlier, window("safe"), window("low", remaining: 2), window("empty", remaining: 0)] {
                    let source = summary(shown + [extra])
                    let risk = PilaPlanWindows(source, isSingleSource: single).presentationRisk(isOverflowExpanded: expanded)
                    let layout = PlanSummaryBuilder.detailLayoutBucket(for: source, snapshot: nil, visualMode: .pila,
                        isOverflowExpanded: expanded, isSingleSource: single)
                    #expect((layout.extrasMask & (1 << 12) != 0) == (risk != nil))
                    if expanded { #expect(risk == nil || risk?.kind == .lowerEarlier) }
                }
            }
        }
    }

    @Test func claudeWeeklyRiskUsesTheSamePartitionAsTheDials() {
        let reset = now.addingTimeInterval(7200)
        let quota = PlanQuotaSnapshot(
            fiveHour: PlanQuotaWindowInput(label: "5h", utilization: 25, resetsAt: reset),
            sevenDay: PlanQuotaWindowInput(label: "7d", utilization: 100, resetsAt: reset),
            sevenDaySonnet: PlanQuotaWindowInput(label: "Sonnet", utilization: 15, resetsAt: reset))
        let source = PlanSummaryBuilder.buildSourceSummary(source: .claudeCode,
            phase: .ready(snapshot: quota, source: .live, updatedAt: now, notice: .none),
            burnProjector: QuotaBurnProjector(), now: now)
        let paired = PilaPlanWindows(source, isSingleSource: false)
        #expect(paired.primary.map(\.poolKind) == [.claudeAccount5h, .claudeSonnet7d])
        #expect(paired.presentationRisk(isOverflowExpanded: false)?.window.poolKind == .claudeAccount7d)
        let single = PilaPlanWindows(source, isSingleSource: true)
        #expect(single.primary == source.activeWindows && single.secondary.isEmpty)
        for solo in [false, true] {
            let layout = PlanSummaryBuilder.detailLayoutBucket(for: source, snapshot: quota, visualMode: .pila,
                                                                isSingleSource: solo)
            #expect((layout.extrasMask & (1 << 12) != 0) == !solo)
        }
    }

    @Test func paceMarkersShareReadoutTime() throws {
        let pool = window("pace")
        let start = try #require(pool.pilaPace(at: now))
        let next = try #require(pool.pilaPace(at: now.addingTimeInterval(1800)))
        #expect(start.pilaRingPoint != next.pilaRingPoint)
        #expect(abs(start.pilaTickX(width: 186) - next.pilaTickX(width: 186) - 18.2) < 1e-9)
        #expect(next.paceDeltaPercent == start.paceDeltaPercent - 10)
        #expect(next.pilaRingPoint == PilaDotRingDialLayout.markerPoint(next.expectedRemainingFraction))
        #expect(pool.pilaPace(at: now.addingTimeInterval(7200)) == nil)
    }
}

@Suite("Pila v1.2 · civil clock")
struct PilaV12TimeTests {
    private let today = "2026-12-21"

    @Test("Tape collisions use the actual type widths at the same instant")
    func measuredClockWidths() throws {
        let calendar = AppDate.utcGregorian
        let now = try #require(calendar.date(from: .init(year: 2026, month: 12, day: 21, hour: 16, minute: 29)))
        func marker(clock: Double, tick: Double) -> PilaTimeNowMarkerLayout? {
            PilaTimeNowMarkerLayout.build(dayKey: today, todayKey: today, now: now, calendar: calendar,
                                          axisWidth: 352, clockWidth: clock, tickWidth: tick)
        }
        #expect(marker(clock: 24, tick: 10)?.hiddenFixedTicks == [])
        #expect(marker(clock: 32, tick: 10)?.hiddenFixedTicks == [18])
        #expect(marker(clock: 24, tick: 18)?.hiddenFixedTicks == [18])
        let midnight = try #require(PilaTimeNowMarkerLayout.build(dayKey: today, todayKey: today,
            now: calendar.startOfDay(for: now), calendar: calendar, axisWidth: 352, clockWidth: 34, tickWidth: 14))
        #expect(abs(midnight.clampedLabelFraction * 352 - 17) < 1e-9)
    }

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
                    dayKey: today, todayKey: today, now: now, calendar: calendar, axisWidth: width, clockWidth: 30, tickWidth: 12))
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
            #expect(PilaTimeNowMarkerLayout.build(dayKey: day, todayKey: today, now: now, axisWidth: 352, clockWidth: 30, tickWidth: 12) == nil)
        }
        #expect(PilaTimeNowMarkerLayout.build(dayKey: today, todayKey: today, now: now, axisWidth: 0, clockWidth: 30, tickWidth: 12) == nil)
    }

    @Test func daylightSavingGapAndRepeatedHour() throws {
        var calendar = AppDate.gregorian
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        func marker(_ day: String, month: Int, date: Int, utcHour: Int) throws -> PilaTimeNowMarkerLayout {
            let components = DateComponents(year: 2026, month: month, day: date, hour: utcHour, minute: 30)
            let now = try #require(AppDate.utcGregorian.date(from: components))
            return try #require(PilaTimeNowMarkerLayout.build(dayKey: day, todayKey: day, now: now,
                calendar: calendar, axisWidth: 296, clockWidth: 30, tickWidth: 12))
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

extension PilaV12TimeCostTokensTests {
    private func marker(day: String, now: Date, zone: TimeZone, width: Double = 296) -> PilaTimeNowMarkerLayout? {
        var calendar = AppDate.gregorian
        calendar.timeZone = zone
        let identity = ScanCalendarIdentity.make(now: now, timeZone: zone)
        return PilaTimeNowMarkerLayout.build(dayKey: day, todayKey: identity.localDayKey,
                                             now: now, calendar: calendar, axisWidth: width, clockWidth: 30, tickWidth: 12)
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
}
