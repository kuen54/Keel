import Foundation

// MARK: - v2.3.0 Cost / Tokens Inline Drill-Down State Machine

public struct CostDrillDownScope: Equatable, Hashable, Sendable {
    public let tabRawValue, periodRawValue, monthKey: String
    public init(tabRawValue: String = "", periodRawValue: String = "", monthKey: String = "") {
        (self.tabRawValue, self.periodRawValue, self.monthKey) = (tabRawValue, periodRawValue, monthKey)
    }
}

struct PilaDayScope: Equatable, Sendable {
    let range: CostDrillDownScope
    let sources: Set<AgentSource>
    let deviceRevision: UInt64
    let today: String
}

typealias PilaDayInspection = ChartInspectionState<PilaDayScope, String>

extension ChartInspectionState where Scope == PilaDayScope, Target == String {
    mutating func toggleDay(_ key: String) {
        setTarget(target == key ? nil : key)
    }
}

public enum CostDrillDownTarget: Equatable, Hashable, Sendable {
    case day(dateString: String, day: Int, expectedCostUSD: Double)
    case workspace(name: String, expectedCostUSD: Double)

    public var identityKey: String {
        switch self {
        case .day(let dateString, _, _): return "d:\(dateString)"
        case .workspace(let name, _): return "w:\(name)"
        }
    }

    public var expectedCostUSD: Double {
        switch self {
        case .day(_, _, let cost), .workspace(_, let cost):
            return CoreKit.nonNeg(cost)
        }
    }

    public var dayNumber: Int? {
        if case .day(_, let day, _) = self { return day }
        return nil
    }

    public var dateString: String? {
        if case .day(let dateString, _, _) = self { return dateString }
        return nil
    }

    public var workspaceName: String? {
        if case .workspace(let name, _) = self { return name }
        return nil
    }

    fileprivate var normalized: CostDrillDownTarget? {
        switch self {
        case .day(let dateString, let day, let cost):
            guard let clean = CoreKit.nonEmpty(dateString) else { return nil }
            return .day(dateString: clean, day: day, expectedCostUSD: CoreKit.nonNeg(cost))
        case .workspace(let name, let cost):
            guard let clean = CoreKit.nonEmpty(name) else { return nil }
            return .workspace(name: clean, expectedCostUSD: CoreKit.nonNeg(cost))
        }
    }
}

public enum CostDrillDownPhase: Equatable, Sendable {
    case collapsed
    case loading(target: CostDrillDownTarget, generation: Int)
    case loaded(target: CostDrillDownTarget, sessions: [SessionSummaryDigest])
    case prunedArchiveOnly(target: CostDrillDownTarget)
    case empty(target: CostDrillDownTarget)

    public var activeTarget: CostDrillDownTarget? {
        switch self {
        case .collapsed: return nil
        case .loading(let target, _),
             .loaded(let target, _),
             .prunedArchiveOnly(let target),
             .empty(let target):
            return target
        }
    }

    public var isExpanded: Bool {
        if case .collapsed = self { return false }
        return true
    }

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    public var sessions: [SessionSummaryDigest] {
        if case .loaded(_, let sessions) = self { return sessions }
        return []
    }

    public var activeDay: Int? { activeTarget?.dayNumber }
    public var activeWorkspaceName: String? { activeTarget?.workspaceName }
}

public struct CostDrillDownState: Equatable, Sendable {
    public private(set) var scope: CostDrillDownScope
    public private(set) var phase: CostDrillDownPhase
    public private(set) var generation: Int

    public init(scope: CostDrillDownScope = CostDrillDownScope(), phase: CostDrillDownPhase = .collapsed, generation: Int = 0) {
        self.scope = scope
        self.phase = phase
        self.generation = max(0, generation)
    }

    public var isExpanded: Bool { phase.isExpanded }

    fileprivate mutating func beginLoading(_ target: CostDrillDownTarget) -> Int {
        generation += 1
        phase = .loading(target: target, generation: generation)
        return generation
    }

    fileprivate mutating func setResolvedPhase(_ nextPhase: CostDrillDownPhase) {
        phase = nextPhase
    }

    fileprivate mutating func collapseAndCancelIfLoading() {
        if case .loading = phase { generation += 1 }
        phase = .collapsed
    }

    fileprivate mutating func updateScopeAndCollapse(_ nextScope: CostDrillDownScope) {
        scope = nextScope
        collapseAndCancelIfLoading()
    }
}

public enum CostDrillDownEvent: Equatable, Sendable {
    case toggle(CostDrillDownTarget)
    case resultsLoaded(generation: Int, targetKey: String, sessions: [SessionSummaryDigest])
    case activateSession(id: String, isPlayable: Bool)
    case collapse
    case syncScope(CostDrillDownScope)
}

public enum CostDrillDownEffect: Equatable, Sendable {
    case fetchSessions(target: CostDrillDownTarget, generation: Int)
    case openReplay(missionId: String)
}

public enum CostDrillDownMachine {
    public static let maxSessions = 5

    @discardableResult
    public static func reduce(_ state: inout CostDrillDownState, event: CostDrillDownEvent) -> [CostDrillDownEffect] {
        switch event {
        case .toggle(let rawTarget):
            guard let normalized = rawTarget.normalized else { return [] }
            if state.phase.activeTarget?.identityKey == normalized.identityKey {
                state.collapseAndCancelIfLoading()
                return []
            }
            let gen = state.beginLoading(normalized)
            return [.fetchSessions(target: normalized, generation: gen)]

        case .resultsLoaded(let gen, let targetKey, let sessions):
            guard case .loading(let activeTarget, let activeGen) = state.phase,
                  gen == activeGen,
                  gen == state.generation,
                  targetKey == activeTarget.identityKey else {
                return []
            }
            if !sessions.isEmpty {
                state.setResolvedPhase(.loaded(target: activeTarget, sessions: Array(sessions.prefix(maxSessions))))
            } else if activeTarget.expectedCostUSD > 0.0001 {
                state.setResolvedPhase(.prunedArchiveOnly(target: activeTarget))
            } else {
                state.setResolvedPhase(.empty(target: activeTarget))
            }
            return []

        case .activateSession(let id, let isPlayable):
            guard isPlayable, let trimmed = CoreKit.nonEmpty(id) else { return [] }
            state.collapseAndCancelIfLoading()
            return [.openReplay(missionId: trimmed)]

        case .collapse:
            guard state.isExpanded else { return [] }
            state.collapseAndCancelIfLoading()
            return []

        case .syncScope(let nextScope):
            guard nextScope != state.scope else { return [] }
            state.updateScopeAndCollapse(nextScope)
            return []
        }
    }
}
