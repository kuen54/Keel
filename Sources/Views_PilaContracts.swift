import SwiftUI

// The shared shells own state machines, source attribution, routing and clocks.
// These values are the complete inputs at the page boundary.

struct PilaUsageActions {
    let onToggleDay: ((Int, DailyUsage?) -> Void)?
    let onToggleWorkspace: ((WorkspaceUsage) -> Void)?
    let onCollapseDrillDown: (() -> Void)?
    let onOpenReplay: ((String) -> Void)?
}

struct PilaUsageInput {
    let usage: PeriodUsage
    let bundle: CurrentMonthBundle?
    let daily: [DailyUsage]?
    let selectedScope: Binding<UsagePeriodScope>?
    let year, month: Int
    let todayKey: String
    let effectiveUsageSources: Set<AgentSource>
    let usageFilter: UsageSourceFilter
    let deviceScopeRevision: UInt64
    let sourceBreakdown: UsageSourceBreakdown?
    let splitSummary: UsageSourceSplitSummary?
    let dailyModelSources: [String: [String: Set<AgentSource>]]
    let gitOutcomes: [String: WorkspaceGitOutcome]
    let drillDownPhase: CostDrillDownPhase
    let focusedModelId: Binding<String?>
    let focusObservable: ModelFocusObservable?
    let showSourceBadge: Bool
    let actions: PilaUsageActions
}

// Cost and Tokens share the same period, source and focus contract.
typealias PilaCostInput = PilaUsageInput
typealias PilaTokensInput = PilaUsageInput

struct PilaDrillDownInput {
    let phase: CostDrillDownPhase
    let metric: DisplayTab
    let showSourceBadge: Bool
    let actions: PilaUsageActions
}

struct PilaTimeActions {
    let onSelectRange: (TimeRange) -> Void
    let onDecrementRange: () -> Void
    let onIncrementRange: () -> Void
    let onRetry: () -> Void
    let onSelectDay: (PilaTimeSelection) -> Void
}

struct PilaTimeInput {
    let timeRange: TimeRange
    let viewingYear, viewingMonth: Int
    let todayKey: String
    let timeData, yearData: TimeData?
    let selection: PilaTimeSelection?
    let weekChartData: WeekTimeChartData?
    let canDecrementRange, canIncrementRange: Bool
    let isLoading, loadFailed: Bool
    let effectiveUsageSources: Set<AgentSource>
    let actions: PilaTimeActions
}

struct PilaLiveDeckActions {
    let onSelectFilter: (SessionStatusFilter) -> Void
    let onSelectDeckMode: (SessionDeckMode) -> Void
    let onSelectRow: (LiveRowKey) -> Void
    let onActivateRoot: (SessionKey) -> Void
    let onActivateDelegation: (DelegationActionFingerprint) -> Void
    let onRevealDelegation: (DelegationKey, SessionKey?) -> Void
    let onToggleDetail: (DelegationKey) -> Void
    let onToggleOrphanDetail: (SessionKey) -> Void
    let onExpandMore: (SessionKey) -> Void
    let onCollapseMore: (SessionKey) -> Void
    let onCopyCompact: (SessionKey) -> Void
    // Preserve the rendered target for verification by the shell, including orphan replay.
    let onOpenReplay: (LiveRowKey, DelegationActionFingerprint?) -> Void
    let onOpenDelegationAction: (DelegationActionFingerprint, DelegationRowAction) -> Void
    let onHoverRow: (LiveRowKey?) -> Void
}

struct PilaLiveDeckInput {
    let pathInput: PilaLivePathInput
    let snapshot: LiveSessionSnapshot
    let filter: SessionStatusFilter
    let deckMode: SessionDeckMode
    let expandedDetailKey: DelegationKey?
    let expandedOrphanKey: SessionKey?
    let showSourceBadges, codexHandlerAvailable: Bool
    let hoverBox: SessionHoverBox?
    let copyFeedbackBox: LiveCopyFeedbackBox?
    let actions: PilaLiveDeckActions
}

struct PilaPlanSourceActions {
    let onRetry: () -> Void
    let onToggleOverflow: () -> Void
    let onToggleAuthDisclosure: () -> Void
}

// MARK: - Value snapshots and shell-owned routes

/// Revisions identify the data and action epoch rendered on screen. Hover and
/// countdown ticks are deliberately local to the components that display them.
struct PilaRenderContext: Equatable {
    let revision: UInt64
    let effectiveUsageSources: Set<AgentSource>
    let usageFilter: UsageSourceFilter
    let deviceScopeRevision: UInt64
    let theme: AGYTheme.CacheKey
    let language: AppLanguage
}

struct PilaUsageRenderSnapshot: Equatable {
    let context: PilaRenderContext
    let metric: DisplayTab
    let usage: PeriodUsage
    let bundle: CurrentMonthBundle?
    let daily: [DailyUsage]?
    let selectedScope: UsagePeriodScope?
    let year, month: Int
    let todayKey: String
    let sourceBreakdown: UsageSourceBreakdown?
    let splitSummary: UsageSourceSplitSummary?
    let dailyModelSources: [String: [String: Set<AgentSource>]]
    let gitOutcomes: [String: WorkspaceGitOutcome]
    let drillDownPhase: CostDrillDownPhase
    let focusedModel: ModelFocusTarget?
    let showSourceBadge: Bool
    let canToggleDay, canToggleWorkspace, canCollapseDrillDown, canOpenReplay: Bool
}

