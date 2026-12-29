import SwiftUI

// Gallery-only identified result. The ordinary preview store deliberately
// has no identity and must continue to reject unverified cached failures.
private final class CachedUsageFixture: UsageStore {
    var cachedResult: IdentifiedCurrentMonthResult?
    override var currentMonthResult: IdentifiedCurrentMonthResult? { cachedResult }
}

private struct UsageMetadata: Decodable {
    let faces: [PilaFaceRegistry.Record]
    let orbs: [PilaOrbRegistry.Record]
    let accents: [PilaAccentRegistry.Record]

    func face(_ id: String) -> PilaFaceRegistry.Record {
        guard let face = faces.first(where: { $0.id == id }) else { preconditionFailure("Missing \(id)") }
        return face
    }

    func checkLamp(_ id: String, semantic: String) {
        let lamp = orbs.filter { $0.role.isLamp }
        precondition(lamp.count == 1 && lamp[0].role == .lamp && lamp[0].faceId == id &&
                     lamp[0].id == id && lamp[0].semantic == semantic, "Wrong lamp on \(id)")
        let frame = face(id).frame
        precondition(lamp[0].outerFrame.midY - frame.minY >= 32 - 1e-6 && frame.maxX - lamp[0].outerFrame.midX >= 33 - 1e-6)
    }

