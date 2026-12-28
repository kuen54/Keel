import SwiftUI

extension PilaRenderHarness {
    enum UsageFixture { case cost, loading, tokens, emptyAndDrillDown }

    mutating func renderPilaUsage(_ scene: UsageFixture) {
        switch scene {
        case .cost:
            // The six-model/five-workspace stress case scrolls in the live panel.
            // Capture its entire scroll content separately and use a naturally
            // shorter two-source data set for the complete chrome specimens.
            captureCostScrollContent(fixture(.cost, fiveWorkspaces: true))
            let cost = compactCost()
            capture("cost-with-live-alert", cost)
            captureUsage("cost", cost, localized: true)
            capture("cost-hover", cost, hover: .day("2026-12-11"))
            let top = cost.month!.models.max { $0.cost < $1.cost }!
            captureUsage("cost-focused", cost, focus: ModelFocusObservable(staticTarget: .single(top.id)))

            for scope in [UsagePeriodScope.today, .week] {
                let scoped = compactCost(today: scope == .today)
                scoped.selectedPeriodScope = scope
                captureUsage("cost-" + scope.rawValue, scoped)
            }
            captureUsage("cost-feb28", calendarFixture(month: 2))
            captureUsage("cost-historical", calendarFixture(month: 11))
            captureUsage("cost-zero", calendarFixture(zero: true))
            captureUsage("cost-tiny", calendarFixture(tiny: true))
            captureUsage("cost-peak-near-today", calendarFixture(peak: 15))
            let partial = compactCost()
            let split = partial.activeUsageAttribution(for: .month, isCurrentMonth: true)
            let truncated = UsageSourceBreakdown(requestedSources: split.requestedSources, entries: split.entries,
                totalCostUSD: split.totalCostUSD, totalTokens: split.totalTokens, modelSourcesById: split.modelSourcesById,
                dailyModelSources: split.dailyModelSources, workspaceKnownSourcesByName: split.workspaceKnownSourcesByName,
                workspaceAttributionIsTop5Truncated: true, partialSources: [.codex])
            partial.setPreviewMultiSource(state: partial.dataSources, currentAttributions: [.month: truncated])
            captureUsage("cost-partial-trunc", partial, localized: true)

        case .loading:
            let loading = fixture(.cost)
            loading.currentMonthLoadPhase = .loading(cached: nil)
            loading.isLoading = true
            captureUsage("loading", loading)

        case .tokens:
            let tokens = fixture(.tokens)
            precondition(tokens.month!.cacheCliffs == 9 && tokens.dailyBreakdown!.filter { $0.cacheCliffs > 0 }.count == 5)
            let matrix = PilaTokenMatrixLayout.build(models: tokens.month!.models)
            precondition(matrix.rows.count == 6 && PanelHeightKey.make(store: tokens).tokenModelRows == 6)
            capture("tokens-with-live-alert", tokens)
            captureUsage("tokens", tokens, localized: true)
            capture("tokens-hover", tokens, hover: .day("2026-12-11"))
            captureUsage("tokens-focused", tokens, focus: ModelFocusObservable(staticTarget: matrix.rows[0].focusTarget))

            captureUsage("tokens-tiny", calendarFixture(tab: .tokens, tiny: true))
            captureUsage("tokens-zero", calendarFixture(tab: .tokens, zero: true))
            let narrow = makeStore(tab: .tokens, notch: notch, preset: .google, visualMode: .pila,
                                   usageSources: [.codex, .claudeCode])
            precondition(PanelHeightKey.make(store: narrow).tokenModelRows == 3)

        case .emptyAndDrillDown:
            let empty = fixture(.cost)
            empty.currentMonthLoadPhase = .empty
            captureUsage("empty", empty)

            let tokens = fixture(.tokens)
            tokens.currentMonthLoadPhase = .empty
            captureUsage("tokens-empty", tokens)
            tokens.currentMonthLoadPhase = .loading(cached: nil)
            captureUsage("tokens-loading", tokens)
            tokens.currentMonthLoadPhase = .failed(.scriptFailed, cached: nil)
            captureUsage("tokens-error", tokens)

            let failed = fixture(.cost)
            let unidentified = failed.effectiveCurrentMonthPhase.value
            failed.currentMonthLoadPhase = .failed(.scriptFailed, cached: nil)
            captureUsage("cost-failed", failed)
            // An unverified preview cache must not replace the failure state.
            failed.currentMonthLoadPhase = .failed(.scriptFailed, cached: unidentified)
            captureUsage("cost-failed-stale-identity", failed)
            for missing in [false, true] {
                let single = calendarFixture(zero: true)
                let period = single.month!
                let breakdown = ExternalParsersLogic.combineAttributedPeriodUsages([
                    .init(source: .antigravity, period: period, isAvailable: !missing)
                ]).breakdown
                single.setPreviewMultiSource(state: single.dataSources, currentAttributions: [.month: breakdown])
                single.currentMonthLoadPhase = .empty
                captureUsage(missing ? "cost-warning" : "cost-empty-local", single)
            }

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
            captureUsage("drilldown", drill)
            let agy = SessionSummaryDigest(id: "test", title: "Workspace summaries for an extended session with a long title",
                topology: .subagentTree, dominantModel: .carbon, durationSec: 12345, costUSD: 10.15,
                totalTokens: 95_000, isPlayable: false)
            let targetDay = CostDrillDownTarget.day(dateString: "2026-12-16", day: 16, expectedCostUSD: costForDay(drill))
            for (name, phase) in [("loading", CostDrillDownPhase.loading(target: targetDay, generation: 1)),
                                  ("pruned", .prunedArchiveOnly(target: targetDay)),
                                  ("empty", .empty(target: targetDay))] {
                drill.costDrillDown = CostDrillDownState(phase: phase, generation: 1)
                captureUsage("drilldown-" + name, drill)
            }
            for tab in [DisplayTab.cost, .tokens] {
                let pinned = fixture(tab)
                let day = CostDrillDownTarget.day(dateString: "2026-12-16", day: 16, expectedCostUSD: costForDay(pinned))
                pinned.costDrillDown = CostDrillDownState(phase: .loaded(target: day, sessions: [agy]), generation: 1)
                captureUsage(tab == .cost ? "cost-pinned" : "tokens-pinned", pinned)
                if tab == .tokens {
                    let matrix = PilaTokenMatrixLayout.build(models: pinned.month!.models)
                    captureUsage("tokens-pinned-focused", pinned, focus: ModelFocusObservable(staticTarget: matrix.rows[0].focusTarget))
                }
            }
        }
    }

