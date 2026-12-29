import Foundation

public struct PilaPoint2D: Equatable, Hashable, Sendable {
    public let x, y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

// MARK: - Perforations in the negative space beside the bridge

public enum PilaSeamAxis: String, Hashable, Sendable { case horizontalSeam, verticalSeam }
public enum PilaBleed: Hashable, Sendable { case none, leading }

public struct PilaBridgeTicketMetrics: Hashable, Sendable {
    public let axis: PilaSeamAxis
    public let outerCornerRadius, seamGap, bridgeLength, bridgeFilletRadius: Double
    public let dotDiameter, dotBridgeClearance, dotOuterMargin: Double
    public let bleed: PilaBleed

    public init(axis: PilaSeamAxis = .horizontalSeam, outerCornerRadius: Double = 20,
                seamGap: Double = 16, bridgeLength: Double = 26, bridgeFilletRadius: Double = 6,
                dotDiameter: Double = 2, dotBridgeClearance: Double = 14, dotOuterMargin: Double = 18,
                bleed: PilaBleed = .none) {
        func length(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        self.axis = axis
        self.outerCornerRadius = length(outerCornerRadius)
        self.seamGap = length(seamGap)
        self.bridgeLength = length(bridgeLength)
        self.bridgeFilletRadius = length(bridgeFilletRadius)
        self.dotDiameter = length(dotDiameter)
        self.dotBridgeClearance = length(dotBridgeClearance)
        self.dotOuterMargin = length(dotOuterMargin)
        self.bleed = bleed
    }
}

public struct PilaBridgeTicketDotSegments: Hashable, Sendable {
    public let leadingDots, trailingDots: [PilaPoint2D]
    public let leadingCoverage, trailingCoverage, bridgeStart, bridgeEnd: Double
}

public enum PilaBridgeTicketGeometry {
    /// splitOffset is the centerline of the cut, measured from the top or left.
    public static func dotSegments(inWidth width: Double, height: Double, splitOffset: Double,
                                   metrics m: PilaBridgeTicketMetrics) -> PilaBridgeTicketDotSegments {
        let horizontal = m.axis == .horizontalSeam
        let length = horizontal ? width : height
        let depth = horizontal ? height : width
        let slot = length.isFinite ? max(0, (length - m.bridgeLength) / 2) : 0
        let end = length.isFinite ? max(0, length - slot) : 0
        let radius = m.dotDiameter / 2
        let outer = m.dotOuterMargin + radius
        let inner = slot - max(m.dotBridgeClearance, min(m.bridgeFilletRadius, m.seamGap / 2)) - radius
        // Clearances are measured from the edge of the ink. If distributing
        // the remainder would exceed 13pt pitch, center the shorter run.
        let usable = inner - outer
        let intervals = floor(usable / 12)
        guard depth.isFinite, splitOffset.isFinite, splitOffset > m.seamGap / 2,
              splitOffset < depth - m.seamGap / 2, m.seamGap >= m.dotDiameter,
              radius > 0, intervals >= 1, intervals <= 1_000_000 else {
            return .init(leadingDots: [], trailingDots: [], leadingCoverage: 0, trailingCoverage: 0,
                         bridgeStart: slot, bridgeEnd: end)
        }

        let span = min(usable, intervals * 13)
        let first = outer + (inner - outer - span) / 2
        func point(_ offset: Double) -> PilaPoint2D {
            horizontal ? .init(x: offset, y: splitOffset) : .init(x: splitOffset, y: offset)
        }
        let offsets = (0...Int(intervals)).map { first + span * (Double($0) / intervals) }
        return .init(leadingDots: offsets.map(point), trailingDots: offsets.reversed().map { point(length - $0) },
                     leadingCoverage: span / slot, trailingCoverage: span / slot, bridgeStart: slot, bridgeEnd: end)
    }

    public static func dotCenters(inWidth width: Double, height: Double, splitOffset: Double,
                                  metrics: PilaBridgeTicketMetrics) -> [PilaPoint2D] {
        let segments = dotSegments(inWidth: width, height: height, splitOffset: splitOffset, metrics: metrics)
        return segments.leadingDots + segments.trailingDots
    }
}

// MARK: - Dot matrices (most significant bit on the left)

public enum PilaDotGlyphKind: String, CaseIterable, Hashable, Sendable {
    case at, braces, cube, prompt, signal, hourglass, directory, flag, sparkle, power
    case chevronA, keel, refresh, menu, close, replay, copy, play, pause
    case stepBack, stepForward, missionPrev, missionNext, check
    case brandAntigravity, brandCodex, brandClaude
}

public enum PilaDotGlyphCatalog {
    public static func gridSize(for kind: PilaDotGlyphKind) -> Int {
        switch kind {
        case .brandAntigravity, .brandCodex, .brandClaude, .keel: 11
        default: 9
        }
    }

