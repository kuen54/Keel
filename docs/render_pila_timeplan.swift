import SwiftUI

extension PilaRenderHarness {
    enum TimePlanFixture { case plan, overflow, time, retry }

    mutating func renderPilaTimePlan(_ scene: TimePlanFixture) {
        switch scene {
        case .plan:
            checkCompactLabels()
            let multi = fixture(.subscription)
            let sections = PanelHeightKey.make(store: multi).planBucket!.sections
            precondition(sections.count == 3 && sections.allSatisfy { $0.layout.dialRows == 1 })
            precondition(sections.first?.layout.vernierRows == 3)
            let evaluation = Date()
            let summaries = multi.dataSources.orderedActiveSources.map { multi.planPresentationSummary(for: $0, now: evaluation) }
            let early = summaries.flatMap(\.activeWindows).filter { $0.pilaDepletion(updatedAt: nil, now: evaluation) != nil }
            precondition(early.map(\.poolKind) == [.agyPartner5h] && early.first?.remainingPercent == 36)
            let deck = PilaPlanDeck(summaries, now: evaluation)
            precondition(deck.winner == early.first && deck.lamp == .focal(PlanWindowKey(early[0])))
            precondition(deck.columns.map { $0.upper.count } == [1, 1, 1])
            precondition(deck.columns.map { $0.lower.count } == [3, 1, 2])
            captureLocalized("plan", multi)
            capture("plan-hover", multi, hover: .plan(.codex))
            precondition(multi.pilaPlanPrimarySource == nil)
            checkFaces("plan", ids: ["plan.quota", "plan.ledger"], lamp: .coral, focal: true, localized: true)
            checkFaces("plan-hover", ids: ["plan.quota", "plan.ledger"], lamp: .coral, focal: true)
            capturePairedPlan(now: evaluation)

            let single = fixture(.subscription)
            single.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
            let bucket = PanelHeightKey.make(store: single).planBucket!.sections.first!.layout
            precondition(bucket.dialRows == 2 && bucket.vernierRows == 0)
            precondition(PilaPlanWindows(single.planPresentationSummary(for: .antigravity), isSingleSource: true).primary.count == 4)
            captureLocalized("plan-single-source", single)
            checkFaces("plan-single-source", ids: ["plan.quota", "plan.ledger"], lamp: .coral,
                       focal: true, localized: true)

            let claude = fixture(.subscription)
            let stamp = Date()
            let account = externalQuotas(stamp, includeAccountWeek: false).claude
            claude.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]),
                                         quotas: [.claudeCode: .ready(snapshot: account, source: .live, updatedAt: stamp, notice: .none)])
            let ready = claude.planPresentationSummary(for: .claudeCode, now: stamp)
            precondition(ready.status == .ready && ready.activeWindows.map(\.poolKind) == [.claudeAccount5h, .claudeSonnet7d])
            precondition(account.extra_usage?.is_enabled == true)
            capture("plan-claude", claude)
            checkFaces("plan-claude", ids: ["plan.quota", "plan.ledger"], lamp: .mint)

            let codex = fixture(.subscription)
            codex.setPreviewMultiSource(state: .init(enabledSources: [.codex], activeSources: [.codex]))
            let identity = codex.effectiveQuotaPhase(for: .codex).snapshot!.codex!
            precondition(identity.accountEmail != nil && identity.authPlanTier != nil)
            precondition(!PilaPlanAccordion.showsLoginInfo(hasIdentity: true, isStaticRender: true))
            // Even a disclosure that was open in the live panel cannot affect an export.
            let closed = staticPlanImage(codex, at: evaluation)
            codex.isPlanAuthDisclosureExpanded = true
            precondition(staticPlanImage(codex, at: evaluation) == closed, "Codex login information leaked into export")
            capture("plan-codex", codex)
            checkFaces("plan-codex", ids: ["plan.quota"], lamp: .mint)
            verifyCodexStrings(identity)
            let anonymous = CodexQuotaUsage(windows: identity.windows, sampledAt: identity.sampledAt,
                planTier: identity.planTier, authPlanTier: nil, accountEmail: nil, credits: identity.credits,
                limitReasons: identity.limitReasons)
            let redacted = OAuthUsage(codex: anonymous, five_hour: .init(utilization: 0),
                                      planTier: identity.planTier, planSnapshot: .init(codex: anonymous))
            codex.setPreviewMultiSource(state: codex.dataSources, quotas: [
                .codex: .ready(snapshot: redacted, source: .live, updatedAt: identity.sampledAt, notice: .none)
            ])
            precondition(staticPlanImage(codex, at: evaluation) == closed, "Codex identity changed static login controls")

        case .overflow:
            let overflowPlan = fixture(.subscription)
            let sample = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            var windows: [CodexQuotaUsage.Window] = []
            for index in 0..<8 {
                let main = index == 0
                let name = main ? "Codex" : "Scoped \(index)"
                let id = main ? "codex" : "pool-\(index)"
                let reset = sample.addingTimeInterval(Double(index + 1) * 3600)
                let used = Double(8 + index * 12)
                windows.append(.init(limitId: id, slot: 0, displayName: name, isMain: main, usedPercent: used,
                                     windowMinutes: main ? 300 : 10080, resetAt: reset, sampledAt: sample, observation: .observed))
            }
            let usage = CodexQuotaUsage(windows: windows, sampledAt: sample, planTier: "plus", authPlanTier: nil,
                                        accountEmail: nil, credits: .unlimited, limitReasons: [])
            let quota = OAuthUsage(codex: usage, five_hour: OAuthUsageWindow(utilization: 8),
                                   planTier: usage.planTier, planSnapshot: PlanQuotaSnapshot(codex: usage))
            overflowPlan.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.codex]),
                quotas: [.codex: .ready(snapshot: quota, source: .live, updatedAt: sample, notice: .none)])
            precondition(overflowPlan.planSourceSummary(for: .codex).activeWindows.count == 8)
            precondition(overflowPlan.nextPlanBoundary(at: sample) == sample.addingTimeInterval(3600))
            let afterReset = overflowPlan.planPresentationSummary(for: .codex, now: sample.addingTimeInterval(3600))
            precondition(afterReset.activeWindows.count == 7)
            let collapsedKey = PanelHeightKey.make(store: overflowPlan)
            let partition = PilaPlanWindows(overflowPlan.planPresentationSummary(for: .codex, now: sample),
                                            isSingleSource: true)
            precondition(partition.presentationRisk(isOverflowExpanded: false)?.kind == .hiddenLow)
            precondition(partition.presentationRisk(isOverflowExpanded: true) == nil)
            capture("plan-overflow-collapsed", overflowPlan)
            checkFaces("plan-overflow-collapsed", ids: ["plan.quota", "plan.ledger"], lamp: .coral)
            overflowPlan.togglePlanOverflow(for: .codex)
            precondition(PanelHeightKey.make(store: overflowPlan) != collapsedKey)
            captureLocalized("plan-overflow-expanded", overflowPlan)
            checkFaces("plan-overflow-expanded", ids: ["plan.quota", "plan.ledger"], lamp: .coral, localized: true)
            overflowPlan.togglePlanOverflow(for: .codex)
            precondition(PanelHeightKey.make(store: overflowPlan) == collapsedKey)
            overflowPlan.togglePlanOverflow(for: .codex)
            overflowPlan.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
            precondition(overflowPlan.expandedPlanSources.isEmpty)
            overflowPlan.togglePlanOverflow(for: .antigravity)
            overflowPlan.visualMode = .classic
            precondition(overflowPlan.expandedPlanSources.isEmpty)

        case .time:
            let week = fixture(.time, .week)
            precondition(!PanelHeightKey.make(store: week).shouldPersistToMemory)
            let day = PilaTimeSelection(dayKey: "2026-12-11", hour: 14)
            precondition(week.activeTimeData(for: .week)?.days[day.dayKey]?.intervals.isEmpty == false)
            capture("time-week-default", week)
            capture("time-week-hover", week, hover: .week(.init(col: 14, row: 4)))
            captureLocalized("time-week", week, day: day)
            let weekFaces = ["time.hero", "time-week-field"]
            checkFaces("time-week-default", ids: weekFaces, lamp: .blue)
            checkFaces("time-week-hover", ids: weekFaces, lamp: .blue)
            checkFaces("time-week", ids: weekFaces + ["time-day-tape"], lamp: .blue, localized: true)
            week.pilaStepTimeContext(range: .week, offset: 1)
            precondition(!week.pilaCanStepTime(range: .week, offset: 1))
            capture("time-week-today", week, day: .init(dayKey: "2026-12-16", hour: 14))
            checkFaces("time-week-today", ids: weekFaces + ["time-day-tape"], lamp: .blue, accent: true)
            captureLocalized("time-month", fixture(.time, .month))
            capture("time-month-selected", fixture(.time, .month), day: day)
            captureLocalized("time-year", fixture(.time, .year))
            capture("time-year-selected", fixture(.time, .year), day: .init(dayKey: "2026-06-18"))
            for range in ["month", "year"] {
                let ids = ["time.hero", "time-\(range)-field"] + (range == "year" ? ["time-year-months"] : [])
                checkFaces("time-" + range, ids: ids, lamp: .blue, accent: true, localized: true)
                checkFaces("time-" + range + "-selected", ids: ids, lamp: .blue, accent: true)
            }
            let states = fixture(.time)
            states.currentMonthLoadPhase = .loading(cached: nil)
            capture("time-loading", states)
            states.currentMonthLoadPhase = .empty
            capture("time-empty", states)
            states.currentMonthLoadPhase = .failed(.scriptFailed, cached: nil)
            capture("time-error", states)
            checkFaces("time-loading", ids: ["time-loading"], lamp: nil)
            checkFaces("time-empty", ids: ["time-empty"], lamp: nil)
            checkFaces("time-error", ids: ["time.hero"], lamp: .coral)
            checkTimeNavigation()

        case .retry:
            let plan = fixture(.subscription)
            let now = Date()
            let retryAt = now.addingTimeInterval(15 * 60)
            plan.setPreviewMultiSource(state: plan.dataSources, quotas: [
                .codex: .ready(snapshot: unobservedCodexQuota(now), source: .live, updatedAt: now, notice: .none, isRefreshing: true),
                .claudeCode: .failed(error: .rateLimited, retryAt: retryAt)
            ])
            precondition(plan.planSourceSummary(for: .antigravity).status == .ready)
            precondition(plan.planSourceSummary(for: .codex).status == .unobserved)
            precondition(plan.planSourceSummary(for: .claudeCode).status == .failed(error: .rateLimited, retryAt: retryAt))
            captureLocalized("plan-unobserved-429", plan)
            checkFaces("plan-unobserved-429", ids: ["plan.quota", "plan.ledger"], lamp: .coral,
                       focal: true, localized: true)
            precondition(plan.nextPlanBoundary(at: now) == retryAt)
            plan.reconcilePlanBoundary(at: retryAt)
            precondition(plan.activePlanRetryAt == nil)

            let allLimited = fixture(.subscription)
            let cooldown = QuotaPhase<OAuthUsage>.failed(error: .rateLimited, retryAt: retryAt)
            allLimited.quotaState = cooldown
            allLimited.setPreviewMultiSource(state: allLimited.dataSources, quotas: [.codex: cooldown, .claudeCode: cooldown])
            let limited = allLimited.planSourceSummaries(now: now)
            precondition(limited.count == 3 && limited.allSatisfy {
                PilaPlanFailure($0)?.coolingDown(at: now) == true && PilaPlanFailure($0)?.coolingDown(at: retryAt) == false
            })
            captureLocalized("plan-all-429", allLimited)
            checkFaces("plan-all-429", ids: ["plan.quota"], lamp: .coral, localized: true)
            allLimited.setPreviewMultiSource(state: allLimited.dataSources, quotas: [
                .codex: .ready(snapshot: unobservedCodexQuota(now), source: .live, updatedAt: now, notice: .none),
                .claudeCode: .failed(error: .decodeFailure, retryAt: nil)
            ])
            captureLocalized("plan-three-exceptions", allLimited)
            checkFaces("plan-three-exceptions", ids: ["plan.quota"], lamp: .coral, localized: true)
            allLimited.subscriptionQuota = nil
            allLimited.quotaState = .loading
            allLimited.setPreviewMultiSource(state: allLimited.dataSources, quotas: [
                .codex: .ready(snapshot: unobservedCodexQuota(now), source: .live, updatedAt: now, notice: .none),
                .claudeCode: .loading
            ])
            capture("plan-awaiting", allLimited)
            checkFaces("plan-awaiting", ids: ["plan-state"], lamp: nil)
            capturePlanStates(now: now)
        }
    }

    private mutating func capturePairedPlan(now: Date) {
        let pair = fixture(.subscription)
        let state = DataSourceSelectionState(enabledSources: demoSources, activeSources: [.codex, .claudeCode])
        let accounts = externalQuotas(now)
        pair.setPreviewMultiSource(state: state)
        capture("plan-two-sources", pair)
        checkFaces("plan-two-sources", ids: ["plan.quota", "plan.ledger"], lamp: .mint)

        // The account-wide 7D pool is a lower band in a multi-source deck.
        // Keep both upper dials healthy so only that band can turn the header coral.
        var claude = accounts.claude
        let original = claude.asPlanQuotaSnapshot()
        claude.planSnapshot = .init(fiveHour: original.fiveHour,
            sevenDay: .init(label: "Claude · 7d", utilization: 100, resetsAt: now.addingTimeInterval(86400)),
            sevenDaySonnet: original.sevenDaySonnet, planTier: original.planTier,
            accountEmail: original.accountEmail, hasExtraUsageEnabled: true)
        let codex = QuotaPhase<OAuthUsage>.ready(snapshot: accounts.codex, source: .live, updatedAt: now, notice: .none)
        pair.setPreviewMultiSource(state: state, quotas: [
            .codex: codex, .claudeCode: .ready(snapshot: claude, source: .live, updatedAt: now, notice: .none)
        ])
        let deck = PilaPlanDeck(pair.planSourceSummaries(now: now), now: now)
        precondition(deck.winner == nil && deck.lamp == .warning)
        precondition(deck.columns.flatMap(\.lower).filter(\.pilaExhausted).map(\.poolKind) == [.claudeAccount7d])
        capture("plan-secondary-risk", pair)
        checkFaces("plan-secondary-risk", ids: ["plan.quota", "plan.ledger"], lamp: .coral)

        // Show Codex beside two single-window accounts. This exercises all three gauges,
        // a secondary row and the complete two-dial detail even with the notch header.
        let agy = pair.subscriptionQuota!
        let gemini = OAuthUsage(five_hour: agy.five_hour, accountEmail: agy.accountEmail, planTier: agy.planTier)
        pair.subscriptionQuota = gemini
        pair.quotaState = .ready(snapshot: gemini, source: .live, updatedAt: now, notice: .none)
        claude.extra_usage = nil
        claude.planSnapshot = .init(fiveHour: original.fiveHour, planTier: original.planTier)
        pair.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: demoSources), quotas: [
            .codex: codex, .claudeCode: .ready(snapshot: claude, source: .live, updatedAt: now, notice: .none)
        ])
        precondition(pair.planSourceSummaries(now: now).map(\.activeWindows.count) == [1, 2, 1])
        func liveHeight() -> CGFloat {
            let cards = PilaPlanDeckView(store: pair)
                .frame(width: AGYTheme.panelWidth)
                .environment(\.localizer, loc)
                .environment(\.agyTheme, AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch))
                .environment(\.telemetryPanelVisible, true)
                .environment(\.telemetryStaticRender, false)
            return NSHostingView(rootView: cards).fittingSize.height
        }
        let collapsedHeight = liveHeight()
        let collapsed = PanelHeightKey.make(store: pair)
        precondition(collapsed.pilaPlanDetail == nil && collapsed.shouldPersistToMemory)
        pair.pilaPlanPrimarySource = .codex
        let expanded = PanelHeightKey.make(store: pair)
        // The quota layout stays fixed while the detail uses a transient height key.
        precondition(expanded.planBucket == collapsed.planBucket && expanded.pilaPlanDetail == .codex)
        precondition(expanded != collapsed && !expanded.shouldPersistToMemory)
        let expandedHeight = liveHeight()
        precondition(expandedHeight >= collapsedHeight + 300, "PLAN detail clipped: \(collapsedHeight) -> \(expandedHeight)")
        capture("plan-expanded", pair)
        checkFaces("plan-expanded", ids: ["plan.quota", "plan.ledger", "plan-detail"], lamp: .mint)
        let redacted = staticPlanImage(pair, at: now)
        pair.isPlanAuthDisclosureExpanded = true
        precondition(staticPlanImage(pair, at: now) == redacted, "Expanded Codex identity leaked into export")
        pair.isPlanAuthDisclosureExpanded = false
        pair.pilaPlanPrimarySource = nil
        precondition(PanelHeightKey.make(store: pair) == collapsed)

        pair.setPreviewMultiSource(state: state, quotas: [
            .codex: .ready(snapshot: accounts.codex, source: .live, updatedAt: now,
                           notice: .rateLimited(retryAt: now.addingTimeInterval(5600))),
            .claudeCode: .ready(snapshot: claude, source: .offlineCache, updatedAt: now, notice: .none)
        ])
        precondition(pair.planSourceSummaries(now: now).allSatisfy { !$0.activeWindows.isEmpty })
        capture("plan-cached-notice", pair)
        checkFaces("plan-cached-notice", ids: ["plan.quota", "plan.ledger"], lamp: .coral)
    }

    private func checkCompactLabels() {
        for language in AppLanguage.allCases {
            let loc = Localizer(language: language)
            func check(_ text: String, _ type: PilaType, padding: CGFloat = 0, limit: CGFloat = 112) {
                let upper = PilaType.uppercase(text, language: language)
                let width = type.measuredWidth(upper, language: language) + padding
                precondition(width <= limit, "\(language): \(upper) requires \(width)pt (limit \(limit)pt)")
            }
            // Include the actual horizontal insets of PilaAlertKey, PilaBadgeKey and PilaLink.
            check(loc("pilaPlanWait"), .emphasis, padding: 10, limit: 96)
            for key in ["pilaPlanSignIn", "pilaPlanError", "pilaPlanExpired",
                        "pilaPlanExhausted", "pilaPlanRisk", "pilaPlanLow"] {
                check(loc(key), .emphasis, padding: 10)
            }
            for key in ["pilaPlanUnobserved", "pilaPlanNoAccount", "pilaPlanSchema",
                        "pilaPlanOfflineShort", "pilaPlanAuthExpired"] {
                check(loc(key), .value)
            }
            check(loc("pilaPlanAwaiting"), .label)
            for key in ["pilaPlanOfflineShort", "pilaPlanStale"] { check(loc(key), .micro, padding: 8) }
            for key in ["retry", "pilaLoginInfo", "pilaPlanRefresh"] { check(loc(key), .value, padding: 15) }
            for countdown in ["14M", "1H 33M", "23H 59M"] { check(countdown, .value, limit: 76) }
        }
    }

    private func checkTimeNavigation() {
        let store = fixture(.time)
        // Exercise real navigation and its invalidation gate without dispatching a native scan.
        store.enqueueScanWork = { DispatchWorkItem(block: $0) }
        precondition(store.pilaTimeRangeLabel(range: .month) == "2026.12")
        precondition(store.pilaTimeRangeLabel(range: .year) == "2026")
        for range in TimeRange.allCases {
            precondition(!store.pilaCanStepTime(range: range, offset: 0))
            precondition(!store.pilaCanStepTime(range: range, offset: .min))
            precondition(!store.pilaCanStepTime(range: range, offset: .max))
        }
        precondition(!store.pilaCanStepTime(range: .month, offset: 1))
        precondition(!store.pilaCanStepTime(range: .year, offset: 1))
        store.pilaStepTimeContext(range: .week, offset: 1)
        store.pilaStepTimeContext(range: .week, offset: 1)
        precondition(store.pilaTimeRangeLabel(range: .week) == "12.14–12.20")
        store.pilaStepTimeContext(range: .week, offset: -2)
        precondition(store.pilaTimeRangeLabel(range: .week) == "11.30–12.06")
        precondition(store.pilaTimeRangeLabel(range: .month) == "2026.11")
        precondition(store.selectedWeekMonday == TimeLogic.date(fromDayKey: "2026-11-30"))
        precondition(store.historicalMonthLoadPhase.isLoading)
        store.pilaStepTimeContext(range: .week, offset: -1)
        precondition(store.pilaTimeRangeLabel(range: .week) == "11.23–11.29")
        store.pilaStepTimeContext(range: .month, offset: -10)
        store.selectedWeekMonday = TimeLogic.date(fromDayKey: "2026-01-05")
        store.pilaStepTimeContext(range: .week, offset: -1)
        precondition(store.pilaTimeRangeLabel(range: .month) == "2025.12")
        precondition(store.pilaTimeRangeLabel(range: .week) == "12.29–01.04")
        store.pilaStepTimeContext(range: .week, offset: 1)
        precondition(store.pilaTimeRangeLabel(range: .month) == "2026.01")
        precondition(store.pilaTimeRangeLabel(range: .week) == "01.05–01.11")
        store.pilaStepTimeContext(range: .month, offset: -56 * 12)
        store.selectedWeekMonday = TimeLogic.date(fromDayKey: "1970-01-05")
        store.pilaStepTimeContext(range: .year, offset: -56)
        precondition(store.pilaTimeRangeLabel(range: .year) == "1970")
        precondition(store.pilaTimeRangeLabel(range: .month) == "1970.01")
        for range in TimeRange.allCases { precondition(!store.pilaCanStepTime(range: range, offset: -1)) }
    }

    private mutating func capturePlanStates(now: Date) {
        let plan = fixture(.subscription)
        let state = DataSourceSelectionState(enabledSources: [.codex], activeSources: [.codex])
        let phases: [(String, QuotaPhase<OAuthUsage>)] = [
            ("loading", .loading), ("signed-out", .noAccount),
            ("unobserved", .ready(snapshot: unobservedCodexQuota(now), source: .live, updatedAt: now, notice: .none)),
            ("unauthorized", .failed(error: .unauthorized, retryAt: nil)),
            ("network", .failed(error: .networkFailure, retryAt: nil)),
            ("decode", .failed(error: .decodeFailure, retryAt: nil)),
            ("retry", .failed(error: .rateLimited, retryAt: now.addingTimeInterval(-1))),
        ]
        for (name, phase) in phases {
            plan.setPreviewMultiSource(state: state, quotas: [.codex: phase])
            capture("plan-" + name, plan)
            let silent = name == "loading" || name == "unobserved"
            checkFaces("plan-" + name, ids: [silent ? "plan-state" : "plan.quota"], lamp: silent ? nil : .coral)
        }
        let sample = now.addingTimeInterval(-120)
        let expired = CodexQuotaUsage.Window(limitId: "codex", slot: 1, displayName: "Codex", isMain: true,
            usedPercent: 100, windowMinutes: 10080, resetAt: now.addingTimeInterval(-60),
            sampledAt: sample, observation: .staleExpired)
        let current = CodexQuotaUsage.Window(limitId: "codex", slot: 0, displayName: "Codex", isMain: true,
            usedPercent: 0, windowMinutes: 300, resetAt: now.addingTimeInterval(7200),
            sampledAt: sample, observation: .observed, isFallbackTimestamp: true)
        for stale in [true, false] {
            let usage = CodexQuotaUsage(windows: stale ? [expired] : [current, expired], sampledAt: sample,
                planTier: "plus", authPlanTier: nil, accountEmail: nil, credits: .metered(Decimal(125)),
                limitReasons: [.spendControl])
            let snapshot = OAuthUsage(codex: usage, five_hour: .init(utilization: 0),
                                      planTier: usage.planTier, planSnapshot: .init(codex: usage))
            plan.setPreviewMultiSource(state: state, quotas: [.codex: .ready(snapshot: snapshot, source: .live,
                updatedAt: sample, notice: .none)])
            let summary = plan.planPresentationSummary(for: .codex)
            precondition(stale ? summary.status == .staleExpired : summary.isSampleTimestampFallback)
            capture(stale ? "plan-stale" : "plan-codex-file", plan)
            if stale {
                precondition(summary.activeWindows.isEmpty && summary.expiredWindows.count == 1)
                checkFaces("plan-stale", ids: ["plan.quota"], lamp: .coral)
            } else {
                checkFaces("plan-codex-file", ids: ["plan.quota", "plan.ledger"], lamp: .mint)
            }
        }
        let cached = fixture(.subscription)
        cached.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
        var quota = cached.subscriptionQuota!
        quota.limits = nil
        quota.extra_usage = .init(is_enabled: true, used_credits: nil, monthly_limit: nil)
        cached.quotaState = .ready(snapshot: quota, source: .offlineCache, updatedAt: sample,
                                   notice: .staleError(.networkFailure), isRefreshing: true)
        precondition(cached.planPresentationSummary(for: .antigravity).status == .ready)
        capture("plan-offline", cached)
        checkFaces("plan-offline", ids: ["plan.quota", "plan.ledger"], lamp: .coral)
    }

    // Compare the entire image byte-for-byte at one instant. Even subsecond
    // changes to the continuous pace marker can change its antialiased edge.
    private func staticPlanImage(_ store: UsageStore, at now: Date) -> Data {
        let deck = PilaPlanDeckView(store: store)
            .frame(width: AGYTheme.panelWidth)
            .environment(\.localizer, loc)
            .environment(\.agyTheme, AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch))
            .environment(\.telemetryStaticRender, true)
            .environment(\.pilaPlanEpoch, now)
        let renderer = ImageRenderer(content: deck)
        renderer.scale = 2
        return renderer.cgImage!.dataProvider!.data! as Data
    }

    private mutating func verifyCodexStrings(_ sample: CodexQuotaUsage) {
        let kind = "individual_weekly_usage_limit_reached"
        let ears = PilaNotchEars(cameraWidth: DemoNotch.cameraWidth(for: 96))
        let business = "ChatGPT Business"
        let long = String(repeating: "Business ", count: 12)
        for language in AppLanguage.allCases {
            let loc = Localizer(language: language)
            let reason = "\(loc("codexLimitReached")) · \(kind)"
            let value = PilaLedgerValue(reason, language: language)
            precondition(value.height >= 34 && value.lines.joined().contains(kind.uppercased()))
            precondition(value.lines.allSatisfy { PilaType.value.usageWidth($0, language: language) <= PilaLedgerValue.width })
            precondition(PilaLedgerValue("19", language: language).height == 17)
            let badge = PlanSummaryBuilder.compactTierLabel(business)!
            precondition(!ears.requiresLowerRow(measuredWidth: PilaShellHeader.tierWidth(badge, language: language)))
            precondition(ears.requiresLowerRow(measuredWidth: PilaShellHeader.tierWidth(long, language: language)))
        }
        for tier in [business, long] {
            let store = fixture(.subscription)
            let account = CodexQuotaUsage(windows: sample.windows, sampledAt: sample.sampledAt,
                planTier: tier, authPlanTier: nil, accountEmail: nil, credits: sample.credits,
                limitReasons: [.rateLimit(kind), .individual])
            let quota = OAuthUsage(codex: account, five_hour: .init(utilization: 0),
                                   planTier: tier, planSnapshot: .init(codex: account))
            store.setPreviewMultiSource(state: .init(enabledSources: [.codex]), quotas: [
                .codex: .ready(snapshot: quota, source: .live, updatedAt: sample.sampledAt, notice: .none)
            ])
            let name = tier == business ? "plan-business" : "plan-long-tier"
            capture(name, store, earWidth: 96)
            checkFaces(name, ids: ["plan.quota", "plan.ledger"], lamp: .mint)
        }
    }

    private func checkFaces(_ suffix: String, ids: [String], lamp: PilaOrbSemantic?,
                            focal: Bool = false, accent: Bool = false, localized: Bool = false) {
        struct Metadata: Decodable {
            let faces: [PilaFaceRegistry.Record]
            let orbs: [PilaOrbRegistry.Record]
            let accents: [PilaAccentRegistry.Record]
        }
        for language in localized ? AppLanguage.allCases : [.en] {
            let variant = suffix + (language == .en ? "" : "-" + language.rawValue)
            for contrast in ["", "-contrast"] {
                let name = (notch ? "notch-pila-" : "pila-") + variant + contrast + ".png.pila-meta.json"
                let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
                let meta = try! JSONDecoder().decode(Metadata.self, from: Data(contentsOf: url))
                let faces = meta.faces.map(\.id)
                precondition(faces == ids, "\(name): expected \(ids), got \(faces)")
                if suffix.hasPrefix("plan") || ids.contains(where: { $0.hasSuffix("-field") }) {
                    for face in meta.faces.prefix(suffix.hasPrefix("plan") ? ids.count : 2) {
                        let inset = (face.firstLineTopY ?? -1) - face.frame.minY
                        precondition(abs(inset - 20) <= 1, "\(name): \(face.id) inset \(inset)")
                    }
                }
                let lamps = meta.orbs.filter { $0.role.isLamp }
                precondition(lamps.count == (lamp == nil ? 0 : 1), "Unexpected lamp count in \(name)")
                if let lamp, let orb = lamps.first {
                    precondition(orb.faceId == ids.first && orb.semantic == lamp.rawValue &&
                                 orb.role == (focal ? .focalLamp : .lamp), "Unexpected lamp in \(name)")
                    precondition(meta.faces[0].frame.contains(orb.outerFrame), "Clipped lamp in \(name)")
                    if !focal {
                        let frame = meta.faces[0].frame
                        precondition(abs(frame.maxX - orb.outerFrame.midX - 33) <= 1 &&
                                     abs(orb.outerFrame.midY - frame.minY - 32) <= 1,
                                     "Lamp not aligned with the top-right header in \(name)")
                    }
                }
                precondition(meta.accents.count == (accent ? 1 : 0), "Unexpected accent count in \(name)")
                if let dot = meta.accents.first {
                    precondition(dot.faceId == ids[1] && dot.semantic == "blue" &&
                                 meta.faces[1].frame.contains(dot.rect) && !dot.rect.isEmpty &&
                                 dot.rect.width == dot.rect.height && dot.rect.width <= 10,
                                 "Invalid data dot in \(name)")
                }
            }
        }
    }
}
