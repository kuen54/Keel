import Foundation
import Testing
@testable import KeelCore

@Suite("Pila micrographics")
struct PilaPrimitivesTests {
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


    @Test("Independent, centered dot bands clear paper on both axes")
    func ticket() throws {
        for axis in [PilaSeamAxis.horizontalSeam, .verticalSeam] {
            let m = PilaBridgeTicketMetrics(axis: axis)
            for length in [172.0, 180, 200, 240, 280, 396] {
                let horizontal = axis == .horizontalSeam
                let w = horizontal ? length : 396
                let h = horizontal ? 220 : length
                let result = PilaBridgeTicketGeometry.dotSegments(inWidth: w, height: h, splitOffset: 116, metrics: m)
                let dots = PilaBridgeTicketGeometry.dotCenters(inWidth: w, height: h, splitOffset: 116, metrics: m)
                #expect(dots == result.leadingDots + result.trailingDots)
                #expect(result.bridgeStart == length / 2 - 10)
                #expect(result.bridgeEnd == length / 2 + 10)
                #expect(result.leadingDots.count == result.trailingDots.count)
                if length == 396 { #expect((12...16).contains(result.leadingDots.count)) }
                for (band, coverage) in [(result.leadingDots, result.leadingCoverage), (result.trailingDots, result.trailingCoverage)] {
                    let offsets = band.map { horizontal ? $0.x : $0.y }
                    let first = try #require(offsets.first)
                    let last = try #require(offsets.last)
                    #expect((0.65...0.78).contains(coverage))
                    #expect(abs((last - first) / result.bridgeStart - coverage) < 1e-10)
                    let pitch = (last - first) / Double(offsets.count - 1)
                    for (i, offset) in offsets.enumerated() {
                        #expect(abs(offset - first - pitch * Double(i)) < 1e-10)
                        #expect(offset >= 14 && offset <= length - 14)
                        #expect(offset <= result.bridgeStart - 10 || offset >= result.bridgeEnd + 10)
                        #expect((horizontal ? band[i].y : band[i].x) == 116)
                    }
                }
            }
        }
        for dim in [0, -1, 8, 32, 60, Double.nan, .infinity] {
            let bands = PilaBridgeTicketGeometry.dotSegments(inWidth: dim, height: 50, splitOffset: 20, metrics: .init())
            #expect(bands.leadingDots.isEmpty && bands.trailingDots.isEmpty)
            #expect(bands.bridgeStart.isFinite && bands.bridgeEnd.isFinite)
            #expect(bands.leadingCoverage == 0 && bands.trailingCoverage == 0)
        }
    }

    @Test("All icon masks and discrete stamp character bounds")
    func matrices() {
        let glyphs = PilaDotGlyphKind.allCases
        #expect(glyphs.count == 10)
        #expect(Set(glyphs.map(PilaDotGlyphCatalog.rows)).count == 10)
        for kind in glyphs {
            let grid = PilaDotGlyphCatalog.grid(for: kind)
            #expect(grid.count == 9)
            #expect(grid.allSatisfy { $0.count == 9 })
            #expect(grid.joined().contains(true))
            #expect(PilaDotGlyphCatalog.rows(for: kind).allSatisfy { $0 < 512 })
            if kind == .cube { #expect(grid.allSatisfy { $0.contains(true) }) }
        }
        for ch in "0123456789%ABCDEFGHIJKLMNOPQRSTUVWXYZ-.:/+" {
            let glyph = PilaDotStampFont.glyphPoints(for: String(ch))
            #expect(glyph.width == 5 && glyph.height == 7)
            #expect(!glyph.points.isEmpty)
            #expect(glyph.points.allSatisfy { (0..<5).contains($0.col) && (0..<7).contains($0.row) })
            #expect(glyph == PilaDotStampFont.glyphPoints(for: ch.lowercased()))
        }
        let stamp = PilaDotStampFont.glyphPoints(for: "200 OK")
        #expect(stamp.width == 35)
        #expect(PilaDotStampFont.glyphPoints(for: "0").points.contains(.init(col: 2, row: 3)))
        #expect(PilaDotStampFont.glyphPoints(for: "A?B") == PilaDotStampFont.glyphPoints(for: "A B"))
        #expect(PilaDotStampFont.glyphPoints(for: "").width == 0)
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

    @Test("Path and relay share a title and display each distinct detail once")
    func delegationDisplay() throws {
        let root = SessionInfo(pid: 1, sessionId: "parent", cwd: "/repo", status: .busy)
        let child = SessionKey(source: .codex, rawId: "child")
        func check(snapshot: String? = nil, title: String? = nil, activity: String? = nil, job: String = "job",
                   error: String? = nil, tool: String? = nil, phase: String? = nil,
                   expectedTitle: String, detail: String? = nil) throws {
            let item = DelegationItem(key: .init(childSource: .codex, jobId: job, round: 100),
                parentSessionKey: root.sessionKey, childSessionKey: child, childSource: .codex, round: 100,
                state: .running, kind: .syntheticActive, urgency: .none, waitingToolName: tool, title: title,
                liveActivity: activity, errorSummary: error, phase: phase)
            let resolution = DelegationResolution(sessions: [root], delegationsByParent: [root.sessionKey: [item]])
            let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                                  filter: .all, visualMode: .pila)
            let input = PilaLivePathInput(projection: projection, titlesByKey: snapshot.map { [child: $0] } ?? [:])
            let path = PilaLivePathLayout.build(input: input)
            let node = try #require(path.visibleNodes.first { $0.rowKey == .delegation(item.key) })
            let row = input.delegationDisplay(for: item)
            #expect(node.title == row.title)
            #expect(row.title == expectedTitle)
            #expect(row.detail == detail)
        }
        try check(snapshot: " Snapshot ", title: "Radar review", activity: "Edit the radar layout",
                  expectedTitle: "Snapshot", detail: "Edit the radar layout")
        try check(snapshot: " ", title: "Radar review", activity: "Edit the radar layout",
                  expectedTitle: "Radar review", detail: "Edit the radar layout")
        try check(title: "Radar review", activity: " Radar review ", expectedTitle: "Radar review")
        try check(activity: "Edit", expectedTitle: "Edit")
        try check(error: "Error", tool: "Tool", expectedTitle: "job", detail: "Error · Tool")
        try check(activity: "EDIT", phase: "editing_files", expectedTitle: "EDIT")
        try check(job: "", phase: "thinking", expectedTitle: AgentSource.codex.displayName, detail: "THINK")
    }

    @Test("Path keeps qualified identities, selected overflow, relay pass-through and a single accent")
    func live() throws {
        func root(_ id: String, _ status: SessionStatus, source: AgentSource = .antigravity,
                  error: Bool = false) -> SessionInfo {
            .init(pid: 1, sessionId: id, cwd: "/same", status: status, hasError: error, source: source)
        }
        let roots = [root("same", .busy), root("same", .busy, source: .codex), root("err", .idle, error: true),
                     root("wait", .waiting), root("idle", .idle), root("done", .idle)]
        let parent = roots[0].sessionKey
        let child = DelegationItem(key: .init(childSource: .codex, jobId: "job", round: 1),
                                   parentSessionKey: parent, childSource: .codex, round: 1,
                                   state: .running, kind: .syntheticActive, urgency: .none)
        func path(_ sessions: [SessionInfo], selection: LiveRowKey? = nil,
                  sources: Set<AgentSource> = Set(AgentSource.allCases)) -> PilaLivePathLayout {
            let resolution = DelegationResolution(sessions: sessions, delegationsByParent: [parent: [child]])
            let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [roots[5].sessionKey],
                                                  filter: .all, activeSources: sources, visualMode: .pila)
            return .build(input: .init(projection: projection, selectedRowKey: selection, titlesByKey: [parent: "Snapshot title"]))
        }
        let layout = path(roots)
        #expect(layout == path(roots.reversed()))
        #expect(layout.totalCandidateCount == 7 && layout.overflowCount == 2)
        #expect(layout.visibleNodes.map(\.statusTone) == [.error, .waiting, .running, .running, .running])
        #expect(layout.visibleNodes.map(\.indexLabel) == ["01", "02", "03", "04", "05"])
        #expect(layout.visibleNodes[2].rowKey == .root(parent))
        #expect(layout.visibleNodes[2].title == "Snapshot title")
        #expect(layout.visibleNodes[3].title == "same")
        #expect(layout.visibleNodes[3].rowKey == .root(roots[1].sessionKey))
        #expect(layout.primaryAccentTone == .error)
        let relay = path(roots, sources: [.codex])
        #expect(relay.totalCandidateCount == 2)
        #expect(relay.visibleNodes.last?.identity == .delegation(delegationKey: child.key,
                                                               parentSessionKey: parent, childSessionKey: nil))
        for root in roots {
            let pinned = path(roots, selection: .root(root.sessionKey))
            #expect(pinned.visibleNodes.count == 5)
            #expect(pinned.visibleNodes.filter(\.isSelected).map(\.rowKey) == [.root(root.sessionKey)])
            #expect(pinned.visibleNodes.filter(\.isPrimaryAccent).count == 1)
            if root.status == .busy { #expect(pinned.primaryAccentTone == .running) }
            if root.sessionId == "done" || root.sessionId == "idle" {
                #expect(pinned.visibleNodes.last?.isSelected == true)
                #expect(pinned.primaryAccentTone == .error)
            }
        }
        #expect(path([roots[4]]).primaryAccentTone == nil)
        #expect(path([]).visibleNodes.isEmpty)
        let pinnedChild = path(roots + [root("extra", .busy)], selection: .delegation(child.key))
        #expect(pinnedChild.visibleNodes.last?.rowKey == .delegation(child.key))
        #expect(pinnedChild.visibleNodes.last?.isSelected == true)
        #expect(pinnedChild.visibleNodes.filter(\.isPrimaryAccent).map(\.rowKey) == [.delegation(child.key)])
        #expect(pinnedChild.overflowCount == 3)
        let quiet = path([roots[4], roots[5]])
        #expect(quiet.visibleNodes.map(\.statusTone) == [.done, .idle])
        #expect(quiet.visibleNodes.allSatisfy { !$0.isPrimaryAccent })
        #expect(layout.visibleNodes.allSatisfy { (0.12...0.88).contains($0.xNorm) && (0.14...0.86).contains($0.yNorm) })
        let dots = layout.halftoneGrid(cols: 41, rows: 33)
        #expect(dots.count == 41 * 33)
        #expect(dots.first?.xNorm == 0 && dots.first?.yNorm == 0)
        #expect(dots.last?.xNorm == 1 && dots.last?.yNorm == 1)
        #expect(dots.allSatisfy { (0...1).contains($0.density) && $0.radiusNorm > 0 })
        #expect(try #require(dots.map(\.density).max()) > 0.95)
    }