    public static func rows(for kind: PilaDotGlyphKind) -> [UInt16] {
        switch kind {
        case .at:
            return [0b001111100, 0b011111110, 0b110000011, 0b110111011, 0b110101011,
                    0b110111111, 0b110000000, 0b011111100, 0b001111100]
        case .braces:
            return [0b011100111, 0b011100111, 0b011000110, 0b110000011, 0b110000011,
                    0b110000011, 0b011000110, 0b011100111, 0b011100111]
        case .cube:
            return [0b000111000, 0b011101110, 0b111000111, 0b110101011, 0b111111111,
                    0b110010011, 0b110110011, 0b011111110, 0b000111000]
        case .prompt:
            return [0b110000000, 0b111000000, 0b011100000, 0b001110000, 0b011100000,
                    0b111000000, 0b110000000, 0b000011111, 0b000011111]
        case .signal:
            return [0b000000011, 0b000000011, 0b000000011, 0b000011011, 0b000011011,
                    0b000011011, 0b011011011, 0b011011011, 0b011011011]
        case .hourglass:
            return [0b111111111, 0b111111111, 0b011000110, 0b001101100, 0b000111000,
                    0b001111100, 0b011111110, 0b111111111, 0b111111111]
        case .directory:
            return [0b111100000, 0b111110000, 0b111111111, 0b111111111, 0b110000011,
                    0b110000011, 0b110000011, 0b111111111, 0b011111110]
        case .flag:
            return [0b111110000, 0b111111111, 0b111111111, 0b110111111, 0b110001111,
                    0b110000000, 0b110000000, 0b110000000, 0b110000000]
        case .sparkle:
            return [0b000010000, 0b000010000, 0b000111000, 0b001111100, 0b111111111,
                    0b001111100, 0b000111000, 0b000010000, 0b000010000]
        case .power:
            return [0b000110000, 0b010110010, 0b110110011, 0b110110011, 0b110000011,
                    0b110000011, 0b111000111, 0b011111110, 0b001111100]
        case .chevronA:
            return [0b000000000, 0b000111000, 0b000111000, 0b001101100, 0b001101100,
                    0b011000110, 0b011000110, 0b110000011, 0b000000000]
        case .keel:
            return [0b01100000110, 0b01100001110, 0b01100011100, 0b01100111000, 0b01101110000,
                    0b01111100000, 0b01101110000, 0b01100111000, 0b01100011100, 0b01100001110, 0b01100000110]
        case .refresh:
            return [0b001111001, 0b011111111, 0b111001111, 0b110011111, 0b110000011,
                    0b111110011, 0b111100111, 0b111111110, 0b100111100]
        case .menu:
            return [0b011111110, 0b011111110, 0b000000000, 0b011111110, 0b011111110,
                    0b000000000, 0b011111110, 0b011111110, 0b000000000]
        case .close:
            return [0b110000011, 0b111000111, 0b011101110, 0b001111100, 0b000111000,
                    0b001111100, 0b011101110, 0b111000111, 0b110000011]
        case .replay:
            return [0b001100000, 0b011111100, 0b111111110, 0b111100111, 0b011100011,
                    0b001000011, 0b110000111, 0b111111110, 0b011111100]
        case .copy:
            return [0b111111000, 0b111111000, 0b110000000, 0b110111111, 0b110111111,
                    0b110110011, 0b000110011, 0b000111111, 0b000111111]
        case .play:
            return [0b011000000, 0b011100000, 0b011111000, 0b011111100, 0b011111111,
                    0b011111100, 0b011111000, 0b011100000, 0b011000000]
        case .pause:
            return [0b000000000, 0b011000110, 0b011000110, 0b011000110, 0b011000110,
                    0b011000110, 0b011000110, 0b011000110, 0b000000000]
        case .stepBack:
            return [0b000001100, 0b000011100, 0b000111000, 0b001110000, 0b011100000,
                    0b001110000, 0b000111000, 0b000011100, 0b000001100]
        case .stepForward:
            return [0b001100000, 0b001110000, 0b000111000, 0b000011100, 0b000001110,
                    0b000011100, 0b000111000, 0b001110000, 0b001100000]
        case .missionPrev:
            return [0b000000000, 0b000110011, 0b001100110, 0b011001100, 0b110011000,
                    0b011001100, 0b001100110, 0b000110011, 0b000000000]
        case .missionNext:
            return [0b000000000, 0b110011000, 0b011001100, 0b001100110, 0b000110011,
                    0b001100110, 0b011001100, 0b110011000, 0b000000000]
        case .check:
            return [0b000000000, 0b000000011, 0b000000111, 0b000001110, 0b110011100,
                    0b111111000, 0b011110000, 0b001100000, 0b000000000]
        case .brandAntigravity:
            return [0b00001110000, 0b00011111000, 0b00111011100, 0b00110001100, 0b00110001100,
                    0b01100000110, 0b01100000110, 0b01100000110, 0b11000000011, 0b11000000011, 0b00000000000]
        case .brandCodex:
            return [0b01100000000, 0b01110000000, 0b00111000000, 0b00011100000, 0b00001110000,
                    0b00011100000, 0b00111000000, 0b01110000000, 0b01100000000, 0b00000111111, 0b00000111111]
        case .brandClaude:
            return [0b00001000000, 0b01001000000, 0b00101101000, 0b00111111001, 0b01011111110,
                    0b00111111100, 0b01111111010, 0b10011111100, 0b00010110100, 0b00000010010, 0b00000010000]
        }
    }