struct PilaTimeRenderSnapshot: Equatable {
    let context: PilaRenderContext
    let timeRange: TimeRange
    let viewingYear, viewingMonth: Int
    let todayKey: String
    let timeData: TimeData?
    let weekChartData: WeekTimeChartData?
    let weekGrid: PilaTimeWeekGridLayout?
    let monthGrid: PilaTimeMonthGridLayout?
    let yearSecondsByDay: [String: Int]?
    let yearGrid: PilaTimeYearGridLayout?
    let selection: PilaTimeSelection?
    let canDecrementRange, canIncrementRange: Bool
    let isLoading, loadFailed: Bool
}

struct PilaLiveRenderSnapshot: Equatable {
    let context: PilaRenderContext
    let projection: LiveProjection
    let topology: PilaTopologyStripLayout
    let titlesByKey, instructionsByKey: [SessionKey: String]
    let contextSnapshotsByKey: [SessionKey: SessionContextSnapshot]
    let sourceAuthEpoch: UInt64
    let selectedRowKey: LiveRowKey?
    let expandedParentKeys: Set<SessionKey>
    let filter: SessionStatusFilter
    let deckMode: SessionDeckMode
    let expandedDetailKey: DelegationKey?
    let expandedOrphanKey: SessionKey?
    let showSourceBadges, codexAvailable: Bool

    func fingerprint(for item: DelegationItem, copyAction: LiveCopyAction? = nil) -> DelegationActionFingerprint {
        let command = copyAction.flatMap { SessionLogic.resolvedCopyCommand(for: item, action: $0) }
        return .init(item: item, expectedCommand: command, sourceAuthEpoch: sourceAuthEpoch)
    }
}

struct PilaPlanSourceRenderSnapshot: Equatable {
    let context: PilaRenderContext
    let source: AgentSource
    let phase: QuotaPhase<OAuthUsage>
    let summary: PlanSourceSummary
    let isOverflowExpanded, isSingleSource: Bool
    let isAlternateCoolCard, isAuthDisclosureExpanded, compact: Bool
    let topologyDriver: ActiveTopologyDriver
    let urgentFocusWindowId: String?

    init(context: PilaRenderContext, source: AgentSource, phase: QuotaPhase<OAuthUsage>,
         summary: PlanSourceSummary, isOverflowExpanded: Bool, isSingleSource: Bool,
         isAlternateCoolCard: Bool, isAuthDisclosureExpanded: Bool, compact: Bool,
         topologyDriver: ActiveTopologyDriver, urgentFocusWindowId: String? = nil) {
        self.context = context
        self.source = source
        self.phase = phase
        self.summary = summary
        self.isOverflowExpanded = isOverflowExpanded
        self.isSingleSource = isSingleSource
        self.isAlternateCoolCard = isAlternateCoolCard
        self.isAuthDisclosureExpanded = isAuthDisclosureExpanded
        self.compact = compact
        self.topologyDriver = topologyDriver
        self.urgentFocusWindowId = urgentFocusWindowId
    }
}

// Keep each router alive for the shell's lifetime. Resolve actions on dispatch
// so an unchanged value snapshot cannot freeze an old binding or callback.
@MainActor final class PilaUsageRouter {
    var actions: PilaUsageActions
    var onSelectScope: (UsagePeriodScope) -> Void
    var onFocus: (ModelFocusTarget?) -> Void

    init(actions: PilaUsageActions, onSelectScope: @escaping (UsagePeriodScope) -> Void,
         onFocus: @escaping (ModelFocusTarget?) -> Void) {
        self.actions = actions
        self.onSelectScope = onSelectScope
        self.onFocus = onFocus
    }
}

@MainActor final class PilaTimeRouter {
    var actions: PilaTimeActions
    var onSelectMonth: (Int) -> Void

    init(actions: PilaTimeActions, onSelectMonth: @escaping (Int) -> Void) {
        self.actions = actions
        self.onSelectMonth = onSelectMonth
    }
}

@MainActor final class PilaLiveRouter {
    var actions: PilaLiveDeckActions
    init(actions: PilaLiveDeckActions) { self.actions = actions }
}

@MainActor final class PilaPlanSourceRouter {
    var actions: PilaPlanSourceActions
    init(actions: PilaPlanSourceActions) { self.actions = actions }
}

@MainActor final class PilaLiveTPSChannel: ObservableObject {
    struct ScopeKey: Hashable, Sendable {
        var sources: Set<AgentSource> = []
        var filter: SessionStatusFilter = .all
        var sourceAuthEpoch: UInt64 = 0
        var isFilteredScope = false
    }

    @Published private(set) var snapshot: LiveTPSSnapshot
    private(set) var isFilteredScope: Bool
    private var history = PilaSparklineHistory<ScopeKey>()

    init(snapshot: LiveTPSSnapshot = .idle, isFilteredScope: Bool = false) {
        self.snapshot = snapshot
        self.isFilteredScope = isFilteredScope
        _ = history.update(snapshot.sparkline, isWorking: snapshot.isWorking,
                           scopeKey: ScopeKey(isFilteredScope: isFilteredScope))
    }

    func update(_ next: LiveTPSSnapshot, isFilteredScope: Bool) {
        update(next, scopeKey: ScopeKey(isFilteredScope: isFilteredScope))
    }

    func update(_ next: LiveTPSSnapshot, scopeKey: ScopeKey) {
        let curve = history.update(next.sparkline, isWorking: next.isWorking, scopeKey: scopeKey)
        let display = next == .idle && !curve.isEmpty
            ? LiveTPSSnapshot(currentTPS: 0, peakTPS: 0, perSessionTPS: [:], sparkline: curve, isWorking: false)
            : next
        guard snapshot != display || isFilteredScope != scopeKey.isFilteredScope else { return }
        // A scope-only change still needs to refresh the strip. Publish once.
        isFilteredScope = scopeKey.isFilteredScope
        snapshot = display
    }
}