    private func compactCost(today: Bool = false) -> UsageStore {
        makeStore(tab: .cost, notch: notch, preset: .google, visualMode: .pila,
                  codexWorkspace: "mia", usageSources: today ? [.codex] : [.codex, .claudeCode])
    }

    private func costForDay(_ store: UsageStore) -> Double {
        store.dailyBreakdown!.first { $0.day == 16 }!.cost
    }

    // Usage fixtures have no live sessions. Publish through the same callback
    // as populateSessions so the shell has neither relay edges nor live alerts.
    private mutating func captureUsage(_ name: String, _ store: UsageStore, focus: ModelFocusObservable? = nil,
                                       localized: Bool = false) {
        let sessions = store.sessionStore
        guard let monitor = Mirror(reflecting: sessions).children.compactMap({ $0.value as? SessionMonitor }).first,
              let publish = Mirror(reflecting: monitor).descendant("onChange") as? (SessionScan) -> Void else {
            fatalError("SessionMonitor preview callback unavailable")
        }
        var scan = SessionScan.empty
        scan.sourceAuthEpoch = sessions.liveSnapshot.sourceAuthEpoch
        scan.enabledSources = store.dataSources.enabledSources
        publish(scan)
        precondition(sessions.filteredLiveCount == 0)
        if localized { captureLocalized(name, store) }
        else { capture(name, store, focus: focus) }
    }

    private func calendarFixture(tab: DisplayTab = .cost, month: Int = 12, zero: Bool = false,
                                 tiny: Bool = false, peak: Int = 11) -> UsageStore {
        let store = fixture(tab)
        let days = AppDate.daysInMonth(year: 2026, month: month)!
        let daily = (1...(month == 12 ? 16 : days)).map { day -> DailyUsage in
            let count = zero ? 0 : tiny && day == 1 ? 1 : day == peak ? 1_000_000 : 10_000 * (1 + day % 9)
            let cost = Double(count) / 10_000
            let models = zero ? [] : [m("carbon", "Gemini 3.1 Pro", cost, 123, count, 0, 0)]
            return DailyUsage(dateString: AppDate.formatDayKey(year: 2026, month: month, day: day),
                              day: day, cost: cost, totalTokens: count, models: models)
        }
        let usage = ExternalParsersLogic.periodUsageFromDailyPreservingWorkspaces(daily)
        let split = ExternalParsersLogic.combineAttributedPeriodUsages([
            .init(source: .antigravity, period: usage, isAvailable: true)
        ]).breakdown
        store.viewingMonth = month
        store.month = usage
        store.dailyBreakdown = daily
        store.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]),
            currentAttributions: [.month: split], historicalAttribution: split, currentDailyModelSources: [:])
        if store.isCurrentMonth {
            let today = ExternalParsersLogic.periodUsageFromDailyPreservingWorkspaces(Array(daily.suffix(1)))
            let week = ExternalParsersLogic.periodUsageFromDailyPreservingWorkspaces(Array(daily.suffix(3)))
            store.currentMonthLoadPhase = .loaded(.init(today: today, week: week, month: usage, dailyBreakdown: daily, time: nil))
        } else {
            store.historicalMonthLoadPhase = .loaded(.init(month: usage, dailyBreakdown: daily, time: nil))
        }
        return store
    }
}