    public static func grid(for kind: PilaDotGlyphKind) -> [[Bool]] {
        let size = gridSize(for: kind)
        return rows(for: kind).map { mask in (0..<size).map { mask & (1 << (size - 1 - $0)) != 0 } }
    }
}

public struct PilaGridCoord: Hashable, Sendable {
    public let col, row: Int

    public init(col: Int, row: Int) {
        self.col = col
        self.row = row
    }
}

public enum PilaDotStampFont {
    public struct Layout: Hashable, Sendable {
        public let points: [PilaGridCoord]
        public let width, height: Int
    }

    // Seven five-bit scanlines per character. Unsupported input advances one blank cell.
    private static let rows: [Character: [Int]] = [
        "0": [14,17,17,21,17,17,14], "1": [4,12,4,4,4,4,14],
        "2": [14,17,1,2,4,8,31], "3": [30,1,1,14,1,1,30],
        "4": [2,6,10,18,31,2,2], "5": [31,16,16,30,1,1,30],
        "6": [14,16,16,30,17,17,14], "7": [31,1,2,4,8,8,8],
        "8": [14,17,17,14,17,17,14], "9": [14,17,17,15,1,1,14],
        "A": [14,17,17,31,17,17,17], "B": [30,17,17,30,17,17,30],
        "C": [14,17,16,16,16,17,14], "D": [30,17,17,17,17,17,30],
        "E": [31,16,16,30,16,16,31], "F": [31,16,16,30,16,16,16],
        "G": [14,17,16,23,17,17,14], "H": [17,17,17,31,17,17,17],
        "I": [14,4,4,4,4,4,14], "J": [7,2,2,2,2,18,12],
        "K": [17,18,20,24,20,18,17], "L": [16,16,16,16,16,16,31],
        "M": [17,27,21,21,17,17,17], "N": [17,25,25,21,19,19,17],
        "O": [14,17,17,17,17,17,14], "P": [30,17,17,30,16,16,16],
        "Q": [14,17,17,17,21,18,13], "R": [30,17,17,30,20,18,17],
        "S": [15,16,16,14,1,1,30], "T": [31,4,4,4,4,4,4],
        "U": [17,17,17,17,17,17,14], "V": [17,17,17,17,17,10,4],
        "W": [17,17,17,21,21,21,10], "X": [17,17,10,4,10,17,17],
        "Y": [17,17,10,4,4,4,4], "Z": [31,1,2,4,8,16,31],
        "%": [25,26,2,4,8,11,19], "-": [0,0,0,31,0,0,0],
        ".": [0,0,0,0,0,0,4], ":": [0,0,4,0,4,0,0],
        "/": [1,1,2,4,8,16,16], "+": [0,4,4,31,4,4,0],
        ",": [0,0,0,0,0,4,8], "$": [4,15,20,14,5,30,4], "−": [0,0,0,31,0,0,0]
    ]

