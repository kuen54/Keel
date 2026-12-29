import SwiftUI

struct PilaUsageActions {
    let onToggleDay: ((Int, DailyUsage?) -> Void)?
    let onToggleWorkspace: ((WorkspaceUsage) -> Void)?
    let onCollapseDrillDown: (() -> Void)?
    let onOpenReplay: ((String) -> Void)?
    var onRetry: (() -> Void)?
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
    var showingCachedAfterFailure = false
}

// Keep each router alive for the shell's lifetime. Resolve actions on dispatch
// so an unchanged value snapshot cannot freeze an old binding or callback.
@MainActor final class PilaUsageRouter {
    var actions: PilaUsageActions
    var onSelectScope: (UsagePeriodScope) -> Void
    var onFocus: (ModelFocusTarget?) -> Void
    private weak var escape: PilaEscapeStackBox?

    func bindEscape(_ stack: PilaEscapeStackBox?) {
        if escape !== stack { escape?.remove(id: PilaUsageEscape.modelFocus.rawValue) }
        escape = stack
    }

    func focusModel(_ target: ModelFocusTarget?) {
        onFocus(target)
        escape?.setUsage(.modelFocus, active: target != nil) { [weak self] in self?.onFocus(nil) }
    }

    init(actions: PilaUsageActions, onSelectScope: @escaping (UsagePeriodScope) -> Void,
         onFocus: @escaping (ModelFocusTarget?) -> Void) {
        self.actions = actions
        self.onSelectScope = onSelectScope
        self.onFocus = onFocus
    }
}

extension PilaUsageRenderSnapshot {
    var scope: PilaUsageScope { PilaUsageScope(selectedScope) }
    var activeScope: UsagePeriodScope { scope.selection }
    var periodLabel: String { String(format: "%04d.%02d", year, month) }

    var inspectionKey: String {
        "\(metric)-\(periodLabel)-\(todayKey)-\(selectedScope?.rawValue ?? "locked")-\(context.usageFilter.rawValue)-\(AGYTheme.sourceMask(context.effectiveUsageSources))-\(context.deviceScopeRevision)"
    }

    @MainActor func drillDown(router: PilaUsageRouter) -> PilaDrillDownInput {
        let actions = PilaUsageActions(onToggleDay: nil, onToggleWorkspace: nil,
            onCollapseDrillDown: canCollapseDrillDown ? { router.actions.onCollapseDrillDown?() } : nil,
            onOpenReplay: canOpenReplay ? { router.actions.onOpenReplay?($0) } : nil)
        return PilaDrillDownInput(phase: drillDownPhase, metric: metric, showSourceBadge: showSourceBadge, actions: actions)
    }
}

// MARK: - Narrow focus subscriptions

@MainActor struct PilaUsageFocus {
    let observable: ModelFocusObservable?
    let fallback: ModelFocusTarget?
    let targets: [ModelFocusTarget]
    let router: PilaUsageRouter

    let targetsByID: [String: ModelFocusTarget]

    init(observable: ModelFocusObservable?, fallback: ModelFocusTarget?, targets: [ModelFocusTarget], router: PilaUsageRouter) {
        self.observable = observable
        self.fallback = fallback
        self.targets = targets
        self.router = router
        targetsByID = Dictionary(targets.map { ($0.rowId, $0) }, uniquingKeysWith: { _, last in last })
    }

    var current: ModelFocusTarget? {
        if let observable { return observable.focusedTarget }
        return fallback
    }

    func resolved(_ target: ModelFocusTarget?) -> ModelFocusTarget? {
        target.flatMap { targetsByID[$0.rowId] }
    }
}

struct PilaModelFocusObserver<Content: View>: View {
    let focus: PilaUsageFocus
    @ObservedObject private var observable: ModelFocusObservable
    @Environment(\.telemetryStaticRender) private var staticRender
    @Environment(\.telemetryPanelVisible) private var visible
    @ViewBuilder let content: (ModelFocusTarget?) -> Content

    init(_ focus: PilaUsageFocus, @ViewBuilder content: @escaping (ModelFocusTarget?) -> Content) {
        self.focus = focus
        self.observable = focus.observable ?? .inert
        self.content = content
    }

    var body: some View {
        let target = focus.observable == nil ? focus.fallback : observable.focusedTarget
        content(staticRender ? focus.resolved(observable.staticTarget) : (visible ? focus.resolved(target) : nil))
    }
}
