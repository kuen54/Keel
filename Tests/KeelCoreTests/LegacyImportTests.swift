import Testing
@testable import KeelCore

struct LegacyImportTests {
    @Test func startupAndManualImport() {
        for hasArchive in [true, false] {
            for handled in [true, false] {
                for count in [0, 3] {
                    var state = LegacyImportState()
                    LegacyImportMachine.reduce(&state, event: .probed(keelHasArchive: hasArchive, legacyMonthCount: count,
                                                                     previouslyHandled: handled))
                    #expect(state.shouldShowStartupBanner == (!hasArchive && !handled && count > 0))
                    #expect(state.canTriggerManualImport == (count > 0))
                    #expect(state.detectedLegacyMonthCount == count)
                    #expect(state.hasCompletedOrDismissed == handled)
                    let effects = LegacyImportMachine.reduce(&state, event: .startImport)
                    #expect(effects == (count > 0 ? [.performReadOnlyImport] : []))
                    #expect(!state.canTriggerManualImport)
                }
            }
        }
    }

    @Test func dismissalDuringImportPreservesCompletion() {
        var state = LegacyImportState()
        LegacyImportMachine.reduce(&state, event: .probed(keelHasArchive: false, legacyMonthCount: 1, previouslyHandled: false))
        LegacyImportMachine.reduce(&state, event: .startImport)
        let importing = state
        let dismissal = LegacyImportMachine.reduce(&state, event: .dismiss)
        #expect(dismissal.isEmpty && state == importing)
        let effects = LegacyImportMachine.reduce(&state, event: .importSucceeded(monthsMerged: -1))
        #expect(state.phase == .imported(monthsMerged: 0))
        #expect(effects == [.persistImportHandled(true), .reloadAfterImport])
    }

    @Test func retryAndDismissal() {
        var state = LegacyImportState()
        func send(_ event: LegacyImportEvent) -> [LegacyImportEffect] {
            LegacyImportMachine.reduce(&state, event: event)
        }
        #expect(send(.importFailed("invalid")).isEmpty)
        #expect(send(.importSucceeded(monthsMerged: 1)).isEmpty)
        #expect(state.phase == .notAvailable)
        _ = send(.probed(keelHasArchive: false, legacyMonthCount: 3, previouslyHandled: false))
        #expect(state.phase == .available(monthCount: 3))
        #expect(send(.startImport) == [.performReadOnlyImport])
        #expect(send(.startImport).isEmpty)
        #expect(state.phase == .importing)
        _ = send(.importFailed("read"))
        #expect(state.phase == .failed("read") && !state.hasCompletedOrDismissed)
        #expect(send(.startImport) == [.performReadOnlyImport])
        #expect(send(.importSucceeded(monthsMerged: 2)) == [.persistImportHandled(true), .reloadAfterImport])
        #expect(state.phase == .imported(monthsMerged: 2) && state.hasCompletedOrDismissed)
        #expect(state.canTriggerManualImport)
        state = LegacyImportState()
        _ = send(.probed(keelHasArchive: false, legacyMonthCount: 3, previouslyHandled: false))
        #expect(send(.dismiss) == [.persistImportHandled(true)])
        #expect(state.phase == .dismissed && !state.shouldShowStartupBanner && state.canTriggerManualImport)
        #expect(send(.startImport) == [.performReadOnlyImport])
        _ = send(.importFailed("read"))
        #expect(state.hasCompletedOrDismissed && state.canTriggerManualImport)
    }

    @Test func fillMissingTimeWithoutMixingRevisions() {
        let key = "2026-12-04"
        let model = ArchivedModel(inputTokens: 5, outputTokens: 2, cacheRead: 0, cacheWrite: 0, messages: 1, cost: 2)
        let original = ArchivedDay(models: ["argon": model], pricingRevision: 2)
        var target = UsageArchiveData(days: [key: original])
        let incoming = ArchivedDay(models: ["carbon": model], timeSeconds: 90, timeZoneId: "UTC", pricingRevision: 1)
        let legacy = UsageArchiveData(days: [key: incoming])
        let first = UsageArchiveLogic.mergeLegacyArchive(legacy, into: &target)
        #expect(first.changed && first.daysMerged == 1)
        #expect(target.days[key]?.models == original.models)
        #expect(target.days[key]?.pricingRevision == 2)
        #expect(target.days[key]?.timeSeconds == 90 && target.days[key]?.timeZoneId == "UTC")
        let snapshot = target
        let again = UsageArchiveLogic.mergeLegacyArchive(legacy, into: &target)
        #expect(!again.changed && target == snapshot)
        let future = UsageArchiveData(schemaVersion: 8, days: ["2026-12-05": incoming])
        let rejected = UsageArchiveLogic.mergeLegacyArchive(future, into: &target)
        #expect(!rejected.changed && target == snapshot)
    }

    @Test func idempotentMerge() {
        func day(_ key: String, _ count: Int, revision: Int = 1) -> ArchivedDay {
            let model = ArchivedModel(inputTokens: count, outputTokens: 0, cacheRead: 0, cacheWrite: 0, messages: 1, cost: 2)
            return ArchivedDay(models: [key: model], timeSeconds: count, timeZoneId: "UTC",
                               workspaces: ["repo": .init(cost: 2, tokens: count, sessions: 1)], pricingRevision: revision)
        }
        let first = "2026-12-01", second = "2026-12-02", third = "2026-12-03"
        let legacy = UsageArchiveData(sources: [
            .antigravity: [first: day("argon", 40), second: day("carbon", 30), third: day("neon", 60)],
            .codex: [first: day("gpt_terra", 20), "bad": day("gpt_sol", 40)]
        ])
        let protected = day("neon", 10, revision: 2)
        var target = UsageArchiveData(days: [first: protected, second: day("carbon", 20)])
        let result = UsageArchiveLogic.mergeLegacyArchive(legacy, into: &target)
        #expect(result.changed && result.daysMerged == 3)
        #expect(target.days[first] == protected)
        #expect(target.days[second]?.totalTokens == 30)
        #expect(target.days[second]?.workspaces?["repo"]?.sessions == 1)
        #expect(target.days[third] == legacy.days[third])
        #expect(target.days(for: .codex) == [first: day("gpt_terra", 20)])
        let before = target
        let again = UsageArchiveLogic.mergeLegacyArchive(legacy, into: &target)
        #expect(!again.changed && again.daysMerged == 0 && target == before)
    }
}
