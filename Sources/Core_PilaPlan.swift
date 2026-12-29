import Foundation

// MARK: - Open quota dial

public struct PilaDotNumeralDot: Hashable, Sendable {
    public let x, y, diameter: Double

    fileprivate var minX: Double { x - diameter / 2 }
    fileprivate var maxX: Double { x + diameter / 2 }
}

public struct PilaDotNumeralLayout: Hashable, Sendable {
    public let value: Int
    public let dialDiameter, digitPitch, digitDotDiameter, percentPitch, percentDotDiameter: Double
    public let digitDots, percentDots: [PilaDotNumeralDot]
    public var allDots: [PilaDotNumeralDot] { digitDots + percentDots }
    public let digitMinX, digitMaxX, totalMinX, totalMaxX, minRingClearance: Double
    public let trimmedLeadingColumns: Int
    public let geometryDigest: UInt64

    public static func build(value: Int, dialDiameter: Double = 128, includePercent: Bool = true,
                             ringRadiusNorm: Double = PilaDotRingDialLayout.ringRadiusNorm,
                             ringDotDiameterNorm: Double = PilaDotRingDialLayout.filledDotDiameterNorm) -> Self {
        let value = min(100, max(0, value))
        let diameter = dialDiameter.isFinite ? max(0, dialDiameter) : 0
        let center = diameter / 2
        let scale = diameter / 128
        let pitch = (value < 100 ? 4.5 : 3.5) * scale
        let dot = diameter > 0 ? max(1.4, (value < 100 ? 2.5 : 2.0) * scale) : 0
        let unit = (value < 100 ? 3.0 : 2.5) * scale
        let percentDot = diameter > 0 ? max(1.4, 1.5 * scale) : 0

        // Lay out the suffix from the trimmed digit ink, then center the entire readout.
        let points = PilaDotStampFont.glyphPoints(for: String(value)).points
        let left = points.map(\.col).min() ?? 0
        let right = points.map(\.col).max() ?? 0
        let middle = Double(left + right) / 2
        let digits = points.map { point in
            PilaDotNumeralDot(x: (Double(point.col) - middle) * pitch,
                              y: center + Double(point.row - 3) * pitch, diameter: dot)
        }
        let halfWidth = (Double(right) - middle) * pitch + dot / 2
        // Each percent dot is a filled disc. Its radius defines the ink edge, without any stroke.
        let start = halfWidth + unit + percentDot / 2
        let percentPoints = includePercent ? PilaDotStampFont.glyphPoints(for: "%").points : []
        let percent = percentPoints.map { point in
            let x = start + Double(point.col) * unit
            let y = center + 3 * pitch + Double(point.row - 6) * unit
            return PilaDotNumeralDot(x: x, y: y, diameter: percentDot)
        }
        let allDots = digits + percent
        let minX = allDots.lazy.map(\.minX).min() ?? 0
        let maxX = allDots.lazy.map(\.maxX).max() ?? 0
        let offset = center - (minX + maxX) / 2
        func shifted(_ point: PilaDotNumeralDot) -> PilaDotNumeralDot {
            .init(x: point.x + offset, y: point.y, diameter: point.diameter)
        }
        let outermost = allDots.reduce(0.0) { radius, point in
            max(radius, hypot(point.x + offset - center, point.y - center) + point.diameter / 2)
        }
        let innerRadius = diameter * (max(0, ringRadiusNorm) - max(0, ringDotDiameterNorm) / 2)
        var digest = PilaGeometryDigest()
        digest.combine(value)
        digest.combine(diameter)
        digest.combine(includePercent)
        digest.combine(innerRadius)
        return Self(value: value, dialDiameter: diameter, digitPitch: pitch, digitDotDiameter: dot,
                    percentPitch: unit, percentDotDiameter: percentDot,
                    digitDots: digits.map(shifted), percentDots: percent.map(shifted),
                    digitMinX: offset - halfWidth, digitMaxX: offset + halfWidth,
                    totalMinX: minX + offset, totalMaxX: maxX + offset,
                    minRingClearance: innerRadius - outermost, trimmedLeadingColumns: left, geometryDigest: digest.value)
    }
}

extension PilaDotStampFont {
    public static func numeralLayout(for value: Int, dialDiameter: Double = 128, includePercent: Bool = true,
                                     ringRadiusNorm: Double = PilaDotRingDialLayout.ringRadiusNorm,
                                     ringDotDiameterNorm: Double = PilaDotRingDialLayout.filledDotDiameterNorm) -> PilaDotNumeralLayout {
        .build(value: value, dialDiameter: dialDiameter, includePercent: includePercent,
               ringRadiusNorm: ringRadiusNorm, ringDotDiameterNorm: ringDotDiameterNorm)
    }
}

public struct PilaRingDot: Hashable, Sendable {
    public let index: Int
    public let xNorm, yNorm, fillFraction: Double
}

