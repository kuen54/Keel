import SwiftUI

extension PilaRenderHarness {
    enum UsageFixture { case cost, loading, tokens, emptyAndDrillDown }

    mutating func renderPilaUsage(_ scene: UsageFixture) {
        switch scene {
        case .cost:
            let cost = fixture(.cost, fiveWorkspaces: true)
            capture("cost", cost)
            let top = cost.month!.models.max { $0.cost < $1.cost }!
            capture("cost-focused", cost, focus: ModelFocusObservable(staticTarget: .single(top.id)))

        case .loading:
            let loading = fixture(.cost)
            loading.currentMonthLoadPhase = .loading(cached: nil)
            loading.isLoading = true
            capture("loading", loading)

        case .tokens:
            let tokens = fixture(.tokens)
            precondition(tokens.month!.cacheCliffs == 9 && tokens.dailyBreakdown!.filter { $0.cacheCliffs > 0 }.count == 5)
            let matrix = PilaTokenMatrixLayout.build(models: tokens.month!.models)
            precondition(matrix.rows.count == 6 && PanelHeightKey.make(store: tokens).tokenModelRows == 6)
            capture("tokens", tokens)
            capture("tokens-focused", tokens, focus: ModelFocusObservable(staticTarget: matrix.rows[0].focusTarget))
            let narrow = makeStore(tab: .tokens, notch: notch, preset: .google, visualMode: .pila,
                                   usageSources: [.codex, .claudeCode])
            precondition(PanelHeightKey.make(store: narrow).tokenModelRows == 3)

        case .emptyAndDrillDown:
            let empty = fixture(.cost)
            empty.currentMonthLoadPhase = .empty
            capture("empty", empty)

            // Use a two-source month with three models and three workspaces for the open drawer.
            let drill = makeStore(tab: .cost, notch: notch, preset: .google, visualMode: .pila, codexWorkspace: "mia",
                                  usageSources: [.codex, .claudeCode])
            let workspace = drill.month!.workspaces.first { $0.name == "Keel" }!
            let target = CostDrillDownTarget.workspace(name: workspace.name, expectedCostUSD: workspace.cost)
            let sessions = [
                SessionSummaryDigest(id: "s1", title: "Keel usage audit", workspaceLabel: workspace.name,
                                     topology: .solo, dominantModel: .other, durationSec: 940, costUSD: 64.20,
                                     totalTokens: 4_200_000, isPlayable: true, source: .codex),
            ]
            drill.costDrillDown = CostDrillDownState(phase: .loaded(target: target, sessions: sessions), generation: 1)
            capture("drilldown", drill)
        }
    }
}