    @Test("Contact bridge has tangent handles, calibrated waist and finite fallback")
    func contact() throws {
        let g = PilaMetaballGeometry.solve()
        let mean = (g.r1 + g.r2) / 2
        #expect(abs(hypot(g.center1.x - g.center2.x, g.center1.y - g.center2.y) / mean - 3.65) < 1e-12)
        #expect(abs(g.halfNeck / mean - 0.36) < 1e-12)
        #expect(abs(g.holeRadius1 / g.r1 - 0.13) < 1e-12)
        #expect(abs(g.holeRadius2 / g.r2 - 0.13) < 1e-12)
        let upper = try #require(g.upper)
        let lower = try #require(g.lower)
        func midpoint(_ curve: PilaMetaballGeometry.Cubic) -> PilaPoint2D {
            .init(x: (curve.start.x + 3 * curve.control1.x + 3 * curve.control2.x + curve.end.x) / 8,
                  y: (curve.start.y + 3 * curve.control1.y + 3 * curve.control2.y + curve.end.y) / 8)
        }
        let a = midpoint(upper), b = midpoint(lower)
        #expect(abs(hypot(a.x - b.x, a.y - b.y) - 2 * g.halfNeck) < 1e-12)
        for curve in [upper, lower] {
            for (center, point, control) in [(g.center1, curve.start, curve.control1), (g.center2, curve.end, curve.control2)] {
                let dot = (point.x - center.x) * (control.x - point.x) + (point.y - center.y) * (control.y - point.y)
                #expect(abs(dot) < 1e-10)
            }
        }
        for ratio in [0, 1, 2, 100, Double.infinity, .nan, .greatestFiniteMagnitude] {
            let fallback = PilaMetaballGeometry.solve(.init(distanceRatio: ratio))
            #expect(!fallback.hasBridge)
            #expect(fallback.distance.isFinite && fallback.center1.x.isFinite && fallback.center2.y.isFinite)
        }
    }
}