extension PlanWindowSummary {
    var pilaRemaining: Int { remainingPercent ?? (100 - usedPercent) }
    var pilaCritical: Bool { pilaRemaining <= 5 || usedPercent >= 100 || alertLevel == .critical }
}

struct PilaPlanPresentationRisk: Equatable, Sendable {
    enum Kind: String, Sendable {
        case lowerEarlier = "pilaOtherPoolRiskNote"
        case hiddenEarlier = "pilaHiddenPoolEarlierRiskNote"
        case hiddenLow = "pilaHiddenPoolLowRiskNote"
        case hiddenUrgent = "pilaHiddenPoolUrgentRiskNote"
    }

    let window: PlanWindowSummary
    let kind: Kind
    var localizationKey: String { kind.rawValue }
}

extension PilaPlanWindows {
    /// Only the canonical two-family, two-duration matrix can share headings.
    /// A missing, duplicated or custom pool must retain its own complete title.
    var sharesColumnHeadings: Bool {
        primary.map(\.poolKind) == [.agyGemini5h, .agyPartner5h, .agyGemini7d, .agyPartner7d]
            && primary.map(\.durationTag) == ["5H", "5H", "7D", "7D"]
    }

    func presentationRisk(isOverflowExpanded: Bool) -> PilaPlanPresentationRisk? {
        let visibleBands = isOverflowExpanded ? secondary.count : max(0, PilaPlanConstants.maxCollapsedWindows - primary.count)
        let hidden = secondary.dropFirst(visibleBands)
        // min(by:) retains the first pool on a full tie. Compare absolute
        // depletion times because different pools may have different samples.
        let candidate = hidden.lazy.filter {
            $0.pilaCritical || $0.isLowRisk || $0.pilaDepletion(updatedAt: updatedAt) != nil
        }.min { lhs, rhs in
            if lhs.pilaExhausted != rhs.pilaExhausted { return lhs.pilaExhausted }
            if lhs.pilaRemaining != rhs.pilaRemaining { return lhs.pilaRemaining < rhs.pilaRemaining }
            guard let time = lhs.pilaDepletion(updatedAt: updatedAt)?.time else { return false }
            return rhs.pilaDepletion(updatedAt: updatedAt).map { time < $0.time } ?? true
        }
        if let candidate {
            if candidate.isLowRisk || candidate.pilaRemaining < 10 || candidate.usedPercent >= 100 {
                return .init(window: candidate, kind: .hiddenLow)
            }
            // Ranking by remaining quota can select a later depletion.
            return .init(window: candidate, kind: candidate.id == riskBanner?.id ? .hiddenEarlier : .hiddenUrgent)
        }
        guard let riskBanner else { return nil }
        return .init(window: riskBanner, kind: .lowerEarlier)
    }
}

struct PilaPlanFocus: Equatable, Sendable {
    private let candidates: [PlanWindowSummary]

    init(_ summaries: [PlanSourceSummary], single: Bool) {
        candidates = summaries.filter { $0.status == .ready }.flatMap {
            PilaPlanWindows($0, isSingleSource: single).primary
        }
    }

    // The live readout uses now + ETA. Keep source and dial order on ties.
    func winner(at now: Date) -> PlanWindowSummary? {
        var earliest = Date.distantFuture
        var winner: PlanWindowSummary?
        for window in candidates {
            if let depletion = window.pilaDepletion(updatedAt: nil, now: now), depletion.time < earliest {
                earliest = depletion.time
                winner = window
            }
        }
        return winner
    }
}

extension QuotaPaceSnapshot {
    var pilaRingPoint: Point2D { PilaDotRingDialLayout.markerPoint(expectedRemainingFraction) }
    func pilaTickX(width: Double) -> Double { 2 + max(0, width - 4) * expectedRemainingFraction }
}

public struct PilaDotRingDialLayout: Hashable, Sendable {
    public static let dotCount = 40
    public static let startAngleDeg = 130.0
    public static let sweepAngleDeg = 280.0
    public static let ringRadiusNorm = 0.39
    private static let filledDotDiameter = 2.6
    public static let filledDotDiameterNorm = filledDotDiameter / 128.0
    public static let markerRadiusNorm = 0.465

    public struct Metrics: Hashable, Sendable {
        public let markerDiameter, markerStroke, filledDiameter, emptyDiameter: Double

        public init(dialDiameter: Double) {
            let scale = dialDiameter.isFinite ? max(0, dialDiameter) / 128 : 0
            markerDiameter = 5.5 * scale
            markerStroke = scale
            filledDiameter = filledDotDiameter * scale
            emptyDiameter = 1.6 * scale
        }

        public func dotDiameter(fillFraction: Double) -> Double {
            fillFraction > 0 ? filledDiameter * sqrt(min(1, fillFraction)) : emptyDiameter
        }
    }

    public let dots: [PilaRingDot]
    public let remainingFraction: Double
    public let expectedRemainingFraction, paceDelta, earlyDepletionSeconds: Double?
    public let expectedMarkerPoint: Point2D?
    public let geometryDigest: UInt64

