import SwiftUI

struct PilaUsageActions {
    let onToggleDay: ((Int, DailyUsage?) -> Void)?
    let onToggleWorkspace: ((WorkspaceUsage) -> Void)?
    let onCollapseDrillDown: (() -> Void)?
    let onOpenReplay: ((String) -> Void)?
}

struct PilaDrillDownInput {
    let phase: CostDrillDownPhase
    let metric: DisplayTab
    let showSourceBadge: Bool
    let actions: PilaUsageActions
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