    public static func glyphPoints(for text: String) -> Layout {
        var points = [PilaGridCoord]()
        let upper = text.uppercased()
        for (index, character) in upper.enumerated() {
            guard let glyph = rows[character] else { continue }
            for (row, mask) in glyph.enumerated() {
                for col in 0..<5 where mask & (1 << (4 - col)) != 0 {
                    points.append(.init(col: index * 6 + col, row: row))
                }
            }
        }
        return Layout(points: points, width: max(0, upper.count * 6 - 1), height: 7)
    }

    public struct InkBounds: Hashable, Sendable {
        public let minX, minY, maxX, maxY: Double
    }

    public struct KPILayout: Hashable, Sendable {
        public let points: [PilaPoint2D]
        public let width, height, pitch, dotDiameter: Double
        public let inkBounds: InkBounds?
        public let geometryDigest: UInt64
    }

    /// Unit text is laid out separately. Preserve the advance of a missing
    /// glyph, so a partially supported readout cannot concatenate two numbers.
    public static func kpiLayout(for text: String) -> KPILayout {
        let pitch = 2.2, diameter = 1.6
        let alphabet = "0123456789.,$%:−/-"
        let grid = glyphPoints(for: String(text.map { alphabet.contains($0) ? $0 : " " }))
        var digest = PilaGeometryDigest()
        digest.combine(grid.width)
        digest.combine(pitch)
        digest.combine(diameter)
        let points = grid.points.map { dot in
            digest.combine(dot.col)
            digest.combine(dot.row)
            return PilaPoint2D(x: (Double(dot.col) + 0.5) * pitch, y: (Double(dot.row) + 0.5) * pitch)
        }
        let bounds = points.first.map { first -> InkBounds in
            var left = first.x, top = first.y, right = first.x, bottom = first.y
            for dot in points.dropFirst() {
                left = min(left, dot.x)
                top = min(top, dot.y)
                right = max(right, dot.x)
                bottom = max(bottom, dot.y)
            }
            return .init(minX: left - diameter / 2, minY: top - diameter / 2,
                         maxX: right + diameter / 2, maxY: bottom + diameter / 2)
        }
        return KPILayout(points: points, width: Double(grid.width) * pitch, height: Double(grid.height) * pitch,
                         pitch: pitch, dotDiameter: diameter, inkBounds: bounds, geometryDigest: digest.value)
    }
}

// MARK: - Stable artwork identities

/// FNV-1a, with fixed little-endian words and length-prefixed UTF-8 strings.
/// Computed once during layout. Never use Swift's per-process hashValue for artwork.
public struct PilaGeometryDigest: Hashable, Sendable {
    public private(set) var value: UInt64 = 0xcbf29ce484222325

    public init() {}

    private mutating func append(_ byte: UInt8) {
        value = (value ^ UInt64(byte)) &* 0x100000001b3
    }

    public mutating func combine(_ word: UInt64) {
        var little = word.littleEndian
        withUnsafeBytes(of: &little) { bytes in
            for byte in bytes { append(byte) }
        }
    }

    public mutating func combine(_ number: Int) { combine(UInt64(bitPattern: Int64(number))) }
    public mutating func combine(_ flag: Bool) { append(flag ? 1 : 0) }
    public mutating func combine(_ number: Double) {
        combine(number.isFinite && number != 0 ? number.bitPattern : UInt64(0))
    }

    public mutating func combine(_ text: String) {
        combine(text.utf8.count)
        for byte in text.utf8 { append(byte) }
    }
}

extension Point2D: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(x)
        hasher.combine(y)
    }
}

extension ActiveInterval: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(startSec)
        hasher.combine(endSec)
        hasher.combine(model)
    }
}

// MARK: - S5 · Daily capsule barcode

public struct PilaBarcodeLayout: Hashable, Sendable {
    public enum Mode: String, Hashable, Sendable { case bilateral, baseline }

    public static func dayLabel(_ day: Int) -> String { String(format: "%02d", day) }

    public struct Slot: Hashable, Sendable {
        public let index: Int
        public let dayKey: String
        public let dayOfMonth: Int
        public let state: PilaDailyColumnState
        public let isPeak, isToday: Bool
        public let hitMinX, hitMaxX, centerX, width, topY, height, value: Double
        /// Absolute marker centers in the separate 12pt band below the plot.
        public let todayY, cliffY: Double?
        public fileprivate(set) var focusedValue = 0.0
        public fileprivate(set) var focusedHeight = 0.0
        public fileprivate(set) var focusedTopY: Double
    }