    func checkMatrix(_ cell: PilaTokenMatrixCell) {
        precondition(accents.count == 1 && accents[0].faceId == "tokens.matrix" && accents[0].semantic == "mint")
        let dot = accents[0]
        precondition(dot.id == "tokens.matrix.\(cell.rowIndex).\(cell.colIndex)")
        precondition(abs(dot.rect.width - 16 * cell.radiusNorm) < 1e-6 && abs(dot.rect.height - 16 * cell.radiusNorm) < 1e-6)
        precondition(face("tokens.matrix").frame.contains(dot.rect))
    }
}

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
            capture("cost-live-alert", cost)
            checkUsage("cost-live-alert") { meta in
                precondition(Set(meta.orbs.map(\.id)) == ["shell.live", "cost.hero"])
            }
            captureUsage("cost", cost, localized: true)
            for language in AppLanguage.allCases {
                checkUsage("cost", language: language) { meta in
                    meta.checkLamp("cost.hero", semantic: "indigo")
                    precondition(meta.accents.count == 1 && meta.accents[0].faceId == "cost.daily")
                    precondition(meta.accents[0].semantic == "indigo" && abs(meta.accents[0].rect.height - 56) < 1e-6)
                }
            }
            capture("cost-hover", cost, hover: .day("2026-12-11"))
            let top = cost.month!.models.max { $0.cost < $1.cost }!
            captureUsage("cost-focused", cost, focus: ModelFocusObservable(staticTarget: .single(top.id)))

            checkUsage("cost-focused") { meta in
                precondition(meta.accents.count == 1 && meta.accents[0].semantic == "indigo")
                precondition(meta.accents[0].rect.height > 0 && meta.accents[0].rect.height < 56)
            }
            let offPeak = calendarFixture(offPeakModel: true)
            captureUsage("cost-focused-zero-peak", offPeak, focus: ModelFocusObservable(staticTarget: .single("neon")))
            checkUsage("cost-focused-zero-peak") { precondition($0.accents.isEmpty) }
            let cached = cachedFixture(.cost)
            populateSessions(cached)
            capture("cost-cached-live-alert", cached)
            checkUsage("cost-cached-live-alert") { $0.checkLamp("cost.hero", semantic: "coral") }
            captureUsage("cost-cached-error", cached)
            checkUsage("cost-cached-error") { $0.checkLamp("cost.hero", semantic: "coral") }

            for scope in [UsagePeriodScope.today, .week] {
                let scoped = compactCost(today: scope == .today)
                scoped.selectedPeriodScope = scope
                captureUsage("cost-" + scope.rawValue, scoped)
            }
            captureUsage("cost-feb28", calendarFixture(month: 2))
            captureUsage("cost-historical", calendarFixture(month: 11))
            captureUsage("cost-zero", calendarFixture(zero: true))
            checkUsage("cost-zero") { precondition($0.accents.isEmpty) }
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
            for language in AppLanguage.allCases {
                let loc = Localizer(language: language)
                let footer = PilaUsageFooter(left: loc("pilaInputCacheShortFormula"),
                                             right: loc("pilaUsageCliff") + " 999 · +$999.99", language: language)
                precondition(footer.metrics.cacheStripHeight == 96)
                checkUsage("tokens", language: language) { meta in
                    meta.checkLamp("tokens.hero", semantic: "mint")
                    let strip = meta.face("tokens.cache")
                    precondition(strip.kind == .register && strip.tone == .cool && abs(strip.frame.height - 96) < 1e-6)
                    let matrixFace = meta.face("tokens.matrix")
                    precondition(matrixFace.tone == .warm && abs(matrixFace.frame.height - 239) < 1e-6)
                    precondition(abs(meta.face("tokens.daily").frame.height - 138) < 1e-6)
                    meta.checkMatrix(matrix.accentCell()!)
                }
            }
            let focused = matrix.rows[1]
            captureUsage("tokens-focused", tokens, focus: ModelFocusObservable(staticTarget: focused.focusTarget))
            checkUsage("tokens-focused") { $0.checkMatrix(matrix.accentCell(focusedRowIndex: focused.index)!) }
            let hollow = calendarFixture(tab: .tokens, offPeakModel: true)
            let hollowRow = PilaTokenMatrixLayout.build(models: hollow.month!.models).rows.last!
            precondition(hollowRow.id == "neon" && hollowRow.cells.contains(where: \.isTinyNonZero))
            captureUsage("tokens-focused-hollow", hollow, focus: ModelFocusObservable(staticTarget: hollowRow.focusTarget))
            checkUsage("tokens-focused-hollow") { precondition($0.accents.isEmpty) }
            captureUsage("tokens-cached-error", cachedFixture(.tokens))
            checkUsage("tokens-cached-error") { $0.checkLamp("tokens.hero", semantic: "coral") }

            captureUsage("tokens-tiny", calendarFixture(tab: .tokens, tiny: true))
            captureUsage("tokens-zero", calendarFixture(tab: .tokens, zero: true))
            checkUsage("tokens-zero") { precondition($0.accents.isEmpty) }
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
            populateSessions(tokens)
            capture("tokens-error-live-alert", tokens)
            checkUsage("tokens-error-live-alert") { $0.checkLamp("tokens.failed", semantic: "coral") }
            captureUsage("tokens-error", tokens)
            checkUsage("tokens-error") { $0.checkLamp("tokens.failed", semantic: "coral") }

            let failed = fixture(.cost)
            let unidentified = failed.effectiveCurrentMonthPhase.value
            failed.currentMonthLoadPhase = .failed(.scriptFailed, cached: nil)
            captureUsage("cost-failed", failed)
            // An unverified preview cache must not replace the failure state.
            failed.currentMonthLoadPhase = .failed(.scriptFailed, cached: unidentified)
            captureUsage("cost-failed-stale-identity", failed)
            for name in ["cost-failed", "cost-failed-stale-identity"] {
                checkUsage(name) { $0.checkLamp("cost.failed", semantic: "coral") }
            }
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

            checkUsage("cost-warning") { $0.checkLamp("cost.partial", semantic: "coral") }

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

    private func checkUsage(_ suffix: String, language: AppLanguage = .en, check: (UsageMetadata) -> Void) {
        let name = (notch ? "notch-pila-" : "pila-") + suffix + (language == .en ? "" : "-" + language.rawValue)
        for variant in [name, name + "-contrast"] {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(variant + ".png.pila-meta.json")
            let meta = try! JSONDecoder().decode(UsageMetadata.self, from: Data(contentsOf: url))
            for face in meta.faces where face.id.hasSuffix(".hero") || face.id.hasSuffix(".daily") || face.id == "tokens.cache" {
                precondition(abs((face.firstLineTopY ?? -1) - face.frame.minY - 20) <= 1, "Bad inset on \(variant) \(face.id)")
            }
            check(meta)
        }
    }

    private func cachedFixture(_ tab: DisplayTab) -> UsageStore {
        let store = CachedUsageFixture(nowProvider: { demoDate }, enabledExternalSourcesOverride: [],
                                       syncEnabledOverride: false, skipInitialSystemProbes: true)
        let base = compactCost()
        let bundle = base.effectiveCurrentMonthPhase.value!
        store.selectedTab = tab
        store.visualMode = .pila
        store.displayMode = notch ? .notch : .menubar
        store.language = .en
        store.selectedPeriodScope = .month
        store.setPreviewMultiSource(state: base.dataSources, currentAttributions: base.currentMonthAttributions)
        let calendar = store.currentCalendarIdentity()
        let identity = MonthProjectionIdentity(year: calendar.year, month: calendar.month,
            effectiveSources: store.dataSources.effectiveUsageSources, enabledSources: store.dataSources.enabledSources,
            syncEnabled: store.syncState.isEnabled, excludedDeviceIds: [], deviceScopeRevision: store.deviceScopeRevision,
            timeZoneId: calendar.timeZoneId, calendarIdentity: calendar)
        store.cachedResult = IdentifiedCurrentMonthResult(identity: identity, bundle: bundle,
            attributions: base.currentMonthAttributions, completenessByScope: [.month: .complete])
        store.currentMonthLoadPhase = .failed(.scriptFailed, cached: bundle)
        store.isLoading = false
        return store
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
                                 tiny: Bool = false, peak: Int = 11, offPeakModel: Bool = false) -> UsageStore {
        let store = fixture(tab)
        let days = AppDate.daysInMonth(year: 2026, month: month)!
        let daily = (1...(month == 12 ? 16 : days)).map { day -> DailyUsage in
            let count = zero ? 0 : tiny && day == 1 ? 1 : day == peak ? 1_000_000 : 10_000 * (1 + day % 9)
            let cost = Double(count) / 10_000
            var models = zero ? [] : [m("carbon", "Gemini 3.1 Pro", cost, 123, count, 0, 0)]
            if offPeakModel && day == 1 { models.append(m("neon", "Neon", 0.01, 1, 1, 0, 0)) }
            return DailyUsage(dateString: AppDate.formatDayKey(year: 2026, month: month, day: day),
                              day: day, cost: models.reduce(0) { $0 + $1.cost },
                              totalTokens: models.reduce(0) { $0 + $1.totalTokens }, models: models)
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
