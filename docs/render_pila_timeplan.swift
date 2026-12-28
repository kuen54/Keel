import SwiftUI

extension PilaRenderHarness {
    enum TimePlanFixture { case plan, overflow, time, retry }

    mutating func renderPilaTimePlan(_ scene: TimePlanFixture) {
        switch scene {
        case .plan:
            let multi = fixture(.subscription)
            let sections = PanelHeightKey.make(store: multi).planBucket!.sections
            precondition(sections.count == 3 && sections.allSatisfy { $0.layout.dialRows == 1 })
            precondition(sections.first?.layout.vernierRows == 2)
            let evaluation = Date()
            let summaries = multi.dataSources.orderedActiveSources.map { multi.planPresentationSummary(for: $0, now: evaluation) }
            let early = summaries.flatMap(\.activeWindows).filter { $0.pilaDepletion(updatedAt: nil, now: evaluation) != nil }
            precondition(early.map(\.poolKind) == [.agyPartner5h] && early.first?.remainingPercent == 36)
            let primary = PilaPlanAccordion.resolve(summaries, preferred: nil, latched: nil, now: evaluation)
            precondition(primary == .antigravity)
            precondition(PilaPlanFocus(summaries.filter { $0.source == primary }, single: false).winner(at: evaluation) == early.first)
            captureLocalized("plan", multi)
            capture("plan-hover", multi, hover: .plan(.codex))
            checkFaces("plan", ids: ["plan-primary-dials", "plan-primary-ledger", "plan-sources"],
                       orbFace: "plan-primary-dials")
            let single = fixture(.subscription)
            single.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
            let bucket = PanelHeightKey.make(store: single).planBucket!.sections.first!.layout
            precondition(bucket.dialRows == 2 && bucket.vernierRows == 0)
            precondition(PilaPlanWindows(single.planPresentationSummary(for: .antigravity), isSingleSource: true).primary.count == 4)
            captureLocalized("plan-single-source", single)

            let claude = fixture(.subscription)
            let stamp = Date()
            let account = externalQuotas(stamp, includeAccountWeek: false).claude
            claude.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]),
                                         quotas: [.claudeCode: .ready(snapshot: account, source: .live, updatedAt: stamp, notice: .none)])
            let ready = claude.planPresentationSummary(for: .claudeCode, now: stamp)
            precondition(ready.status == .ready && ready.activeWindows.map(\.poolKind) == [.claudeAccount5h, .claudeSonnet7d])
            precondition(account.extra_usage?.is_enabled == true)
            capture("plan-claude", claude)

            let codex = fixture(.subscription)
            codex.setPreviewMultiSource(state: .init(enabledSources: [.codex], activeSources: [.codex]))
            let identity = codex.effectiveQuotaPhase(for: .codex).snapshot!.codex!
            precondition(identity.accountEmail != nil && identity.authPlanTier != nil)
            precondition(!PilaPlanAccordion.showsLoginInfo(hasIdentity: true, isStaticRender: true))
            // Even a disclosure that was open in the live panel cannot affect an export.
            let closed = staticPlanImage(codex)
            codex.isPlanAuthDisclosureExpanded = true
            precondition(staticPlanImage(codex) == closed, "Codex login information leaked into export")
            capture("plan-codex", codex)
            verifyCodexStrings(identity)
            let anonymous = CodexQuotaUsage(windows: identity.windows, sampledAt: identity.sampledAt,
                planTier: identity.planTier, authPlanTier: nil, accountEmail: nil, credits: identity.credits,
                limitReasons: identity.limitReasons)
            let redacted = OAuthUsage(codex: anonymous, five_hour: .init(utilization: 0),
                                      planTier: identity.planTier, planSnapshot: .init(codex: anonymous))
            codex.setPreviewMultiSource(state: codex.dataSources, quotas: [
                .codex: .ready(snapshot: redacted, source: .live, updatedAt: identity.sampledAt, notice: .none)
            ])
            precondition(staticPlanImage(codex) == closed, "Codex identity changed static login controls")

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
            overflowPlan.togglePlanOverflow(for: .codex)
            precondition(PanelHeightKey.make(store: overflowPlan) != collapsedKey)
            captureLocalized("plan-overflow-expanded", overflowPlan)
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
            checkFaces("time-week", ids: ["time-week-hero", "time-week-field", "time-day-tape"],
                       orbFace: "time-week-hero")
            week.pilaStepTimeContext(range: .week, offset: 1)
            precondition(!week.pilaCanStepTime(range: .week, offset: 1))
            capture("time-week-today", week, day: .init(dayKey: "2026-12-16", hour: 14))
            captureLocalized("time-month", fixture(.time, .month))
            capture("time-month-selected", fixture(.time, .month), day: day)
            captureLocalized("time-year", fixture(.time, .year))
            capture("time-year-selected", fixture(.time, .year), day: .init(dayKey: "2026-06-18"))
            let states = fixture(.time)
            states.currentMonthLoadPhase = .loading(cached: nil)
            capture("time-loading", states)
            states.currentMonthLoadPhase = .empty
            capture("time-empty", states)
            states.currentMonthLoadPhase = .failed(.scriptFailed, cached: nil)
            capture("time-error", states)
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
            capture("plan-unobserved-429", plan)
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
            capturePlanStates(now: now)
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
    }

    private func staticPlanImage(_ store: UsageStore) -> Data {
        let deck = PilaPlanDeckView(store: store)
            .frame(width: AGYTheme.panelWidth)
            .environment(\.localizer, loc)
            .environment(\.agyTheme, AGYTheme(visualMode: .pila, colorScheme: dark ? .dark : .light, isNotch: notch))
            .environment(\.telemetryStaticRender, true)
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
            capture(tier == business ? "plan-business" : "plan-long-tier", store, earWidth: 96)
        }
    }

    private func checkFaces(_ suffix: String, ids: [String], orbFace: String) {
        struct Metadata: Decodable {
            let faces: [PilaFaceRegistry.Record]
            let orbs: [PilaOrbRegistry.Record]
        }
        let name = (notch ? "notch-pila-" : "pila-") + suffix + ".png.pila-meta.json"
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
        let meta = try! JSONDecoder().decode(Metadata.self, from: Data(contentsOf: url))
        precondition(meta.faces.map(\.id).starts(with: ids), "Unexpected face order in \(name)")
        precondition(meta.orbs.contains { $0.faceId == orbFace }, "Missing focus orb in \(name)")
    }
}