@Suite("Pila v3 instruments")
struct PilaFoundationTests {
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

    @Test func throughput() {
        func bars(_ samples: [Double], working: Bool = true, thinking: Bool = false, current: Double = 22) -> PilaThroughputBarsLayout {
            .build(snapshot: .init(currentTPS: current, peakTPS: 22, perSessionTPS: [:], sparkline: samples,
                                   isWorking: working, shouldShowInNotch: !thinking, thinkingSessionCount: thinking ? 1 : 0),
                   isFilteredScope: true)
        }
        let samples = (1...22).map(Double.init)
        let live = bars(samples)
        #expect(live.isFilteredScope && live.isObserved)
        #expect(live.bars.count == 20 && live.bars.first?.tps == 3)
        #expect(live.frontierIndex == 19 && live.bars.filter(\.isFrontier).count == 1)
        #expect(live.bars.last?.heightFraction == 1)
        #expect(bars([4, 0]).frontierIndex == nil)
        #expect(bars(samples, thinking: true).isPrefillThinking)
        for paused in [bars(samples, working: false), bars(samples, thinking: true), bars(samples, current: 0)] {
            #expect(paused.frontierIndex == nil && paused.bars.allSatisfy { !$0.isFrontier })
            #expect(paused.bars.map(\.heightFraction) == live.bars.map(\.heightFraction))
            #expect(paused.geometryDigest == live.geometryDigest)
        }
        for empty in [bars([]), bars([.nan, -1]), .build(snapshot: .idle)] {
            #expect(empty.frontierIndex == nil)
            #expect(empty.bars.allSatisfy { !$0.isFrontier && $0.heightFraction == 0 })
            #expect(empty.geometryDigest != live.geometryDigest)
        }
    }

