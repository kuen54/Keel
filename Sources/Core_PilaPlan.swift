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
            $0.pilaRemaining < 15 || $0.pilaDepletion(updatedAt: updatedAt, now: evaluatedAt) != nil
        }.min { lhs, rhs in
            if lhs.pilaExhausted != rhs.pilaExhausted { return lhs.pilaExhausted }
            if lhs.pilaRemaining != rhs.pilaRemaining { return lhs.pilaRemaining < rhs.pilaRemaining }
            guard let time = lhs.pilaDepletion(updatedAt: updatedAt, now: evaluatedAt)?.time else { return false }
            return rhs.pilaDepletion(updatedAt: updatedAt, now: evaluatedAt).map { time < $0.time } ?? true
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
        self.init(columns: summaries.map { PilaPlanColumn($0, isSingleSource: single) })
    }

    init(columns: [PilaPlanColumn]) {
        candidates = columns.filter { $0.summary.status == .ready }.flatMap { $0.windows.primary }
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

// MARK: - PLAN tri-gauge

struct PlanWindowKey: Hashable, Sendable {
    let source: AgentSource
    let id: String

    init(source: AgentSource, id: String) {
        self.source = source
        self.id = id
    }

    init(_ window: PlanWindowSummary) {
        self.init(source: window.source, id: window.id)
    }
}

struct PilaPlanColumn: Equatable, Sendable {
    enum Action: Equatable, Sendable { case retry, refresh }

    let summary: PlanSourceSummary
    let windows: PilaPlanWindows
    let upper: [PlanWindowSummary]
    let lower: [PlanWindowSummary]

    var canExpand: Bool {
        summary.status == .ready && (!windows.primary.isEmpty || !windows.secondary.isEmpty)
    }

    init(_ summary: PlanSourceSummary, isSingleSource: Bool, now: Date? = nil) {
        self.summary = summary
        let windows = PilaPlanWindows(summary, isSingleSource: isSingleSource, now: now)
        self.windows = windows
        if isSingleSource {
            upper = windows.primary
        } else {
            // min retains the original order on a full tie. Unknown durations
            // rank after every measured window at the same remaining balance.
            let tightest = windows.primary.min { left, right in
                if left.pilaRemaining != right.pilaRemaining { return left.pilaRemaining < right.pilaRemaining }
                return (left.durationSeconds ?? .infinity) < (right.durationSeconds ?? .infinity)
            }
            upper = tightest.map { [$0] } ?? []
        }
        let rendered = Set(upper.map(PlanWindowKey.init))
        lower = (windows.primary + windows.secondary).filter { !rendered.contains(PlanWindowKey($0)) }
    }

    var showsCacheBadge: Bool {
        if case .staleError = summary.notice { return true }
        return summary.isOfflineCached || summary.status == .staleExpired
    }

    var hidden: Int { max(0, upper.count + lower.count - PilaPlanConstants.maxCollapsedWindows) }

    func viewport(expanded: Bool) -> Int {
        let limit = expanded ? PilaPlanConstants.maxExpandedWindowsBeforeScrolling : PilaPlanConstants.maxCollapsedWindows
        return min(lower.count, max(0, limit - upper.count))
    }

    func action(at now: Date) -> Action? {
        guard !summary.isRefreshing else { return nil }
        if let failure = PilaPlanFailure(summary) {
            if failure.coolingDown(at: now) { return nil }
            return failure.error == .unauthorized ? .refresh : .retry
        }
        // Refresh probes credentials again. Login disclosure only exists
        // inside the Codex account header and cannot sign the user in.
        switch summary.status {
        case .noAccount, .staleExpired: return .refresh
        default: return nil
        }
    }

    func needsAttention(at now: Date) -> Bool {
        if summary.notice != .none { return true }
        switch summary.status {
        case .noAccount, .failed, .staleExpired: return true
        case .loading, .unobserved: return false
        case .ready:
            return (upper + lower).contains {
                $0.pilaRemaining < 15 || $0.pilaDepletion(updatedAt: summary.updatedAt, now: now) != nil
            }
        }
    }
}

struct PilaPlanDeck: Equatable, Sendable {
    enum Lamp: Equatable, Sendable {
        case none, healthy, warning, focal(PlanWindowKey)

        var candidate: PilaOrbCandidate? {
            let face = "plan.quota"
            switch self {
            case .none: return nil
            case .healthy:
                return .init(id: "plan-lamp", role: .lamp, priority: .p4, semantic: .mint,
                             faceId: face, cardId: face)
            case .warning:
                return .init(id: "plan-warning", role: .lamp, priority: .p1, semantic: .coral,
                             faceId: face, cardId: face, specificity: 2)
            case .focal(let key):
                return .init(id: "plan-early-\(key.source.rawValue)-\(key.id)", role: .focalLamp,
                             priority: .p1, semantic: .coral, faceId: face, cardId: face, specificity: 2)
            }
        }
    }

    let columns: [PilaPlanColumn]
    let winner: PlanWindowSummary?
    let lamp: Lamp
    let now: Date

    init(_ summaries: [PlanSourceSummary], now: Date) {
        self.now = now
        let columns = summaries.map { PilaPlanColumn($0, isSingleSource: summaries.count == 1, now: now) }
        self.columns = columns
        winner = PilaPlanFocus(columns: columns).winner(at: now)
        if let winner, columns.contains(where: { $0.upper.contains(winner) }) {
            lamp = .focal(PlanWindowKey(winner))
        } else if columns.contains(where: { $0.needsAttention(at: now) }) {
            lamp = .warning
        } else {
            lamp = summaries.contains { $0.status == .ready } ? .healthy : .none
        }
    }

    func expanded(_ preferred: AgentSource?, visible: Bool) -> AgentSource? {
        guard visible, columns.count > 1,
              columns.contains(where: { $0.summary.source == preferred && $0.canExpand }) else { return nil }
        return preferred
    }

    func toggling(_ source: AgentSource, current: AgentSource?) -> AgentSource? {
        guard expanded(source, visible: true) != nil else { return expanded(current, visible: true) }
        return current == source ? nil : source
    }
}

/// Reserve the same vertical slots in every column. Action space is only
/// interactive in columns that actually have a link.
struct PilaPlanGrid: Equatable, Sendable {
    let width, diameter, mainHeight, actionHeight: Double
    var height: Double { mainHeight + actionHeight }

    init(_ deck: PilaPlanDeck) {
        let count = deck.columns.count
        width = count == 3 ? 112 : count == 2 ? 168 : 171
        diameter = count == 3 ? 88 : count == 2 ? 112 : 128
        let notices = deck.columns.map { column in
            guard !column.upper.isEmpty else { return 0 }
            let status = column.showsCacheBadge ? 1 : 0
            guard let failure = PilaPlanFailure(column.summary) else { return status }
            return status + (failure.coolingDown(at: deck.now) ? 2 : 1)
        }
        // Two-line brand header, dial, title, reset, pace and optional notices.
        mainHeight = 34 + diameter + 51 + Double(notices.max() ?? 0) * 17
        actionHeight = deck.columns.contains { $0.action(at: deck.now) != nil } ? 24 : 0
    }
}

/// The shared Escape stack owns chronology. Each transition adds at most one
/// layer and removes only invalidated entries, leaving other sources in place.
struct PlanExpansionState: Equatable, Sendable {
    enum Layer: Hashable, Sendable {
        case overflow(AgentSource), detail(AgentSource), login

        var id: String {
            switch self {
            case .overflow(let source): "plan-overflow-\(source.rawValue)"
            case .detail: "plan-detail"
            case .login: "plan-login"
            }
        }
    }

    enum Event: Equatable, Sendable {
        case toggleOverflow(AgentSource)
        case select(AgentSource?)
        case disclose(Bool)
        case dismiss(Layer)
        case close
        case sourcesChanged
        case availability(detail: AgentSource?, overflow: Set<AgentSource>)
    }

    private(set) var overflows = Set<AgentSource>()
    private(set) var detail: AgentSource?
    private(set) var login = false

    func changes(from old: Self) -> (remove: Set<Layer>, push: Set<Layer>) {
        let before = old.layers, after = layers
        return (before.subtracting(after), after.subtracting(before))
    }

    private var layers: Set<Layer> {
        var result = Set(overflows.map(Layer.overflow))
        if let detail { result.insert(.detail(detail)) }
        if login { result.insert(.login) }
        return result
    }

    mutating func apply(_ event: Event, active: Set<AgentSource>, mode: TelemetryVisualMode, onPlan: Bool) {
        guard onPlan, event != .close else {
            self = Self()
            return
        }
        switch event {
        case .toggleOverflow(let source): overflows.formSymmetricDifference([source])
        case .select(let source): detail = source
        case .disclose(let expanded): login = expanded
        case .dismiss(.overflow(let source)): overflows.remove(source)
        case .dismiss(.detail(let source)):
            if detail == source { PilaPlanDetail.dismiss(&detail) }
        case .dismiss(.login): login = false
        case .availability(let expanded, let overflow):
            if expanded == nil { detail = nil }
            overflows.formIntersection(overflow)
        case .close, .sourcesChanged: break
        }
        overflows.formIntersection(mode == .pila ? active : [])
        if let detail, mode != .pila || active.count < 2 || !active.contains(detail) {
            self.detail = nil
        }
        let codexVisible = active.contains(.codex) && (mode != .pila || active.count == 1 || detail == .codex)
        if !codexVisible { login = false }
    }
}

enum PilaPlanAccordion {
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
