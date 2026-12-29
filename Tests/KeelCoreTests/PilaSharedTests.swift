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
        #expect(glyphs.count == 27)
        #expect(Set(glyphs.map(PilaDotGlyphCatalog.rows)).count == glyphs.count)
        for kind in glyphs {
            let grid = PilaDotGlyphCatalog.grid(for: kind)
            let brand = [PilaDotGlyphKind.keel, .brandAntigravity, .brandCodex, .brandClaude].contains(kind)
            let n = brand ? 11 : 9
            #expect(PilaDotGlyphCatalog.gridSize(for: kind) == n)
            #expect(grid.count == n && grid.allSatisfy { $0.count == n })
            let dots = grid.joined().filter { $0 }.count
            #expect(dots >= (brand ? 31 : 21), "\(kind)")
            let rows = PilaDotGlyphCatalog.rows(for: kind)
            #expect(rows.allSatisfy { $0 < 1 << n })
            for (mask, row) in zip(rows, grid) {
                #expect(row.reduce(UInt16(0)) { ($0 << 1) | ($1 ? 1 : 0) } == mask)
            }
            if kind == .brandClaude {
                // Starburst spokes may be one dot wide. Count separate rays on
                // the perimeter of the inner 7×7 square, including its diagonals.
                #expect((34...48).contains(dots))
                #expect(grid != PilaDotGlyphCatalog.grid(for: .sparkle))
                #expect(grid[5][5] && grid[4...6].flatMap { $0[4...6] }.filter { $0 }.count == 1)
                #expect(grid[3...7].flatMap { $0[3...7] }.filter { $0 }.count <= 13)
                for i in [2, 8] {
                    let horizontal = Array(grid[i][2...8])
                    let vertical = grid[2...8].map { $0[i] }
                    for edge in [horizontal, vertical] {
                        #expect(edge == [true, false, true, false, true, false, true])
                    }
                }
                continue
            }
            // Any three consecutive isolated pixels form a thin main stroke.
            // Diagonals and tapered tips have fewer than three in a row.
            for vertical in [false, true] {
                func filled(_ i: Int, _ j: Int) -> Bool {
                    (0..<n).contains(i) && (vertical ? grid[j][i] : grid[i][j])
                }
                for i in 0..<n {
                    var run = 0
                    for j in 0..<n {
                        let isolated = filled(i, j) && !filled(i - 1, j) && !filled(i + 1, j)
                        run = isolated ? run + 1 : 0
                        #expect(run < 3, "\(kind) vertical=\(vertical) \(i),\(j)")
                    }
                }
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
    @Test func stampLayout() {
        for text in ["OK", "SYNC", "429", "CACHED", "200 OK"] {
            let stamp = PilaDotStampFont.glyphPoints(for: text)
            #expect(stamp == PilaDotStampFont.glyphPoints(for: text.lowercased()))
            #expect(stamp.width == text.count * 6 - 1 && stamp.height == 7)
            #expect(Set(stamp.points).count == stamp.points.count)
            for (index, character) in text.enumerated() {
                let glyph = PilaDotStampFont.glyphPoints(for: String(character))
                let offset = index * 6
                let cell = stamp.points.filter { $0.col / 6 == index }
                #expect(cell == glyph.points.map { PilaGridCoord(col: offset + $0.col, row: $0.row) })
            }
        }
        #expect(PilaDotStampFont.glyphPoints(for: " ").points.isEmpty)
        #expect(PilaDotStampFont.glyphPoints(for: "").points.isEmpty)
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
            #expect(plot.nodes.last?.x == 172)
            #expect(plot.nodes.allSatisfy { (18...172).contains($0.x) && (18...142).contains($0.y) })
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
                #expect(PilaOrbBudget.grants(for: prefix) == ["row", "frontier", "peak"])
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
            #expect(winners.count <= 4)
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

extension PilaSharedTests {
    @Test func orbRolesAndBudget() {
        let roles: [PilaOrbRole] = [.lamp, .focalLamp, .inline, .micro]
        #expect(roles.map(\.outerDiameter) == [42, 32, 22, 12])
        #expect(roles.map(\.coreDiameter) == [10.1, 7, 5.9, 3.5])
        #expect(roles.map(\.layoutSize) == [22, 16, 14, 8])
        #expect(roles.map(\.visibleDiameterRange) == [25...34, 18...26, 13...19, 7...11])
        let items: [PilaOrbCandidate] = [
            .init(id: "tab", role: .micro, priority: .p1, semantic: .rose, faceId: "tabs",
                  dedupKey: "a", specificity: 1, rank: 99),
            .init(id: "alert", role: .inline, priority: .p1, semantic: .rose, faceId: "rows",
                  cardId: "live", dedupKey: "a", specificity: 2, rank: 8),
            .init(id: "second", role: .inline, priority: .p1, semantic: .coral, faceId: "more"),
            .init(id: "stream", role: .focalLamp, priority: .p2, semantic: .blue, faceId: "path",
                  cardId: "live", rank: 2),
            .init(id: "other-stream", role: .focalLamp, priority: .p2, semantic: .blue, faceId: "other"),
            .init(id: "title", priority: .p3, semantic: .blue, faceId: "flow", cardId: "live", rank: 5),
            .init(id: "same-face", role: .micro, priority: .p3, semantic: .blue, faceId: "path", rank: 4),
            .init(id: "money", priority: .p3, semantic: .indigo, faceId: "cost", rank: 3),
            .init(id: "fourth-hue", priority: .p3, semantic: .mint, faceId: "good", rank: 2),
            .init(id: "repeat", role: .micro, priority: .p3, semantic: .rose, faceId: "bell", rank: 1),
            .init(id: "over", priority: .p4, semantic: .blue, faceId: "last")
        ]
        #expect(items.last?.role == .lamp && items.last?.cardId == "last")
        let expected: Set<String> = ["alert", "stream", "money", "repeat"]
        for i in items.indices {
            let rotated = Array(items[i...] + items[..<i])
            #expect(PilaOrbBudget.grants(for: rotated) == expected)
            #expect(PilaOrbBudget.grants(for: rotated.reversed(), limit: 20) == expected)
            #expect(PilaOrbBudget.grants(for: rotated, limit: 2) == ["alert", "stream"])
        }
    }

    @Test func fixedSlots() {
        for count in [4, 5] {
            func layout(_ nameWidth: Double = 24.8) -> PilaTabLayout {
                PilaTabLayout((0..<count).map {
                    .init(label: nameWidth, short: 19, liveSuffix: $0 == 3 ? 37.2 : 0)
                })
            }
            let base = layout()
            #expect(PilaTabLayout.liveReservation == " · 99+")
            #expect(PilaTabLayout.indexWidth == 14 && PilaTabLayout.indexGap == 4)
            #expect(base.style == .indexed && base.spacing >= 12)
            #expect(base.slots[0].x == 0 && base.slots[3].width == 81)
            #expect(abs(base.slots[count - 1].maxX - 352) <= 0.5)
            for selected in 0..<count {
                for sessions in [0, 9, 99, 100, 999] {
                    for alert in [false, true] {
                        let items = base.items(selected: selected, liveCount: sessions, hasAlert: alert)
                        #expect(items.map(\.slot) == base.slots)
                        #expect(items.indices.filter { items[$0].selected } == [selected])
                        let live = items[3]
                        let suffix = sessions == 0 ? "" : " · " + (sessions > 99 ? "99+" : String(sessions))
                        #expect(live.suffix == suffix && Double(suffix.count) * 6.2 <= live.slot.suffixWidth)
                        #expect((live.alertCenterX != nil) == (alert && selected != 3))
                        if let badge = live.alertCenterX { #expect(badge <= 352) }
                        #expect(items.allSatisfy { abs($0.slot.nameX - $0.slot.x - 18) <= 0.5 })
                    }
                }
            }
            #expect(layout(52).style == .labels)
            #expect(layout(80).style == .short)
        }
    }

    @Test func dayLabelsAndAccentEligibility() {
        #expect([1, 9, 10, 31].map(PilaBarcodeLayout.dayLabel) == ["01", "09", "10", "31"])
        let days = (1...4).map { day in
            PilaCalendarBarInput(dayKey: "2026-12-0\(day)", dayOfMonth: day,
                                 value: day == 2 ? 0 : 5, isMissing: day == 3, isFuture: day == 4)
        }
        for mode in [PilaBarcodeLayout.Mode.baseline, .bilateral] {
            let plot = PilaBarcodeLayout.build(slots: days, availableWidth: 352, mode: mode)
            let focus = plot.focusing([days[0].dayKey: 1])
            #expect(plot.solidSlot(at: 0)?.value == 5)
            #expect(focus.solidSlot(at: 0)?.focusedValue == 1)
            for i in [-1, 1, 2, 3, 4] {
                #expect(plot.solidSlot(at: i) == nil && focus.solidSlot(at: i) == nil)
            }
            #expect(plot.focusing([:]).solidSlot(at: 0) == nil)
            #expect(plot.focusing([days[0].dayKey: .nan]).solidSlot(at: 0) == nil)
        }
    }

    @Test func organicField() {
        func layout(_ samples: [Double], _ width: Double, _ height: Double) -> PilaHalftonePathLayout {
            let sample = LiveTPSSnapshot(currentTPS: 1, peakTPS: 100, perSessionTPS: [:],
                                         sparkline: samples, isWorking: true)
            return .build(snapshot: sample, width: width, height: height)
        }
        for (w, h) in [(56.0, 64.0), (190, 136), (190, 160), (190, 168)] {
            for samples: [Double] in [[1], [1, 1, 1], [1, 0, 0, 0, 0, 0, 0, 0],
                                      [0, 0, 0, 0, 0, 0, 0, 1], [1, 0, 1, 0, 1, 0, 1, 0], [2, 7, 8, 4]] {
                let field = layout(samples, w, h)
                #expect(field == layout(samples, w, h))
                #expect(field.nodes.allSatisfy { (18...w-18).contains($0.x) && (18...h-18).contains($0.y) })
                let dense = field.dots.filter { $0.diameter >= 3.4 }
                #expect(dense.allSatisfy { $0.density == 1 && $0.diameter <= 4.6 })
                #expect((0.35...0.65).contains(Double(dense.count) / Double(field.dots.count)))
                #expect(field.dots.contains { (1.6...3).contains($0.diameter) && $0.density < 1 })
            }
        }
        let a = layout([1], 190, 136), b = layout([2], 190, 136)
        #expect(a.nodes == b.nodes && a.geometryDigest != b.geometryDigest)
        #expect(a.dots.map(\.density) != b.dots.map(\.density))
        #expect(a.dots.contains { $0.diameter == 1 })
    }

    @Test(arguments: [88.0, 112, 128])
    func dialScaling(_ d: Double) {
        let scale = d / 128
        let metrics = PilaDotRingDialLayout.Metrics(dialDiameter: d)
        #expect(metrics.dotDiameter(fillFraction: 0) == 1.6 * scale)
        #expect(metrics.dotDiameter(fillFraction: 1) == 2.6 * scale)
        #expect(metrics.dotDiameter(fillFraction: 0.25) == 1.3 * scale)
        #expect(metrics.markerDiameter == 5.5 * scale && metrics.markerStroke == scale)
        let rim = d * PilaDotRingDialLayout.markerRadiusNorm + (metrics.markerDiameter + metrics.markerStroke) / 2
        #expect(rim <= d / 2)
        if d == 88 { #expect(abs(rim - 43.15) < 0.01) }
        for value in 0...100 {
            let layout = PilaDotNumeralLayout.build(value: value, dialDiameter: d)
            #expect(layout.digitDotDiameter == max(1.4, (value < 100 ? 2.5 : 2.0) * scale))
            #expect(layout.percentDotDiameter == max(1.4, 1.5 * scale))
            #expect(abs(layout.totalMinX + layout.totalMaxX - d) < 1e-9)
            #expect(layout.minRingClearance >= 8.5, "\(value) at \(d)")
        }
    }
}
