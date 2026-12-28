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

public struct PilaBridgeTicketMetrics: Hashable, Sendable {
    public let axis: PilaSeamAxis
    public let outerCornerRadius, seamGap, bridgeLength, bridgeFilletRadius: Double
    public let dotDiameter, dotBridgeClearance, dotOuterMargin, targetSlotCoverage: Double

    public init(axis: PilaSeamAxis = .horizontalSeam, outerCornerRadius: Double = 13,
                seamGap: Double = 11, bridgeLength: Double = 20, bridgeFilletRadius: Double = 5.5,
                dotDiameter: Double = 1.4, dotBridgeClearance: Double = 10, dotOuterMargin: Double = 14,
                targetSlotCoverage: Double = 0.71) {
        func length(_ value: Double) -> Double { value.isFinite ? max(0, value) : 0 }
        self.axis = axis
        self.outerCornerRadius = length(outerCornerRadius)
        self.seamGap = length(seamGap)
        self.bridgeLength = length(bridgeLength)
        self.bridgeFilletRadius = length(bridgeFilletRadius)
        self.dotDiameter = length(dotDiameter)
        self.dotBridgeClearance = length(dotBridgeClearance)
        self.dotOuterMargin = length(dotOuterMargin)
        self.targetSlotCoverage = min(1, length(targetSlotCoverage))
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
        let span = min(inner - outer, slot * m.targetSlotCoverage)
        guard depth.isFinite, splitOffset.isFinite, splitOffset >= m.seamGap / 2,
              splitOffset <= depth - m.seamGap / 2, m.seamGap >= m.dotDiameter,
              radius > 0, span >= m.dotDiameter else {
            return .init(leadingDots: [], trailingDots: [], leadingCoverage: 0, trailingCoverage: 0,
                         bridgeStart: slot, bridgeEnd: end)
        }

        let intervals = Int(min(512, max(1, (span / max(9, m.dotDiameter)).rounded(.down))))
        let first = outer + (inner - outer - span) / 2
        func point(_ offset: Double) -> PilaPoint2D {
            horizontal ? .init(x: offset, y: splitOffset) : .init(x: splitOffset, y: offset)
        }
        let offsets = (0...intervals).map { first + span * (Double($0) / Double(intervals)) }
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
}

public enum PilaDotGlyphCatalog {
    public static func rows(for kind: PilaDotGlyphKind) -> [UInt16] {
        switch kind {
        case .at:
            return [0b000000000, 0b001111100, 0b010000010, 0b010111010, 0b010101010,
                    0b010111100, 0b010000000, 0b001111100, 0b000000000]
        case .braces:
            return [0b000000000, 0b011000110, 0b010000010, 0b010000010, 0b110000011,
                    0b010000010, 0b010000010, 0b011000110, 0b000000000]
        case .cube:
            return [0b000010000, 0b001101100, 0b010000010, 0b011000110, 0b010111010,
                    0b010010010, 0b010010010, 0b001101100, 0b000010000]
        case .prompt:
            return [0b000000000, 0b011000000, 0b001100000, 0b000110000, 0b000110000,
                    0b001100000, 0b011000000, 0b000001110, 0b000000000]
        case .signal:
            return [0b000000000, 0b000000010, 0b000000010, 0b000001010, 0b000001010,
                    0b000101010, 0b000101010, 0b010101010, 0b000000000]
        case .hourglass:
            return [0b000000000, 0b011111110, 0b001000100, 0b000101000, 0b000010000,
                    0b000101000, 0b001111100, 0b011111110, 0b000000000]
        case .directory:
            return [0b000000000, 0b011100000, 0b011111110, 0b011111110, 0b010000010,
                    0b010000010, 0b010000010, 0b011111110, 0b000000000]
        case .flag:
            return [0b000000000, 0b011100000, 0b011111110, 0b011111110, 0b010011110,
                    0b010000000, 0b010000000, 0b010000000, 0b000000000]
        case .sparkle:
            return [0b000000000, 0b000010000, 0b000010000, 0b000111000, 0b011111110,
                    0b000111000, 0b000010000, 0b000010000, 0b000000000]
        case .power:
            return [0b000010000, 0b001010100, 0b010010010, 0b010010010, 0b010000010,
                    0b010000010, 0b010000010, 0b001111100, 0b000000000]
        }
    }

    public static func grid(for kind: PilaDotGlyphKind) -> [[Bool]] {
        rows(for: kind).map { mask in (0..<9).map { mask & (1 << (8 - $0)) != 0 } }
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
        "/": [1,1,2,4,8,16,16], "+": [0,4,4,31,4,4,0]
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