    @Test("Real tracker idle keeps only the dimmed curve within the same Live scope")
    func trackerIdleHistory() {
        var tracker = LiveTPSTracker()
        var history = PilaSparklineHistory<String>()
        let sample = OutputTokenSample(stepIndex: 1, timestamp: 100, outputTokens: 100, durationSeconds: 2)
        let busy = tracker.update(busySessionIds: ["worker"], samplesBySession: ["worker": [sample]], now: 100)
        let live = PilaThroughputBarsLayout.build(snapshot: busy)
        #expect(live.frontierIndex != nil)
        #expect(history.update(busy.sparkline, isWorking: busy.isWorking, scopeKey: "codex/all") == busy.sparkline)

        let idle = tracker.update(busySessionIds: [], samplesBySession: [:], now: 105)
        #expect(idle == .idle && idle.sparkline.isEmpty)
        func idleCurve(_ scope: String) -> [Double] {
            history.update(idle.sparkline, isWorking: idle.isWorking, scopeKey: scope)
        }
        let curve = idleCurve("codex/all")
        let paused = PilaThroughputBarsLayout.build(snapshot: .init(currentTPS: idle.currentTPS,
            peakTPS: idle.peakTPS, perSessionTPS: idle.perSessionTPS, sparkline: curve, isWorking: idle.isWorking))
        #expect(paused.geometryDigest == live.geometryDigest && paused.isObserved)
        #expect(paused.frontierIndex == nil && paused.bars.allSatisfy { !$0.isFrontier })
        #expect(idleCurve("codex/all") == busy.sparkline)
        #expect(idleCurve("codex/waiting").isEmpty)
        #expect(idleCurve("codex/all").isEmpty)
        _ = history.update(busy.sparkline, isWorking: true, scopeKey: "codex/all")
        #expect(idleCurve("claude/all").isEmpty)
    }

