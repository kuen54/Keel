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

struct PilaPlanSourceInput {
    let source: AgentSource
    let now: Date
    let phase: QuotaPhase<OAuthUsage>
    let summary: PlanSourceSummary
    let isOverflowExpanded: Bool
    let isAlternateCoolCard, isAuthDisclosureExpanded, compact: Bool
    let topologyDriver: ActiveTopologyDriver
    let actions: PilaPlanSourceActions
}