    public var lastFilledDotIndex: Int? { dots.last(where: { $0.fillFraction > 0 })?.index }

    public var urgentGlowPoint: Point2D? {
        lastFilledDotIndex.map { Point2D(x: dots[$0].xNorm, y: dots[$0].yNorm) }
    }

    public static func ceramicMixFactor(index: Int, endIndex: Int) -> Double {
        let t = Double(index) / Double(max(1, endIndex))
        let tail = max(0, 1 - (Double(endIndex) - Double(index)) / 4)
        return min(1, max(0, 0.77 * t + 0.23 * tail))
    }

    public func numeralLayout(dialDiameter: Double = 128, includePercent: Bool = true) -> PilaDotNumeralLayout {
        .build(value: Int((remainingFraction * 100).rounded()), dialDiameter: dialDiameter, includePercent: includePercent)
    }

    private static func point(_ fraction: Double, radius: Double) -> Point2D {
        let angle = (startAngleDeg + sweepAngleDeg * fraction) * .pi / 180
        return Point2D(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
    }

    static func markerPoint(_ fraction: Double) -> Point2D {
        point(fraction, radius: markerRadiusNorm)
    }

    public static func build(remainingFraction: Double, expectedRemainingFraction: Double? = nil,
                             secondsToReset: Double? = nil, secondsToExhaustion: Double? = nil) -> Self {
        let remaining = remainingFraction.isFinite ? min(1, max(0, remainingFraction)) : 0
        let expected = expectedRemainingFraction.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        let scaled = remaining * Double(dotCount)
        let dots = (0..<dotCount).map { index in
            let p = point(Double(index) / Double(dotCount - 1), radius: ringRadiusNorm)
            return PilaRingDot(index: index, xNorm: p.x, yNorm: p.y, fillFraction: min(1, max(0, scaled - Double(index))))
        }
        var early: Double?
        if let reset = secondsToReset, let eta = secondsToExhaustion,
           reset.isFinite, eta.isFinite, eta > 0, eta < reset {
            early = reset - eta
        }
        var digest = PilaGeometryDigest()
        digest.combine(remaining)
        digest.combine(expected ?? -1)
        // Countdown text lives outside the bitmap. Only the risk transition affects ink.
        digest.combine(early != nil)
        return Self(dots: dots, remainingFraction: remaining, expectedRemainingFraction: expected,
                    paceDelta: expected.map { remaining - $0 }, earlyDepletionSeconds: early,
                    expectedMarkerPoint: expected.map(markerPoint), geometryDigest: digest.value)
    }
}

// A preference lasts for this launch. An automatic choice lasts for the
// current presentation only, even if another source changes risk mid-refresh.
enum PilaPlanAccordion {
    static func resolve(_ summaries: [PlanSourceSummary], preferred: AgentSource?,
                        latched: AgentSource?, now: Date) -> AgentSource? {
        for source in [preferred, latched].compactMap({ $0 }) {
            if summaries.contains(where: { $0.source == source }) { return source }
        }
        // max(by:) retains the first source on ties. Use the full set of
        // windows here, including the ones behind the overflow disclosure.
        return summaries.max { priority($0, now: now) < priority($1, now: now) }?.source
    }

    private enum Priority: Int {
        case normal, low, early, critical, exhausted, failure
    }

    private static func priority(_ summary: PlanSourceSummary, now: Date) -> Int {
        if case .failed = summary.status { return Priority.failure.rawValue }
        if summary.notice != .none { return Priority.failure.rawValue }
        guard summary.status == .ready else { return Priority.normal.rawValue }
        return summary.activeWindows.reduce(Priority.normal.rawValue) { highest, window in
            let priority: Priority
            if window.pilaExhausted { priority = .exhausted }
            else if window.pilaCritical { priority = .critical }
            else if window.pilaDepletion(updatedAt: summary.updatedAt, now: now) != nil { priority = .early }
            else if window.isLowRisk { priority = .low }
            else { priority = .normal }
            return max(highest, priority.rawValue)
        }
    }

    static func showsLoginInfo(hasIdentity: Bool, isStaticRender: Bool) -> Bool {
        hasIdentity && !isStaticRender
    }
}

/// A blocking failure and a non-blocking refresh notice have the same retry
/// rules. Keep the deadline check live until the store reconciles the phase.
struct PilaPlanFailure: Equatable, Sendable {
    let error: CoreQuotaError
    let retryAt: Date?

    init?(_ summary: PlanSourceSummary) {
        if case .failed(let error, let deadline) = summary.status {
            self.error = error
            retryAt = deadline
        } else {
            switch summary.notice {
            case .none: return nil
            case .rateLimited(let deadline):
                error = .rateLimited
                retryAt = deadline
            case .staleError(let error):
                self.error = error
                retryAt = nil
            }
        }
    }

    func coolingDown(at now: Date) -> Bool {
        error == .rateLimited && retryAt.map { $0 > now } == true
    }
}
