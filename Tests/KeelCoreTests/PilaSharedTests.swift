import Foundation
import Testing
@testable import KeelCore

@Suite("Pila micrographics")
struct PilaPrimitivesTests {
    @Test("Independent, centered dot bands clear paper on both axes")
    func ticket() throws {
        for axis in [PilaSeamAxis.horizontalSeam, .verticalSeam] {
            let m = PilaBridgeTicketMetrics(axis: axis, bleed: .leading)
            #expect(m.outerCornerRadius == 20 && m.bridgeFilletRadius == 6 && m.seamGap == 16)
            #expect(m.bleed == .leading && m.dotDiameter == 2)
            for length in [118.0, 139, 172, 180, 200, 240, 280, 396] {
                let horizontal = axis == .horizontalSeam
                let w = horizontal ? length : 396
                let h = horizontal ? 220 : length
                let result = PilaBridgeTicketGeometry.dotSegments(inWidth: w, height: h, splitOffset: 116, metrics: m)
                let dots = PilaBridgeTicketGeometry.dotCenters(inWidth: w, height: h, splitOffset: 116, metrics: m)
                #expect(dots == result.leadingDots + result.trailingDots)
                #expect(result.bridgeStart == length / 2 - 13)
                #expect(result.bridgeEnd == length / 2 + 13)
                #expect(result.leadingDots.count == result.trailingDots.count)
                let usable = result.bridgeStart - 18 - 14 - m.dotDiameter
                #expect(result.leadingDots.count == Int(floor(usable / 12)) + 1)
                for (band, coverage) in [(result.leadingDots, result.leadingCoverage), (result.trailingDots, result.trailingCoverage)] {
                    let offsets = band.map { horizontal ? $0.x : $0.y }
                    let first = try #require(offsets.first)
                    let last = try #require(offsets.last)
                    #expect(abs((last - first) / result.bridgeStart - coverage) < 1e-10)
                    let pitch = (last - first) / Double(offsets.count - 1)
                    #expect((11...13).contains(pitch))
                    for (i, offset) in offsets.enumerated() {
                        #expect(abs(offset - first - pitch * Double(i)) < 1e-10)
                        #expect(offset >= 19 && offset <= length - 19)
                        #expect(offset <= result.bridgeStart - 15 || offset >= result.bridgeEnd + 15)
                        #expect((horizontal ? band[i].y : band[i].x) == 116)
                    }
                }
            }
        }
        for dim in [0, -1, 8, 32, 60, 117.9, Double.nan, .infinity, .greatestFiniteMagnitude] {
            let bands = PilaBridgeTicketGeometry.dotSegments(inWidth: dim, height: 50, splitOffset: 20, metrics: .init())
            #expect(bands.leadingDots.isEmpty && bands.trailingDots.isEmpty)
            #expect(bands.bridgeStart.isFinite && bands.bridgeEnd.isFinite)
            #expect(bands.leadingCoverage == 0 && bands.trailingCoverage == 0)
        }
    }

