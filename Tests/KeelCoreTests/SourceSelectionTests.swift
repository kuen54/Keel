import Foundation
import Testing
@testable import KeelCore

struct SourceSelectionTests {
    let all = Set(AgentSource.allCases)

    @Test func startup() {
        #expect(AgentSource.allCases.map(\.maskBit) == [1, 2, 4])
        for detected: Set<AgentSource> in [[], [.codex], [.claudeCode], [.codex, .claudeCode], all] {
            let state = DataSourceSelectionState.initial(savedEnabledRaw: nil, savedActiveRaw: ["codex"],
                                                        detectedLocalSources: detected)
            #expect(state.enabledSources == (detected.isEmpty ? [.antigravity] : detected))
            #expect(!state.isFiltered)
            #expect(state.orderedActiveSources.first == state.selectedPlanSource)
        }
        let restored = DataSourceSelectionState.initial(
            savedEnabledRaw: ["claudeCode", "invalid", "codex", "codex"], savedActiveRaw: ["antigravity", "claudeCode"],
            detectedLocalSources: all, selectedPlanSource: .codex)
        #expect(restored.persistedEnabledRawValues == ["codex", "claudeCode"])
        #expect(restored.selectedPlanSource == .claudeCode)
        #expect(restored.usageFilter == .claudeCode)
        #expect(restored.enabledSourcesMask == 6 && restored.activeSourcesMask == 4)
        #expect(!restored.isEnabled(.antigravity))
        let fallback = DataSourceSelectionState.initial(savedEnabledRaw: ["bad"], savedActiveRaw: ["antigravity"],
                                                      detectedLocalSources: [.codex])
        #expect(fallback == DataSourceSelectionState(enabledSources: [.codex]))
        let discovered = DataSourceSelectionState.initial(savedEnabledRaw: ["bad"], savedActiveRaw: ["codex"],
                                                         detectedLocalSources: [.codex, .claudeCode])
        #expect(discovered.activeSources == [.codex, .claudeCode] && !discovered.isFiltered)
        #expect(DataSourceSelectionState(enabledSources: [], activeSources: [.codex]) == DataSourceSelectionState())
    }

    @Test func authorization() {
        var state = DataSourceSelectionState()
        func send(_ event: DataSourceSelectionEvent) -> [DataSourceSelectionEffect] {
            DataSourceSelectionMachine.reduce(&state, event: event)
        }
        #expect(send(.toggleSource(.codex)) == [
            .persistEnabledSources(["antigravity", "codex"]), .persistActiveSources(["antigravity", "codex"]),
            .reloadSources([.antigravity, .codex])])
        _ = send(.soloActiveSource(.antigravity))
        #expect(send(.setSourceEnabled(.claudeCode, true)) == [
            .persistEnabledSources(["antigravity", "codex", "claudeCode"]), .reloadSources(all)])
        #expect(state.activeSources == [.antigravity])
        _ = send(.toggleSource(.antigravity))
        #expect(state == DataSourceSelectionState(enabledSources: [.codex, .claudeCode]))
        #expect(state.selectedPlanSource == .codex)
        _ = send(.setSourceEnabled(.codex, false))
        #expect(send(.toggleSource(.claudeCode)).isEmpty)
        #expect(send(.toggleActiveSource(.codex)).isEmpty)
        #expect(send(.soloActiveSource(.codex)).isEmpty)
        #expect(send(.soloActiveSource(.claudeCode)).isEmpty)
        #expect(state.singleActiveSource == .claudeCode)
        #expect(send(.resetToDefault) == [.persistEnabledSources(["antigravity"]),
            .persistActiveSources(["antigravity"]), .reloadSources([.antigravity])])
    }

    @Test func topBar() {
        var state = DataSourceSelectionState(enabledSources: all, selectedPlanSource: .codex)
        func send(_ event: DataSourceSelectionEvent) -> [DataSourceSelectionEffect] {
            DataSourceSelectionMachine.reduce(&state, event: event)
        }
        #expect(send(.toggleActiveSource(.codex)) == [.persistActiveSources(["antigravity", "claudeCode"]), .hapticDetent])
        #expect(state.usageFilter == .all && state.isFiltered)
        #expect(send(.selectPlanSource(.codex)).isEmpty)
        #expect(state.selectedPlanSource == .antigravity)
        _ = send(.selectPlanSource(.claudeCode))
        #expect(state.selectedPlanSource == .claudeCode)
        _ = send(.toggleActiveSource(.antigravity))
        #expect(send(.toggleActiveSource(.claudeCode)) == [.hapticLimitBump])
        #expect(state.singleActiveSource == .claudeCode)
        _ = send(.toggleActiveSource(.codex))
        #expect(state.activeSources == [.codex, .claudeCode])
        _ = send(.soloActiveSource(.codex))
        #expect(state.singleActiveSource == .codex)
        _ = send(.soloActiveSource(.codex))
        #expect(state.activeSources == all)
        _ = send(.soloActiveSource(.antigravity))
        #expect(send(.resetActiveToAll) == [.persistActiveSources(["antigravity", "codex", "claudeCode"]), .hapticDetent])
        #expect(send(.resetActiveToAll).isEmpty)
    }

    @Test func planLayoutFollowsActiveSubset() {
        let state = DataSourceSelectionState(enabledSources: all, activeSources: [.codex, .claudeCode])
        let layout = PlanFlatLayoutBucket(selection: state) { _ in
            .init(detailPhase: 0, dialRows: 1, vernierRows: 0, extrasMask: 0)
        }
        #expect(layout.sections.map(\.source) == [.codex, .claudeCode])
    }

    @Test func pruneAntigravity() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = PlanQuotaSnapshot(fiveHour: .init(label: "5h", utilization: 10, resetsAt: now.addingTimeInterval(500)))
        var store = MultiSourceQuotaBurnStore()
        store.record(snapshot: snapshot, for: .antigravity, at: now)
        store.record(snapshot: snapshot, for: .claudeCode, at: now)
        #expect(store.projectors[.antigravity] != nil && store.lastAccountIdentityBySource[.antigravity] != nil)
        store.pruneDisabledSources([.claudeCode])
        #expect(Set(store.projectors.keys) == [.claudeCode])
        #expect(Set(store.lastAccountIdentityBySource.keys) == [.claudeCode])
    }
}