    public struct Label: Hashable, Sendable {
        public let index: Int
        public let dayKey: String
        public let centerX, width: Double
    }

    public let mode: Mode
    public let availableWidth, plotHeight, slotPitch: Double
    public let markerBandHeight = 12.0
    public let maxValue, activeAverageValue, activeSpanMaxX: Double
    public private(set) var slots: [Slot]
    public let labels: [Label]
    public let geometryDigest: UInt64
    public private(set) var focusDigest: UInt64 = 0
    public private(set) var hasFocusedOverlay = false
    private let indexByKey: [String: Int]
    private let peakIndex, todayIndex: Int?

    /// Only an existing positive fill can carry a data accent.
    public func solidSlot(at index: Int) -> Slot? {
        guard slots.indices.contains(index) else { return nil }
        let slot = slots[index]
        guard slot.state == .value, slot.value > 0, slot.height > 0 else { return nil }
        if hasFocusedOverlay && (slot.focusedValue <= 0 || slot.focusedHeight <= 1.5) { return nil }
        return slot
    }

    public var axisY: Double { mode == .bilateral ? plotHeight / 2 : plotHeight }
    public var peakSlot: Slot? { peakIndex.map { slots[$0] } }
    public var todaySlot: Slot? { todayIndex.map { slots[$0] } }
    public var averageYs: [Double] {
        guard maxValue > 0 else { return [] }
        let amplitude = axisY * (activeAverageValue / maxValue)
        return mode == .bilateral ? [axisY - amplitude, axisY + amplitude] : [axisY - amplitude]
    }

    public func slot(dayKey: String) -> Slot? {
        indexByKey[dayKey].map { slots[$0] }
    }

    public func hitTest(x: Double) -> Slot? {
        guard let index = Self.hitIndex(x: x, width: availableWidth, count: slots.count,
                                       bounds: { (slots[$0].hitMinX, slots[$0].hitMaxX) }),
              slots[index].state != .future else { return nil }
        return slots[index]
    }