    @Test("All icon masks and discrete stamp character bounds")
    func matrices() {
        let glyphs = PilaDotGlyphKind.allCases
        #expect(glyphs.count == 24)
        #expect(Set(glyphs.map(PilaDotGlyphCatalog.rows)).count == 24)
        for kind in glyphs {
            let grid = PilaDotGlyphCatalog.grid(for: kind)
            #expect(grid.count == 9)
            #expect(grid.allSatisfy { $0.count == 9 })
            #expect(grid.joined().contains(true))
            let nonEmptyColumns = (0..<9).filter { column in grid.contains { $0[column] } }
            #expect(nonEmptyColumns.count >= 2)
            #expect(PilaDotGlyphCatalog.rows(for: kind).allSatisfy { $0 < 512 })
            if kind == .cube { #expect(grid.allSatisfy { $0.contains(true) }) }
        }
        // The original ten include filled regions. V4 additions use single-dot strokes.
        for kind in glyphs.dropFirst(10) {
            let rows = PilaDotGlyphCatalog.rows(for: kind)
            for (upper, lower) in zip(rows, rows.dropFirst()) {
                let common = upper & lower
                #expect(common & (common >> 1) == 0)
            }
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
}

// Keep the original suite identities for tests distributed across track extensions.
@Suite("Pila v3 instruments")
struct PilaFoundationTests {}

@Suite("Pila v3.6 · live telemetry and drawing boundaries")
struct PilaV36BoundaryTests {}

@Suite("Pila v1.2 · Time, Cost and Tokens")
struct PilaV12TimeCostTokensTests {
    let today = "2026-12-21"
}

@Suite("Pila v4 · shared specimens")
struct PilaSharedTests {
    @Test func kpiGlyphs() throws {
        let alphabet = "0123456789.,$%:−/"
        let glyphs = alphabet.map { PilaDotStampFont.kpiLayout(for: String($0)) }
        #expect(Set(glyphs.map(\.geometryDigest)).count == alphabet.count)
        for glyph in glyphs {
            #expect(glyph.pitch == 2.2 && glyph.dotDiameter == 1.6)
            #expect(abs(glyph.height - 15.4) < 1e-10 && glyph.width == 11)
            let bounds = try #require(glyph.inkBounds)
            #expect(bounds.minX >= 0 && bounds.minY >= 0)
            #expect(bounds.maxX <= glyph.width && bounds.maxY <= glyph.height)
            #expect(glyph.points.map { $0.x - 0.8 }.min() == bounds.minX)
            #expect(glyph.points.map { $0.y + 0.8 }.max() == bounds.maxY)
        }
        let kpi = PilaDotStampFont.kpiLayout(for: "$1,042.6")
        #expect(kpi == PilaDotStampFont.kpiLayout(for: "$1,042.6"))
        #expect(kpi.geometryDigest != PilaDotStampFont.kpiLayout(for: "$1,042.5").geometryDigest)
        #expect(PilaDotStampFont.kpiLayout(for: "T/S").points == PilaDotStampFont.kpiLayout(for: " / ").points)
        #expect(PilaDotStampFont.kpiLayout(for: "").inkBounds == nil)
    }

    @Test func secondarySpecimens() throws {
        let crosses = PilaCrosshairFieldLayout()
        #expect(crosses.size == 73 && crosses.arm == 6.5 && crosses.centers.count == 9)
        #expect(Set(crosses.centers.map(\.x)) == [6.5, 36.5, 66.5])
        #expect(Set(crosses.centers.map(\.y)) == [6.5, 36.5, 66.5])
        let contact = PilaContactBlobGeometry()
        #expect(contact.parentRadius == 15 && contact.childRadius == 12 && contact.pinDiameter == 4)
        #expect(abs(hypot(contact.parent.x - contact.child.x, contact.parent.y - contact.child.y) - 44) < 1e-10)
        let upper = try #require(contact.neck.first)
        let lower = try #require(contact.neck.last)
        func midpoint(_ curve: PilaMetaballGeometry.Cubic) -> PilaPoint2D {
            .init(x: (curve.start.x + 3 * (curve.control1.x + curve.control2.x) + curve.end.x) / 8,
                  y: (curve.start.y + 3 * (curve.control1.y + curve.control2.y) + curve.end.y) / 8)
        }
        let a = midpoint(upper), b = midpoint(lower)
        #expect(abs(hypot(a.x - b.x, a.y - b.y) - 13.5 * 0.36) < 1e-10)

        let hatch = PilaHatchTrackLayout.build(width: 120, fraction: 0.35)
        #expect(hatch.boundaryX == 42)
        #expect(hatch.lines.count == 25)
        for line in hatch.lines {
            #expect(line.start.x >= 0 && line.end.x <= 120 && line.end.y >= 0 && line.start.y <= 9)
            let slope = (line.start.y - line.end.y) / (line.end.x - line.start.x)
            #expect(abs(slope - sqrt(3.0)) < 1e-10)
        }
        #expect(PilaHatchTrackLayout.build(width: 120).boundaryX == nil)
        #expect(PilaHatchTrackLayout.build(width: 120, fraction: .nan).boundaryX == nil)
        #expect(PilaHatchTrackLayout.build(width: 120, fraction: 0).boundaryX == 0)
        #expect(PilaHatchTrackLayout.build(width: 120, fraction: 2).boundaryX == 120)
        #expect(PilaHatchTrackLayout.build(width: .infinity).lines.isEmpty)
    }

    @Test func halftoneRealSamplesAndQuietGuard() {
        func snapshot(_ samples: [Double], current: Double = 8, working: Bool = true,
                      thinking: Bool = false, stale: Bool = false) -> LiveTPSSnapshot {
            .init(currentTPS: current, peakTPS: 200, perSessionTPS: [:], sparkline: samples,
                  isWorking: working, shouldShowInNotch: !thinking, thinkingSessionCount: thinking ? 1 : 0,
                  isStale: stale)
        }
        for count in [1, 2, 8, 14, 20, 21] {
            let live = snapshot((1...count).map(Double.init))
            let plot = PilaHalftonePathLayout.build(snapshot: live)
            #expect(plot.sampleCount == min(20, count))
            #expect(plot.nodes.count == min(8, count))
            #expect(plot.nodes.last == PilaPoint2D(x: 178, y: 12))
            #expect(plot.dots.allSatisfy { (1...4.6).contains($0.diameter) && (0...1).contains($0.density) })
            #expect(plot.dots.contains { $0.x < 0 } && plot.dots.contains { $0.y > 160 })
            let inset = PilaHalftonePathLayout.build(snapshot: live, bleed: false)
            #expect(inset.nodes == plot.nodes && plot.geometryDigest != inset.geometryDigest)
            #expect(inset.dots.allSatisfy { (0...190).contains($0.x) && (0...160).contains($0.y) })
        }
        let samples = [2.0, 12, 3, 8]
        let quiet = PilaHalftonePathLayout.build(snapshot: .idle)
        for live in [snapshot(samples, current: 0), snapshot(samples, working: false),
                     snapshot(samples, thinking: true), snapshot(samples, stale: true),
                     snapshot([.nan, .infinity, -20]), snapshot([0, 0]), snapshot([])] {
            let plot = PilaHalftonePathLayout.build(snapshot: live)
            #expect(plot.geometryDigest == quiet.geometryDigest)
            #expect(!plot.isActive && plot.nodes.isEmpty)
            #expect(plot.dots == quiet.dots && plot.dots.allSatisfy { $0.density == 0 })
        }
        let notch = PilaHalftonePathLayout.build(snapshot: snapshot(samples), width: 28, height: 12)
        #expect(notch.isActive && notch.nodes.count == samples.count)
        #expect(notch.nodes.allSatisfy { (0...28).contains($0.x) && (0...12).contains($0.y) })
        for width in [0, -1, .nan, .infinity, .leastNonzeroMagnitude, Double.greatestFiniteMagnitude] {
            #expect(PilaHalftonePathLayout.build(snapshot: snapshot(samples), width: width).dots.isEmpty)
        }
    }

    @Test(arguments: [28, 29, 30, 31])
    func barcodeCalendarAndHitTests(count: Int) {
        let month = [28: "2026-02", 29: "2024-02", 30: "2026-04", 31: "2026-01"][count]!
        let days = (1...count).map { day in
            PilaCalendarBarInput(dayKey: month + String(format: "-%02d", day), dayOfMonth: day,
                                 value: day == 1 ? 0 : 2, isMissing: day == 2,
                                 isFuture: day > 15, isToday: day == 15)
        }
        let plot = PilaBarcodeLayout.build(slots: days.reversed(), availableWidth: 352, mode: .baseline)
        #expect(plot.slots.count == count)
        #expect(plot.slots.map(\.dayKey) == days.map(\.dayKey))
        #expect(plot.slots.map(\.state).prefix(3) == [.zero, .missing, .value])
        #expect(plot.slots.filter(\.isPeak).map(\.index) == [2])
        #expect(Set(plot.slots.map(\.width)) == [0.56 * (352 / Double(count))])
        #expect(plot.activeSpanMaxX == plot.slots[14].hitMaxX)
        for bar in plot.slots {
            let expected = bar.state == .future ? nil : bar
            #expect(plot.hitTest(x: bar.hitMinX) == expected)
            #expect(plot.hitTest(x: bar.hitMaxX.nextDown) == expected)
            #expect(plot.hitTest(x: bar.centerX) == expected)
            #expect(plot.slot(dayKey: bar.dayKey) == bar)
        }
        for x in [-1, 352, 353, Double.nan, .infinity] { #expect(plot.hitTest(x: x) == nil) }
    }

    @Test func barcodeFocusMarkersAndScale() {
        let first = PilaCalendarBarInput(dayKey: "2026-12-30", dayOfMonth: 30, value: 10)
        let second = PilaCalendarBarInput(dayKey: "2026-12-31", dayOfMonth: 31, value: 10)
        let today = PilaCalendarBarInput(dayKey: "2027-01-01", dayOfMonth: 1, value: 1e-300, isToday: true)
        for mode in [PilaBarcodeLayout.Mode.bilateral, .baseline] {
            let plot = PilaBarcodeLayout.build(slots: [today, first, second], availableWidth: 120,
                                               mode: mode, plotHeight: 48, cliffDayKeys: [first.dayKey, today.dayKey])
            #expect(plot.slots.map(\.dayKey) == [first.dayKey, second.dayKey, today.dayKey])
            #expect(plot.peakSlot?.index == 0 && plot.todaySlot?.index == 2)
            #expect(plot.todaySlot?.height == (mode == .bilateral ? 3 : 2.5))
            #expect(plot.todaySlot?.topY == (mode == .bilateral ? 22.5 : 45.5))
            #expect(plot.slots[0].cliffY == 54 && plot.slots[0].todayY == nil)
            #expect(plot.todaySlot?.cliffY == 57 && plot.todaySlot?.todayY == 51)
            #expect(plot.axisY == (mode == .bilateral ? 24 : 48))
            #expect(plot.averageYs.count == (mode == .bilateral ? 2 : 1))
            #expect(plot.hitTest(x: 120) == plot.todaySlot)
            let focus = plot.focusing([first.dayKey: 2.5, second.dayKey: 18, today.dayKey: .nan])
            #expect(focus.hasFocusedOverlay && focus.geometryDigest == plot.geometryDigest)
            #expect(focus.focusDigest != plot.focusDigest && focus.focusDigest != focus.focusing([:]).focusDigest)
            #expect(focus.slots.map(\.focusedHeight) == [12, 48, 0])
            #expect(focus.maxValue == plot.maxValue && focus.averageYs == plot.averageYs)
        }
    }

    @Test func barcodeLabelsAndNoUsage() {
        let days = (1...5).map { day in
            PilaCalendarBarInput(dayKey: "2026-12-0\(day)", dayOfMonth: day,
                                 value: day == 2 ? 10 : 2, isToday: day == 3)
        }
        func labels(_ width: Double) -> [Int] {
            let measured = Dictionary(uniqueKeysWithValues: days.map { ($0.dayKey, width) })
            let plot = PilaBarcodeLayout.build(slots: days, availableWidth: 100, mode: .baseline, labelWidths: measured)
            #expect(plot.labels.allSatisfy { $0.centerX >= width / 2 && $0.centerX <= 100 - width / 2 })
            return plot.labels.map(\.index)
        }
        #expect(labels(10) == [0, 1, 2, 4])
        #expect(labels(22) == [0, 2, 4])
        #expect(labels(80) == [2])
        #expect(labels(.infinity).isEmpty)
        let zeros = days.map { PilaCalendarBarInput(dayKey: $0.dayKey, dayOfMonth: $0.dayOfMonth, value: 0) }
        let empty = PilaBarcodeLayout.build(slots: zeros, availableWidth: 100, mode: .bilateral,
                                            cliffDayKeys: [zeros[0].dayKey])
        #expect(empty.peakSlot == nil && empty.averageYs.isEmpty && empty.maxValue == 0)
        #expect(empty.slots.allSatisfy { $0.state == .zero && !$0.isPeak && $0.height == 0 })
        #expect(empty.slots[0].cliffY == 62)
        let narrow = PilaBarcodeLayout.build(slots: zeros, availableWidth: 100, mode: .baseline,
                                              labelWidths: [zeros[0].dayKey: 60, zeros[4].dayKey: 41])
        #expect(narrow.labels.map(\.index) == [0])
        let priority = PilaBarcodeLayout.build(slots: days, availableWidth: 100, mode: .bilateral,
                                              labelWidths: [days[0].dayKey: 28, days[1].dayKey: 22,
                                                            days[2].dayKey: 10, days[4].dayKey: 10])
        #expect(priority.labels.map(\.index) == [1, 2, 4])
    }
}

@Suite("Pila v4 · panel allocation and dismissal")
struct PilaShellTests {
    @Test func orbOrderIndependenceAndSpecificity() {
        let choices: [PilaOrbCandidate] = [
            .init(id: "tab", priority: .p1, semantic: .rose, faceId: "tabs", dedupKey: "wait", specificity: 0),
            .init(id: "preview", priority: .p1, semantic: .rose, faceId: "card", dedupKey: "wait", specificity: 1),
            .init(id: "row", priority: .p1, semantic: .rose, faceId: "list", dedupKey: "wait", specificity: 2),
            .init(id: "other", priority: .p1, semantic: .coral, faceId: "other"),
            .init(id: "frontier", priority: .p2, semantic: .blue, faceId: "card"),
            .init(id: "peak", priority: .p3, semantic: .indigo, faceId: "chart")
        ]
        // Exhaustively visit every order, not a random sample.
        func check(_ prefix: [PilaOrbCandidate], remaining: [PilaOrbCandidate]) {
            if remaining.isEmpty {
                #expect(PilaOrbBudget.grants(for: prefix) == ["row", "frontier"])
                return
            }
            for i in remaining.indices {
                var rest = remaining
                let next = rest.remove(at: i)
                check(prefix + [next], remaining: rest)
            }
        }
        check([], remaining: choices)
        #expect(PilaOrbBudget.grants(for: choices, limit: 1) == ["row"])
        #expect(PilaOrbBudget.grants(for: choices, limit: 0).isEmpty)
        let urgent = PilaOrbCandidate(id: "urgent", priority: .p1, semantic: .coral, faceId: "card", rank: 10)
        #expect(PilaOrbBudget.grants(for: choices + [urgent], limit: 7) == ["urgent", "peak"])
    }

    @Test func orbBudgetProperties() {
        let priorities: [PilaOrbPriority] = [.p4, .p3, .p2, .p1]
        for count in 0...64 {
            let candidates = (0..<count).map { i in
                PilaOrbCandidate(id: String(i), priority: priorities[i % 4], semantic: .indigo,
                                 faceId: String(i % 5), dedupKey: String(i % 7), specificity: i % 3)
            }
            let granted = PilaOrbBudget.grants(for: candidates)
            let winners = candidates.filter { granted.contains($0.id) }
            #expect(granted == PilaOrbBudget.grants(for: candidates.reversed()))
            #expect(granted == PilaOrbBudget.grants(for: candidates + candidates))
            #expect(winners.count <= 2)
            #expect(Set(winners.map(\.faceId)).count == winners.count)
            #expect(Set(winners.map(\.dedupKey)).count == winners.count)
            for winner in winners {
                let duplicates = candidates.filter { $0.dedupKey == winner.dedupKey }
                #expect(winner.specificity == duplicates.map(\.specificity).max())
            }
        }
    }

    @Test func escapeStack() {
        var stack = PilaEscapeStack()
        let initiallyDismissed = stack.dismissTop()
        #expect(!initiallyDismissed)
        stack.push(id: "focus", ownerTrack: "A")
        stack.push(id: "day", ownerTrack: "A")
        stack.push(id: "detail", ownerTrack: "C")
        #expect(stack.top?.ownerTrack == "C")
        let dismissedDetail = stack.dismissTop()
        #expect(dismissedDetail)
        #expect(stack.top?.id == "day")
        stack.push(id: "focus", ownerTrack: "B")
        #expect(stack.entries.map(\.id) == ["day", "focus"])
        #expect(stack.top?.ownerTrack == "B")
        stack.remove(id: "day")
        stack.remove(id: "unknown")
        #expect(stack.top?.id == "focus")
        let dismissedFocus = stack.dismissTop()
        #expect(dismissedFocus)
        #expect(stack.top == nil && stack.entries.isEmpty)
        let dismissedEmpty = stack.dismissTop()
        #expect(!dismissedEmpty)
    }
}
