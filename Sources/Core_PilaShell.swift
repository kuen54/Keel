import Foundation

public enum PilaOrbPriority: Int, Hashable, Sendable { case p1 = 1, p2, p3, p4 }
public enum PilaOrbSemantic: String, Hashable, Sendable { case coral, rose, blue, indigo, mint }

public enum PilaOrbRole: String, Codable, Hashable, Sendable {
    case lamp, focalLamp, inline, micro

    private var metrics: (outer: Double, layout: Double, core: Double, visible: ClosedRange<Double>) {
        switch self {
        case .lamp: (42, 22, 10.1, 25...34)
        case .focalLamp: (32, 16, 7, 18...26)
        case .inline: (22, 14, 5.9, 13...19)
        case .micro: (12, 8, 3.5, 7...11)
        }
    }

    public var outerDiameter: Double { metrics.outer }
    public var layoutSize: Double { metrics.layout }
    public var coreDiameter: Double { metrics.core }
    public var visibleDiameterRange: ClosedRange<Double> { metrics.visible }
    public var isLamp: Bool { self == .lamp || self == .focalLamp }
}

/// The ID denotes one rendering location. dedupKey identifies the same event
/// across locations, e.g. a row, its preview and the Live tab.
public struct PilaOrbCandidate: Hashable, Identifiable, Sendable {
    public let id: String
    public let role: PilaOrbRole
    public let cardId: String
    public let priority: PilaOrbPriority
    public let semantic: PilaOrbSemantic
    public let faceId: String
    public let dedupKey: String?
    public let specificity, rank: Int

    public init(id: String, role: PilaOrbRole = .lamp, priority: PilaOrbPriority, semantic: PilaOrbSemantic,
                faceId: String, cardId: String? = nil, dedupKey: String? = nil, specificity: Int = 0, rank: Int = 0) {
        self.id = id
        self.role = role
        self.cardId = cardId ?? faceId
        self.priority = priority
        self.semantic = semantic
        self.faceId = faceId
        self.dedupKey = dedupKey
        self.specificity = specificity
        self.rank = rank
    }
}

public enum PilaOrbBudget {
    /// A higher rank wins within one priority. Never let view traversal
    /// order break ties, or let a suppressed row fall back to the tab.
    public static func grants(for candidates: [PilaOrbCandidate], limit: Int = 4) -> Set<String> {
        guard limit > 0 else { return [] }
        let ordered = candidates.sorted { a, b in
            if a.priority != b.priority { return a.priority.rawValue < b.priority.rawValue }
            if a.rank != b.rank { return a.rank > b.rank }
            if a.specificity != b.specificity { return a.specificity > b.specificity }
            if a.id != b.id { return a.id < b.id }
            if a.faceId != b.faceId { return a.faceId < b.faceId }
            if a.cardId != b.cardId { return a.cardId < b.cardId }
            if a.role != b.role { return a.role.rawValue < b.role.rawValue }
            if a.semantic != b.semantic { return a.semantic.rawValue < b.semantic.rawValue }
            if a.dedupKey == nil { return b.dedupKey != nil }
            return (a.dedupKey ?? "") < (b.dedupKey ?? "")
        }
        var winners = [String: PilaOrbCandidate]()
        for candidate in ordered {
            guard let key = candidate.dedupKey else { continue }
            if let previous = winners[key], previous.specificity >= candidate.specificity { continue }
            winners[key] = candidate
        }
        var ids = Set<String>(), faces = Set<String>()
        var lampCards = Set<String>(), hues = Set<PilaOrbSemantic>()
        var granted = Set<PilaOrbPriority>()
        for candidate in ordered {
            if let key = candidate.dedupKey, winners[key] != candidate { continue }
            if faces.contains(candidate.faceId) || ids.contains(candidate.id) { continue }
            // G1 allows one alert. II-9 allows only one breathing focus.
            if (candidate.priority == .p1 || candidate.priority == .p2),
               granted.contains(candidate.priority) { continue }
            if candidate.role.isLamp && lampCards.contains(candidate.cardId) { continue }
            if hues.count == 3 && !hues.contains(candidate.semantic) { continue }
            if candidate.role.isLamp { lampCards.insert(candidate.cardId) }
            hues.insert(candidate.semantic)
            ids.insert(candidate.id)
            faces.insert(candidate.faceId)
            granted.insert(candidate.priority)
            if ids.count == min(limit, 4) { break }
        }
        return ids
    }
}

enum PilaUsageEscape: String, CaseIterable, Sendable {
    case pinnedDay = "usage.pinnedDay"
    case modelFocus = "usage.modelFocus"
    case drillDown = "usage.drillDown"

    var priority: Int {
        switch self {
        case .pinnedDay: 0
        case .modelFocus: 1
        case .drillDown: 2
        }
    }
}

/// Pure ownership/order state. The app's box stores closures by entry ID and
/// removes the top entry before invoking its callback (which may push again).
public struct PilaEscapeStack: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let id, ownerTrack: String
    }

    public private(set) var entries: [Entry] = []
    public var top: Entry? { entries.last }

    public init() {}

    public mutating func push(id: String, ownerTrack: String = "") {
        remove(id: id)
        let entry = Entry(id: id, ownerTrack: ownerTrack)
        // Usage layers coexist. Rebinding a model or pin must never move it above a drawer.
        if let layer = PilaUsageEscape(rawValue: id), let index = entries.firstIndex(where: {
            (PilaUsageEscape(rawValue: $0.id)?.priority ?? -1) > layer.priority
        }) {
            entries.insert(entry, at: index)
        } else {
            entries.append(entry)
        }
    }

    public mutating func remove(id: String) {
        entries.removeAll { $0.id == id }
    }

    @discardableResult
    public mutating func dismissTop() -> Bool {
        entries.popLast() != nil
    }
}