    /// Separate the base and focus digests so a focus change keeps the cached
    /// calendar artwork and never changes the plot denominator or mean.
    public func focusing(_ values: [String: Double]) -> Self {
        var overlay = self
        var digest = PilaGeometryDigest()
        digest.combine(geometryDigest)
        for slot in slots {
            let raw = values[slot.dayKey] ?? 0
            let value = raw.isFinite ? min(slot.value, max(0, raw)) : 0
            let bar = Self.extent(value, peak: maxValue, mode: mode, height: plotHeight)
            overlay.slots[slot.index].focusedValue = value
            overlay.slots[slot.index].focusedHeight = bar.height
            overlay.slots[slot.index].focusedTopY = bar.topY
            digest.combine(value)
        }
        overlay.hasFocusedOverlay = true
        overlay.focusDigest = digest.value
        return overlay
    }

    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double, mode: Mode,
                             plotHeight: Double = 56, cliffDayKeys: Set<String> = [],
                             labelWidths: [String: Double] = [:], focusedValuesByDayKey: [String: Double]? = nil,
                             fillInternalDayGaps: Bool = true) -> Self {
        // Reuse the calendar's state precedence, positive-day mean and half-open intervals.
        let height = plotHeight.isFinite ? max(0, plotHeight) : 0
        let calendar = PilaDailyColumnLayout.build(slots: slots, availableWidth: height > 0 ? availableWidth : 0,
                                                   fillInternalDayGaps: fillInternalDayGaps)
        let columns = calendar.columns
        let pitch = calendar.availableWidth / Double(max(1, columns.count))
        let width = min(8, max(4, pitch * 0.56))
        let peak = columns.firstIndex(where: \.isPeak)
        let today = columns.firstIndex { $0.isToday && $0.state != .future }
        var digest = PilaGeometryDigest()
        digest.combine(calendar.geometryDigest)
        digest.combine(height)
        digest.combine(mode.rawValue)
        var lookup = [String: Int]()
        let bars = columns.enumerated().map { index, column -> Slot in
            lookup[column.dayKey] = index
            let cliff = column.state != .future && column.state != .missing && cliffDayKeys.contains(column.dayKey)
            let current = index == today
            digest.combine(cliff)
            let bar = extent(column.value, peak: calendar.maxValue, mode: mode, height: height)
            return Slot(index: index, dayKey: column.dayKey, dayOfMonth: column.dayOfMonth, state: column.state,
                        isPeak: index == peak, isToday: current, hitMinX: column.hitMinX, hitMaxX: column.hitMaxX,
                        centerX: column.hitMinX + (column.hitMaxX - column.hitMinX) / 2,
                        width: width, topY: bar.topY, height: bar.height, value: column.value,
                        todayY: current ? height + (cliff ? 3 : 6) : nil,
                        cliffY: cliff ? height + (current ? 9 : 6) : nil,
                        focusedTopY: mode == .bilateral ? height / 2 : height)
        }
        var labels = [Label]()
        for index in [today, peak, bars.indices.first, bars.indices.last].compactMap({ $0 }) {
            let slot = bars[index]
            guard let measured = labelWidths[slot.dayKey], measured.isFinite, measured > 0,
                  measured <= calendar.availableWidth else { continue }
            let center = min(calendar.availableWidth - measured / 2, max(measured / 2, slot.centerX))
            guard !labels.contains(where: {
                $0.index == index || abs($0.centerX - center) < $0.width / 2 + measured / 2
            }) else { continue }
            labels.append(.init(index: index, dayKey: slot.dayKey, centerX: center, width: measured))
            digest.combine(index)
            digest.combine(measured)
        }
        let base = Self(mode: mode, availableWidth: calendar.availableWidth, plotHeight: height, slotPitch: pitch,
                        maxValue: calendar.maxValue, activeAverageValue: calendar.activeAverageValue,
                        activeSpanMaxX: columns.last(where: { $0.state != .future })?.hitMaxX ?? 0,
                        slots: bars, labels: labels.sorted { $0.index < $1.index }, geometryDigest: digest.value,
                        indexByKey: lookup, peakIndex: peak, todayIndex: today)
        return focusedValuesByDayKey.map(base.focusing) ?? base
    }

    private static func extent(_ value: Double, peak: Double, mode: Mode, height: Double)
        -> (topY: Double, height: Double) {
        let minimum = mode == .bilateral ? 3.0 : 2.5
        let length = value > 0 && peak > 0 ? min(height, max(minimum, height * (value / peak))) : 0
        return ((height - length) / (mode == .bilateral ? 2 : 1), length)
    }

    private static func hitIndex(x: Double, width: Double, count: Int,
                                 bounds: (Int) -> (Double, Double)) -> Int? {
        guard x.isFinite, x >= 0, x <= width, count > 0, width > 0 else { return nil }
        if x == width { return count - 1 }
        var index = min(count - 1, Int((x / width) * Double(count)))
        // Honor the actual edges if rounding in either direction crossed a boundary.
        let (lo, hi) = bounds(index)
        if x < lo { index -= 1 }
        if x >= hi { index += 1 }
        return (0..<count).contains(index) ? index : nil
    }

    static func orderedSlots(_ slots: [PilaCalendarBarInput], fillInternalDayGaps: Bool) -> [PilaCalendarBarInput] {
        // ISO day keys also order a partial period spanning two months.
        var days = slots.allSatisfy { $0.dayKey.utf8.count == 10 }
            ? slots.sorted { $0.dayKey < $1.dayKey }
            : slots.sorted { $0.dayOfMonth < $1.dayOfMonth }
        // Complete internal gaps for sparse inputs. Preserve explicit shorter periods.
        if fillInternalDayGaps, let first = days.first, let last = days.last,
           (1...31).contains(first.dayOfMonth), (1...31).contains(last.dayOfMonth),
           last.dayOfMonth - first.dayOfMonth + 1 > days.count,
           let date = AppDate.parseDayKeyComponents(first.dayKey, minYear: 1, maxYear: 9999),
           days.allSatisfy({ $0.dayKey.prefix(7) == first.dayKey.prefix(7) }) {
            let supplied = Dictionary(days.map { ($0.dayOfMonth, $0) }, uniquingKeysWith: { a, _ in a })
            days = (first.dayOfMonth...last.dayOfMonth).map { day in
                supplied[day] ?? .init(dayKey: AppDate.formatDayKey(year: date.year, month: date.month, day: day),
                                       dayOfMonth: day, value: 0, isMissing: true)
            }
        }
        return days
    }

    // Transitional array API. Preserve its narrow-slot bounds and future hit
    // semantics for pre-v4 callers; new interactions use the instance hitTest.
    public static func build(slots: [PilaCalendarBarInput], availableWidth: Double) -> [PilaBarcodeBar] {
        let layout = build(slots: slots, availableWidth: availableWidth, mode: .bilateral)
        return layout.slots.map { slot in
            let width = min(slot.width, layout.slotPitch * 0.84)
            let fraction = layout.maxValue > 0 ? slot.value / layout.maxValue : 0
            let future = slot.state == .future, missing = slot.state == .missing
            return PilaBarcodeBar(dayKey: slot.dayKey, dayOfMonth: slot.dayOfMonth,
                                  x: slot.centerX - width / 2, width: width,
                                  hitMinX: slot.hitMinX, hitMaxX: slot.hitMaxX,
                                  normalizedValue: fraction, alpha: future ? 0.14 : missing ? 0.24 : 1,
                                  isMissing: missing, isFuture: future, isToday: slot.isToday, isPeak: slot.isPeak)
        }
    }

    public static func hitTest(x: Double, bars: [PilaBarcodeBar]) -> PilaBarcodeBar? {
        hitIndex(x: x, width: bars.last?.hitMaxX ?? 0, count: bars.count,
                 bounds: { (bars[$0].hitMinX, bars[$0].hitMaxX) }).map { bars[$0] }
    }
}

