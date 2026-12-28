import Foundation
import Testing
@testable import KeelCore

@Suite("Pila micrographics")
struct PilaPrimitivesTests {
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
