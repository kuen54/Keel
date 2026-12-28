import SwiftUI

extension PilaRenderHarness {
    enum TimePlanFixture { case plan, overflow, time, retry }

    mutating func renderPilaTimePlan(_ scene: TimePlanFixture) {
        switch scene {
        case .plan:
            let multi = fixture(.subscription)
            multi.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity, .codex]))
            let sections = PanelHeightKey.make(store: multi).planBucket!.sections
            precondition(sections.count == 2 && sections.allSatisfy { $0.layout.dialRows == 1 })
            precondition(sections.first?.layout.vernierRows == 2)
            let evaluation = Date()
            let summaries = multi.dataSources.orderedActiveSources.map { multi.planPresentationSummary(for: $0, now: evaluation) }
            let early = summaries.flatMap(\.activeWindows).filter { $0.pilaDepletion(updatedAt: nil, now: evaluation) != nil }
            precondition(early.map(\.poolKind) == [.agyPartner5h] && early.first?.remainingPercent == 36)
            precondition(PilaPlanFocus(summaries, single: false).winner(at: evaluation) == early.first)
            capture("plan", multi)
            let single = fixture(.subscription)
            single.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.antigravity]))
            let bucket = PanelHeightKey.make(store: single).planBucket!.sections.first!.layout
            precondition(bucket.dialRows == 2 && bucket.vernierRows == 0)
            capture("plan-single-source", single)

            let claude = fixture(.subscription)
            let stamp = Date()
            let account = externalQuotas(stamp, includeAccountWeek: false).claude
            claude.setPreviewMultiSource(state: .init(enabledSources: demoSources, activeSources: [.claudeCode]),
                                         quotas: [.claudeCode: .ready(snapshot: account, source: .live, updatedAt: stamp, notice: .none)])
            let ready = claude.planPresentationSummary(for: .claudeCode, now: stamp)
            precondition(ready.status == .ready && ready.activeWindows.map(\.poolKind) == [.claudeAccount5h, .claudeSonnet7d])
            precondition(account.extra_usage?.is_enabled == true)
            capture("plan-claude", claude)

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
            overflowPlan.togglePlanOverflow(for: .codex)
            precondition(PanelHeightKey.make(store: overflowPlan) != collapsedKey)
            capture("plan-overflow-expanded", overflowPlan)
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
            capture("time-week", week, day: day)
            capture("time-month", fixture(.time, .month))
            capture("time-year", fixture(.time, .year))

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
        }
    }
}