    @Test func pilaLiveBudgetIsIndependentOfVisibleTopology() {
        let solo = SessionInfo(pid: 1, sessionId: "solo", cwd: "/work", status: .busy)
        let swarm = SessionInfo(pid: 2, sessionId: "swarm", cwd: "/work", status: .idle, swarmWorkerCount: 2)
        func signature(_ filter: SessionStatusFilter) -> LiveLayoutSignature {
            LiveProjection.build(resolution: .init(sessions: [solo, swarm]), labels: [:], doneUnseenKeys: [],
                                 filter: filter, visualMode: .pila, pilaContentBudget: 490).layoutSignature
        }
        let all = signature(.all), running = signature(.running)
        #expect(!all.hasAnyDelegation && all.hasPilaTopology)
        #expect(!running.hasPilaTopology)
        #expect(all.viewportHeightBucket == 0)
        #expect(running.viewportHeightBucket == all.viewportHeightBucket)
        #expect(running.pilaListHeightPt == 130)
        #expect(PilaLiveGeometry.chromeHeight(hasTopology: true) == 178)
        #expect(PilaLiveGeometry.chromeHeight(hasTopology: false) == 178)
    }

    @Test func topology() throws {
        let parent = SessionInfo(pid: 1, sessionId: "root", cwd: "/work", status: .busy)
        let other = SessionInfo(pid: 2, sessionId: "same workspace", cwd: "/work", status: .busy)
        let swarm = SessionInfo(pid: 3, sessionId: "swarm", cwd: "/work", status: .busy, swarmWorkerCount: 4)
        func strip(_ roots: [SessionInfo], _ children: [DelegationItem] = [],
                   sources: Set<AgentSource> = [.antigravity, .codex]) -> PilaTopologyStripLayout {
            let resolution = DelegationResolution(sessions: roots, delegationsByParent: [parent.sessionKey: children])
            let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                                  filter: .all, activeSources: sources, visualMode: .pila)
            let layout = PilaTopologyStripLayout.build(projection: projection)
            #expect(projection.layoutSignature.hasPilaTopology == layout.shouldShowTopology)
            return layout
        }
        #expect(!strip([parent]).shouldShowTopology)
        #expect(strip([parent, other]).tracks.isEmpty)
        let workers = try #require(strip([swarm]).tracks.first)
        #expect(workers.swarmWorkerCount == 4 && workers.branches.isEmpty)
        let child = SessionKey(source: .codex, rawId: "child")
        let items = (1...2).map { round in
            DelegationItem(key: .init(childSource: .codex, jobId: "job", round: round),
                           parentSessionKey: parent.sessionKey, childSessionKey: round == 1 ? child : nil,
                           childSource: .codex, round: round, state: .running, kind: .syntheticActive,
                           urgency: round == 1 ? .waiting : .none)
        }
        let passthrough = strip([parent], [items[0]], sources: [.codex])
        #expect(passthrough.totalActiveRoots == 1)
        #expect(passthrough.tracks.first?.isPassthroughCluster == true)
        for filtered in [false, true] {
            let layout = strip([parent, other], items, sources: filtered ? [.codex] : [.antigravity, .codex])
            let track = try #require(layout.tracks.first)
            #expect(layout.tracks.count == 1 && track.id == parent.sessionKey)
            #expect(track.isPassthroughCluster == filtered)
            #expect(track.rootRowKey == (filtered ? nil : .root(parent.sessionKey)))
            #expect(track.branches.map(\.childSessionKey) == [child, nil])
            #expect(track.branches.map(\.rowKey) == items.map { .delegation($0.key) })
            #expect(track.branches.allSatisfy { $0.isCrossSource })
        }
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
        #expect(month.weekTotals == [100, 90, 0, 0, 50, 0] && month.monthTotalSeconds == 240)
        #expect(month.hitTest(normX: 0, normY: 0) == nil && month.cell(col: 7, row: 0) == nil)
        for cell in month.cells where cell.isInMonth {
            #expect(month.hitTest(normX: (Double(cell.col) + 0.5) / 7, normY: (Double(cell.row) + 0.5) / 6) == cell)
        }
        for (year, count) in [(2012, 54), (2026, 53)] {
            let times = ["\(year)-01-01": 3600, "\(year)-01-02": 3600, "\(year)-12-31": 1800]
            let grid = PilaTimeYearGridLayout.build(year: year, secondsByDay: times)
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