// MARK: - S2 and S3 · Empty and delegated Live states

public struct PilaCrosshairFieldLayout: Hashable, Sendable {
    public let size = 73.0
    public let arm = 6.5
    public let centers: [PilaPoint2D]

    public init() {
        centers = (0..<9).map { i in
            PilaPoint2D(x: 6.5 + 30 * Double(i % 3), y: 6.5 + 30 * Double(i / 3))
        }
    }
}

public struct PilaContactBlobGeometry: Hashable, Sendable {
    public let parent, child: PilaPoint2D
    public let parentRadius = 15.0, childRadius = 12.0, pinDiameter = 4.0
    public let width, height: Double
    /// Ordered clockwise, with straight joins inside the two disks.
    public let neck: [PilaMetaballGeometry.Cubic]

    public init() {
        let mean = (parentRadius + childRadius) / 2
        // The solver takes a *half* neck ratio relative to the mean radius.
        let shape = PilaMetaballGeometry.solve(.init(r1: parentRadius, r2: childRadius,
                                                     distanceRatio: 44 / mean, halfNeckRatio: 0.36 / 2))
        let left = shape.center1.x - parentRadius
        let top = shape.center2.y - childRadius
        func local(_ point: PilaPoint2D) -> PilaPoint2D {
            .init(x: point.x - left, y: point.y - top)
        }
        parent = local(shape.center1)
        child = local(shape.center2)
        width = child.x + childRadius
        height = parent.y + parentRadius
        if let upper = shape.upper, let lower = shape.lower {
            neck = [.init(start: local(upper.start), control1: local(upper.control1),
                          control2: local(upper.control2), end: local(upper.end)),
                    .init(start: local(lower.end), control1: local(lower.control2),
                          control2: local(lower.control1), end: local(lower.start))]
        } else {
            neck = []
        }
    }
}

// MARK: - S4 · Monochrome density field and real-sample path

public struct PilaHalftonePathLayout: Hashable, Sendable {
    public struct Dot: Hashable, Sendable {
        public let x, y, diameter, density: Double
    }

    public let dots: [Dot]
    public let nodes: [PilaPoint2D]
    public let sampleCount: Int
    public let geometryDigest: UInt64
    public var isActive: Bool { !nodes.isEmpty }

