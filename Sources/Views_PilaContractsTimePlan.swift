import SwiftUI

struct PilaTimeActions {
    let onSelectRange: (TimeRange) -> Void
    let onRetry: () -> Void
    let onSelectDay: (PilaTimeSelection) -> Void
    let onClearDay: () -> Void
}

struct PilaPlanSourceActions {
    let onRetry: () -> Void
    let onToggleOverflow: () -> Void
    let onToggleAuthDisclosure: () -> Void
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
    let isLoading, loadFailed: Bool
}

struct PilaPlanSourceRenderSnapshot: Equatable {
    let context: PilaRenderContext
    let source: AgentSource
    let phase: QuotaPhase<OAuthUsage>
    let summary: PlanSourceSummary
    let isOverflowExpanded, isSingleSource: Bool
    let isAuthDisclosureExpanded: Bool
    let topologyDriver: ActiveTopologyDriver
}

@MainActor final class PilaTimeRouter {
    var actions: PilaTimeActions
    var onSelectMonth: (Int) -> Void

    init(actions: PilaTimeActions, onSelectMonth: @escaping (Int) -> Void) {
        self.actions = actions
        self.onSelectMonth = onSelectMonth
    }
}

@MainActor final class PilaPlanSourceRouter {
    var actions: PilaPlanSourceActions
    init(actions: PilaPlanSourceActions) { self.actions = actions }
}