    public static func build(snapshot: LiveTPSSnapshot, width: Double = 190, height: Double = 160,
                             bleed: Bool = true) -> Self {
        let live = snapshot.pilaPresentation
        let count = min(20, live.sparkline.count)
        // Reuse the monotone cubic and quiet guard on the exact path window.
        // Earlier samples contribute only to the GLOBAL count, never its shape.
        let curve = PilaLiveHalftoneMistLayout.build(snapshot: live, capacity: 8)
        let pitch = 6.0
        let columns = bleed ? ceil(width / pitch) + 1 : floor(width / pitch)
        let rows = bleed ? ceil(height / pitch) + 1 : floor(height / pitch)
        guard width >= 1, height >= 1, columns > 0, rows > 0, columns * rows <= 1_000_000 else {
            return .init(dots: [], nodes: [], sampleCount: count, geometryDigest: 0)
        }
        var digest = PilaGeometryDigest()
        digest.combine(width)
        digest.combine(height)
        digest.combine(bleed)
        digest.combine(curve.geometryDigest)
        let dx = width >= 56 ? 18 : width * 0.25
        let dy = height >= 64 ? 18 : height * 0.25
        let xOrigin = (width - (columns - 1) * pitch) / 2
        let yOrigin = (height - (rows - 1) * pitch) / 2

        // Center the area under the interpolant, including the flat extensions
        // at both edges. Keep a single affine scale for the field and nodes.
        func crest(_ x: Double) -> Double {
            curve.normalizedCrest(atNormalizedX: (x - dx) / (width - 2 * dx))
        }
        let mean = (0..<32).reduce(0.0) { sum, i in
            sum + crest(width * (Double(i) + 0.5) / 32) / 32
        }
        let span = (height / 2 - dy) / max(mean, 1 - mean)
        func ordinate(_ level: Double) -> Double {
            min(height - dy, max(dy, height / 2 + (mean - level) * span))
        }
        let nodes = curve.isActive ? curve.samples.indices.map { i -> PilaPoint2D in
            let fraction = curve.samples.count > 1 ? Double(i) / Double(curve.samples.count - 1) : 1
            return .init(x: dx + (width - 2 * dx) * fraction,
                         y: ordinate(curve.samples[i] / curve.peakSampleTPS))
        } : []

        // Two low-frequency waves with independent phases, bounded by 1.5 pitches.
        let phase = Double(curve.geometryDigest & 0xffff) * (2 * Double.pi / 65536)
        let offset = Double((curve.geometryDigest >> 16) & 0xffff) * (2 * Double.pi / 65536)
        var dots = [Dot]()
        dots.reserveCapacity(Int(columns) * Int(rows))
        for col in 0..<Int(columns) {
            let x = xOrigin + Double(col) * pitch
            let ripple = sin(x / 13 + phase) + 0.5 * sin(x / 7 + offset)
            let edge = ordinate(crest(x)) + min(pitch, height / 24) * ripple
            for row in 0..<Int(rows) {
                let y = yOrigin + Double(row) * pitch
                let depth = (y - edge) / pitch
                let diameter, density: Double
                if !curve.isActive || depth < -4 {
                    (diameter, density) = (1, 0)
                } else if depth < -1.5 {
                    diameter = 1 + 0.6 * exp(1.6 * (depth + 1.5))
                    density = 0
                } else if depth < 1 {
                    density = (depth + 1.5) / 2.5
                    diameter = 1.6 + 1.4 * density
                } else {
                    density = 1
                    diameter = 4 + 0.6 * sin(x / 17 + phase) * cos(y / 21 + offset)
                }
                dots.append(.init(x: x, y: y, diameter: diameter, density: density))
            }
        }
        return .init(dots: dots, nodes: nodes, sampleCount: count, geometryDigest: digest.value)
    }
}

// MARK: - S6 · Unbacked hatch track

public struct PilaHatchTrackLayout: Hashable, Sendable {
    public struct Line: Hashable, Sendable {
        public let start, end: PilaPoint2D
    }

    public let lines: [Line]
    /// nil means a static loading placeholder, distinct from a measured zero.
    public let boundaryX: Double?

    public static func build(width: Double, fraction: Double? = nil) -> Self {
        guard width.isFinite, width > 0, width / 5 <= 1_000_000 else {
            return .init(lines: [], boundaryX: nil)
        }
        let slope = sqrt(3.0)
        let run = 9 / slope
        var lines = [Line]()
        // Clip both end strokes to the actual bounds, including sub-pitch tracks.
        for i in -1...Int(floor(width / 5)) {
            let origin = Double(i) * 5
            let left = max(0, origin), right = min(width, origin + run)
            guard right > left else { continue }
            lines.append(Line(start: .init(x: left, y: 9 - (left - origin) * slope),
                              end: .init(x: right, y: max(0, 9 - (right - origin) * slope))))
        }
        let boundary = fraction.flatMap { $0.isFinite ? width * min(1, max(0, $0)) : nil }
        return .init(lines: lines, boundaryX: boundary)
    }
}
