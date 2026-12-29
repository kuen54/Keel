import Foundation
import Testing
@testable import KeelCore

@Suite("Pila v1.2 · LIVE")
struct PilaV12LiveTelemetryTests {
    private let base = 1_800_000_000.0
    private let all = Set(AgentSource.allCases)
    private let root = SessionKey(source: .antigravity, rawId: "parent")
    private let worker = SessionKey(source: .codex, rawId: "child")
    private let job = DelegationKey(childSource: .codex, jobId: "job", round: 2)

    private func loc(_ key: String) -> String {
        ["badgeConfirm": "CONFIRM", "badgeInput": "INPUT", "delegationStateWaiting": "WAIT",
         "delegationStateError": "ERR", "delegationStateStalled": "STALLED",
         "pilaWaitObservedFmt": "≥%@"][key] ?? key
    }

    private func session(_ status: SessionStatus, _ tool: String? = nil, key: SessionKey? = nil) -> SessionInfo {
        let id = key ?? root
        return SessionInfo(pid: id == root ? 1 : 2, sessionId: id.rawId, cwd: "/repo", status: status,
                           waitingFor: status == .waiting ? "permission prompt" : nil,
                           updatedAt: (base - 600) * 1000, statusUpdatedAt: (base - 600) * 1000,
                           title: id == root ? "Parent task" : "Worker task",
                           waitingToolName: tool, source: id.source)
    }

    private func resolve(_ sessions: [SessionInfo], state: DelegationState? = nil, round: Int = 2,
                         turn: String? = nil) -> DelegationResolution {
        let manifests = state.map {
            [DelegationManifestRecord(jobId: job.jobId, parentConversationId: root.rawId,
                                      childThreadId: worker.rawId, childPid: 2, title: "Manifest task",
                                      round: round, state: $0, lastEventAt: Date(timeIntervalSince1970: base),
                                      activeTurnId: turn)]
        } ?? []
        return SessionLogic.reconcileDelegationsDetailed(sessions: sessions, manifests: manifests,
            alivePids: [1, 2], authorizedOrphanSources: [.codex], now: base)
    }

    private func poll(_ tracker: inout LiveWaitTracker, _ resolution: DelegationResolution,
                      _ offset: Double, step: LiveWaitStep? = nil, epoch: UInt64 = 1,
                      sources: Set<AgentSource>? = nil) -> DelegationResolution {
        tracker.update(resolution, orderedSessions: resolution.sessions,
                       steps: step.map { [root: $0, worker: $0] } ?? [:], now: base + offset,
                       sourceAuthEpoch: epoch, enabledSources: sources ?? all)
    }

    private func preview(_ resolution: DelegationResolution, sources: Set<AgentSource>? = nil,
                         epoch: UInt64 = 1, filter: SessionStatusFilter = .all,
                         visibility: LiveSourceVisibility? = nil) -> PilaPreviewTarget? {
        let active = sources ?? all
        let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                               filter: filter, activeSources: active, visualMode: .pila)
        let input = PilaLivePathInput(projection: projection, titlesByKey: [worker: "Radar review"])
        return input.primaryPreview(sourceAuthEpoch: epoch, activeSources: active, visibility: visibility, loc: loc)
    }

    @Test func firstPollIgnoresHistoricalMetadataAndPublishesWholeMinutes() throws {
        var tracker = LiveWaitTracker()
        let waiting = resolve([session(.waiting)])
        let first = poll(&tracker, waiting, 0)
        let origin = try #require(first.originalParentStates[root]?.waitOrigin)
        #expect(origin == EvidencedWaitOrigin(startedAt: base, evidence: .observed))
        #expect(origin.measured(at: base - 1) == nil)
        #expect(origin.measured(at: .infinity) == nil)
        #expect(origin.measured(at: .nan) == nil)
        #expect(origin.measured(at: base + 59.999)?.ageLabel(observedFormat: "≥%@") == nil)
        #expect(origin.measured(at: base + 60)?.ageLabel(observedFormat: "≥%@") == "≥1m")
        for offset in stride(from: 6, through: 180, by: 6) {
            let result = poll(&tracker, waiting, Double(offset))
            if offset < 60 { #expect(result == first) }
            if offset == 180 {
                #expect(preview(result)?.status == "CONFIRM · ≥3m")
                let row = try #require(result.sessions.first)
                #expect(row.waitOrigin == result.originalParentStates[root]?.waitOrigin)
                let encoded = try JSONEncoder().encode(row)
                #expect(try JSONDecoder().decode(SessionInfo.self, from: encoded) == row)
            }
        }
        let legacy = Data(#"{"pid":1,"sessionId":"parent","status":"waiting"}"#.utf8)
        #expect(try JSONDecoder().decode(SessionInfo.self, from: legacy).waitOrigin == nil)
    }

    @Test func busyTransitionGateChangesAndResume() throws {
        var tracker = LiveWaitTracker()
        let waiting = resolve([session(.waiting, "run_command")])
        _ = poll(&tracker, resolve([session(.busy)]), 0)
        var result = DelegationResolution.empty
        for offset in stride(from: 2, through: 242, by: 6) {
            result = poll(&tracker, waiting, Double(offset), step: .agy(gate: 7, transcript: nil, database: nil))
        }
        #expect(preview(result)?.status == "WAIT · CMD · 4m")
        #expect(result.sessions.first?.waitOrigin?.startedAt == base + 2)
        #expect(result.sessions.first?.waitOrigin?.evidence == .transition)
        let next = poll(&tracker, waiting, 244, step: .agy(gate: 8, transcript: nil, database: nil))
        #expect(next.sessions.first?.waitOrigin == EvidencedWaitOrigin(startedAt: base + 244, evidence: .observed))
        let edit = poll(&tracker, resolve([session(.waiting, "edit_file")]), 246, step: .agy(gate: 8, transcript: nil, database: nil))
        #expect(edit.sessions.first?.waitOrigin?.startedAt == base + 246)
        for status in [SessionStatus.busy, .idle, .unknown, .shell] {
            #expect(poll(&tracker, resolve([session(status)]), 248).sessions.first?.waitOrigin == nil)
        }
        #expect(poll(&tracker, waiting, 250).sessions.first?.waitOrigin?.evidence == .observed)
    }

    @Test func gapsDisappearanceClockRollbackAndSourceChangesBreakContinuity() {
        var tracker = LiveWaitTracker()
        let waiting = resolve([session(.waiting)])
        _ = poll(&tracker, resolve([session(.busy)]), 0)
        #expect(poll(&tracker, waiting, 40).sessions.first?.waitOrigin?.evidence == .observed)
        _ = poll(&tracker, .empty, 42)
        #expect(poll(&tracker, waiting, 44).sessions.first?.waitOrigin?.startedAt == base + 44)
        #expect(poll(&tracker, waiting, 46, epoch: 2).sessions.first?.waitOrigin?.startedAt == base + 46)
        let reduced = poll(&tracker, waiting, 48, epoch: 2, sources: [.antigravity])
        #expect(reduced.sessions.first?.waitOrigin?.startedAt == base + 46)
        #expect(poll(&tracker, waiting, 47, epoch: 2, sources: [.antigravity]).sessions.first?.waitOrigin?.startedAt == base + 47)
        let purged = SessionLogic.pruneForDisabledSources(resolution: reduced, manifests: [], alivePids: [],
                                                          allowedSources: [.antigravity], now: base + 49)
        #expect(purged.sessions.first?.waitOrigin == nil)
        #expect(poll(&tracker, waiting, 50, sources: [.codex]).sessions.first?.waitOrigin == nil)
    }

    @Test func offscreenSourceChangesResetOnlyReenteringWaitAndUseExactPollTime() throws {
        var tracker = LiveWaitTracker()
        var scope = LiveSourceVisibility(active: all)
        let other = SessionKey(source: .claudeCode, rawId: "other")
        let waiting = resolve([session(.waiting), session(.waiting, key: other)])
        func scan(_ offset: Double) -> DelegationResolution {
            tracker.update(waiting, orderedSessions: waiting.sessions, steps: [:], now: base + offset,
                           sourceAuthEpoch: 1, enabledSources: all, visibility: scope)
        }
        for second in stride(from: 0, to: 240, by: 6) { _ = scan(Double(second)) }
        let old = scan(240)
        #expect(old.originalParentStates[root]?.waitOrigin?.minutes == 4)
        scope.select([.claudeCode], at: base + 241)
        #expect(scan(246).originalParentStates[root]?.waitOrigin == nil)
        scope.select(all, at: base + 249.5)
        #expect(scope.origin(old.originalParentStates[root]?.waitOrigin, for: .antigravity) == nil)
        for second in stride(from: 252, through: 306, by: 6) { _ = scan(Double(second)) }
        let before = scan(309.499)
        #expect(before.originalParentStates[root]?.waitOrigin?.minutes == 0)
        let after = scan(309.5)
        let origin = try #require(after.originalParentStates[root]?.waitOrigin)
        #expect(origin.startedAt == base + 249.5)
        #expect(origin.ageLabel(observedFormat: "≥%@") == "≥1m")
        #expect(after.originalParentStates[other]?.waitOrigin?.minutes == 5)
        #expect(after.originalParentStates[other]?.waitOrigin?.startedAt == base)
        // Rebuild a fresh LIVE projection, then toggle twice between scans.
        #expect(preview(after, sources: [.antigravity])?.status == "CONFIRM · ≥1m")
        scope.select([.claudeCode], at: base + 310)
        scope.select(all, at: base + 311)
        #expect(scan(312).originalParentStates[root]?.waitOrigin?.startedAt == base + 311)
        tracker.authorize([.claudeCode], epoch: 2)
        tracker.authorize(all, epoch: 3)
        let next = tracker.update(waiting, orderedSessions: waiting.sessions, steps: [:], now: base + 315,
                                  sourceAuthEpoch: 3, enabledSources: all, visibility: scope)
        #expect(next.originalParentStates[root]?.waitOrigin?.startedAt == base + 315)
        #expect(next.originalParentStates[other]?.waitOrigin?.startedAt == base)
    }

    @Test func delegationKeepsAgeAcrossPassthroughAndNestedPresentation() throws {
        var tracker = LiveWaitTracker()
        var scope = LiveSourceVisibility(active: [.codex])
        let rows = [session(.busy), session(.waiting, key: worker)]
        let waiting = resolve(rows, state: .running)
        func scan(_ second: Double) -> DelegationResolution {
            tracker.update(waiting, orderedSessions: waiting.sessions, steps: [:], now: base + second,
                           sourceAuthEpoch: 1, enabledSources: all, visibility: scope)
        }
        for second in stride(from: 0, to: 240, by: 6) { _ = scan(Double(second)) }
        let standalone = scan(240)
        let origin = try #require(standalone.itemByKey[job]?.waitOrigin)
        #expect(origin.ageLabel(observedFormat: "≥%@") == "≥4m")
        scope.select([.codex, .antigravity], at: base + 241)
        #expect(preview(standalone, sources: scope.active, visibility: scope)?.status == "R2 · CONFIRM · ≥4m")
        let nested = scan(246)
        #expect(nested.delegationsByParent[root]?.first?.waitOrigin == origin)
        scope.select([.codex], at: base + 247)
        #expect(scan(252).itemByKey[job]?.waitOrigin == origin)

        // Hand off between sources, then hide both and re-enter between polls.
        scope.select([.antigravity], at: base + 253)
        #expect(scan(258).itemByKey[job]?.waitOrigin == origin)
        scope.select([.claudeCode], at: base + 259)
        scope.select([.codex], at: base + 260)
        scope.select(all, at: base + 261)
        #expect(preview(nested, sources: scope.active, visibility: scope)?.status == "R2 · CONFIRM")
        #expect(scan(264).itemByKey[job]?.waitOrigin == .init(startedAt: base + 260, evidence: .observed))
    }

    @Test func matchedWaitStaysVisibleFromParentThroughBothToChild() throws {
        let enabled: Set<AgentSource> = [.antigravity, .codex]
        let child = session(.waiting, key: worker)
        let nested = resolve([session(.busy), child], state: .running)
        let manifest = DelegationManifestRecord(jobId: job.jobId, parentConversationId: root.rawId,
            childThreadId: worker.rawId, childPid: 2, round: 2, state: .running)
        // The parent may disappear while the manifest stays, or the child
        // may be observed with no manifest. Both are now ordinary root rows.
        for manifests in [[], [manifest]] {
            var tracker = LiveWaitTracker()
            var scope = LiveSourceVisibility(active: [.antigravity])
            func scan(_ rows: DelegationResolution, _ second: Double) -> DelegationResolution {
                tracker.update(rows, orderedSessions: rows.sessions, steps: [:], now: base + second,
                               sourceAuthEpoch: 1, enabledSources: enabled, visibility: scope)
            }
            for second in stride(from: 0, to: 240, by: 6) { _ = scan(nested, Double(second)) }
            let before = scan(nested, 240)
            let age = try #require(before.itemByKey[job]?.waitOrigin)
            #expect(age.startedAt == base)
            #expect(age.minutes == 4)
            scope.select(enabled, at: base + 241)
            #expect(preview(before, sources: scope.active, visibility: scope)?.status == "R2 · CONFIRM · ≥4m")
            scope.select([.codex], at: base + 247)
            let rebuilt = SessionLogic.pruneForDisabledSources(resolution: before, rawObservedSessions: [child],
                manifests: manifests, alivePids: [2], allowedSources: enabled, now: base + 247)
            #expect((rebuilt.orphanBySessionKey[worker] != nil) == !manifests.isEmpty)
            #expect(rebuilt.sessions.first?.waitOrigin == age)
            #expect(preview(rebuilt, sources: scope.active, visibility: scope)?.status == "CONFIRM · ≥4m")
            let standalone = resolve([child], state: manifests.isEmpty ? nil : .running)
            for second in [252.0, 258.0] {
                let result = scan(standalone, second)
                #expect(result.sessions.first?.waitOrigin == age)
                #expect(preview(result, sources: scope.active, visibility: scope)?.status == "CONFIRM · ≥4m")
                scope.didPublish(through: tracker.visibilityGeneration)
                #expect(scope.origin(result.sessions.first?.waitOrigin, for: .codex) == age)
            }

            // With no parent left to display this wait, AGY alone hides it.
            scope.select([.antigravity], at: base + 259)
            scope.select([.codex], at: base + 260)
            scope.didPublish(through: tracker.visibilityGeneration)
            #expect(scope.origin(age, for: .codex) == nil)
            #expect(scan(standalone, 264).sessions.first?.waitOrigin == .init(startedAt: base + 260, evidence: .observed))
        }
    }

    @Test func disablingMatchedChildBetweenPollsRevokesOnlyChildEvidence() throws {
        var tracker = LiveWaitTracker()
        let enabled: Set<AgentSource> = [.antigravity, .codex]
        let waiting = resolve([session(.waiting), session(.waiting, key: worker)], state: .running)
        for second in stride(from: 0, to: 240, by: 6) {
            _ = poll(&tracker, waiting, Double(second), sources: enabled)
        }
        let before = poll(&tracker, waiting, 240, sources: enabled)
        let item = try #require(before.itemByKey[job])
        #expect(item.kind == .matchedLive)
        #expect(item.waitOrigin?.minutes == 4)
        tracker.authorize([.antigravity], epoch: 2)
        tracker.authorize(enabled, epoch: 3)
        let next = poll(&tracker, waiting, 246, epoch: 3, sources: enabled)
        #expect(next.originalParentStates[root]?.waitOrigin == before.originalParentStates[root]?.waitOrigin)
        #expect(next.itemByKey[job]?.waitOrigin == .init(startedAt: base + 246, evidence: .observed))
        #expect(preview(next, sources: [.codex], epoch: 3)?.status == "R2 · CONFIRM")
    }

    @Test func manifestInputLosesEvidenceWhenOnlyParentIsRevoked() {
        var tracker = LiveWaitTracker()
        let enabled: Set<AgentSource> = [.antigravity, .codex]
        let waiting = resolve([session(.idle)], state: .needParentInput)
        for second in stride(from: 0, to: 240, by: 6) {
            _ = poll(&tracker, waiting, Double(second), sources: enabled)
        }
        let before = poll(&tracker, waiting, 240, sources: enabled)
        #expect(before.itemByKey[job]?.waitOrigin?.minutes == 4)
        tracker.authorize([.codex], epoch: 2)
        tracker.authorize(enabled, epoch: 3)
        let next = poll(&tracker, waiting, 246, epoch: 3, sources: enabled)
        #expect(next.itemByKey[job]?.waitOrigin == .init(startedAt: base + 246, evidence: .observed))
    }

    @Test func hiddenStandaloneWaitStartsWhenParentFirstDisplaysIt() {
        var tracker = LiveWaitTracker()
        let scope = LiveSourceVisibility(active: [.antigravity])
        let child = session(.waiting, key: worker)
        let standalone = resolve([child])
        for second in stride(from: 0, through: 60, by: 6) {
            let hidden = tracker.update(standalone, orderedSessions: standalone.sessions, steps: [:],
                now: base + Double(second), sourceAuthEpoch: 1, enabledSources: all, visibility: scope)
            #expect(hidden.sessions.first?.waitOrigin == nil)
        }
        let nested = resolve([session(.busy), child], state: .running)
        let visible = tracker.update(nested, orderedSessions: nested.sessions, steps: [:],
            now: base + 66, sourceAuthEpoch: 1, enabledSources: all, visibility: scope)
        #expect(visible.itemByKey[job]?.waitOrigin == .init(startedAt: base + 66, evidence: .observed))
    }

    @Test func midScanReentryPreservesSelectionTimeAcrossPresentationChange() {
        var tracker = LiveWaitTracker()
        var scope = LiveSourceVisibility(active: [.antigravity])
        let child = session(.waiting, key: worker)
        let nested = resolve([session(.busy), child], state: .running)
        let standalone = resolve([child])
        func scan(_ rows: DelegationResolution, completedAt second: Double) -> DelegationResolution {
            scope.reanchor(at: base + second)
            return tracker.update(rows, orderedSessions: rows.sessions, steps: [:], now: base + second,
                                  sourceAuthEpoch: 1, enabledSources: all, visibility: scope)
        }
        for second in stride(from: 0, through: 60, by: 6) { _ = scan(nested, completedAt: Double(second)) }
        // The next scan starts at 66. Both presentations disappear and
        // the wait returns under AGY before the scan completes at 68.
        scope.select([.claudeCode], at: base + 66.25)
        scope.select([.antigravity], at: base + 66.5)
        scope.select([.codex], at: base + 67)
        let result = scan(standalone, completedAt: 68)
        #expect(result.sessions.first?.waitOrigin == .init(startedAt: base + 66.5, evidence: .observed))
        for second in stride(from: 74, through: 122, by: 6) { _ = scan(standalone, completedAt: Double(second)) }
        #expect(scan(standalone, completedAt: 126).sessions.first?.waitOrigin?.minutes == 0)
        #expect(scan(standalone, completedAt: 126.5).sessions.first?.waitOrigin?.minutes == 1)
    }

    @Test func matchedCodexWaitSurvivesManifestAuthorizationSwitch() throws {
        var tracker = LiveWaitTracker()
        let child = session(.waiting, key: worker)
        let rows = [session(.busy), child]
        let standalone = resolve([child])
        let matched = resolve(rows, state: .running)
        let step = LiveWaitStep.request(id: "a", timestamp: base)
        var before = DelegationResolution.empty
        for second in stride(from: 0, through: 240, by: 6) {
            before = poll(&tracker, standalone, Double(second), step: step, sources: [.codex])
        }
        let origin = try #require(before.originalParentStates[worker]?.waitOrigin)
        #expect(origin.minutes == 4)
        let manifest = DelegationManifestRecord(jobId: job.jobId, parentConversationId: root.rawId,
            childThreadId: worker.rawId, childPid: 2, round: 2, state: .running)
        let nested = SessionLogic.pruneForDisabledSources(resolution: before, rawObservedSessions: rows,
            manifests: [manifest], alivePids: [1, 2], allowedSources: all, now: base + 241)
        #expect(nested.itemByKey[job]?.waitOrigin == origin)
        let next = poll(&tracker, matched, 246, step: step, epoch: 2)
        #expect(next.itemByKey[job]?.waitOrigin == origin)
        let pruned = SessionLogic.pruneForDisabledSources(resolution: next, rawObservedSessions: [child],
            manifests: [], alivePids: [2], allowedSources: [.codex], now: base + 247)
        #expect(pruned.itemByKey.isEmpty)
        #expect(pruned.originalParentStates[worker]?.waitOrigin == origin)
        #expect(poll(&tracker, standalone, 252, step: step, epoch: 3, sources: [.codex])
            .originalParentStates[worker]?.waitOrigin == origin)
        let changed = poll(&tracker, matched, 258, step: .request(id: "b", timestamp: base), epoch: 4)
        #expect(changed.itemByKey[job]?.waitOrigin?.startedAt == base + 258)

        let replacement = SessionInfo(pid: 3, sessionId: worker.rawId, cwd: "/repo", status: .waiting,
                                      waitingFor: "permission prompt", source: worker.source)
        let replaced = SessionLogic.pruneForDisabledSources(resolution: next, rawObservedSessions: [replacement],
            manifests: [], alivePids: [3], allowedSources: [.codex], now: base + 247)
        #expect(replaced.originalParentStates[worker]?.waitOrigin == nil)
        let restarted = poll(&tracker, resolve([replacement]), 264, step: .request(id: "b", timestamp: base),
                             epoch: 5, sources: [.codex])
        #expect(restarted.originalParentStates[worker]?.waitOrigin?.startedAt == base + 264)
    }

    @Test func exitedInputAuthorizationRebuildAndPollKeepFourMinutes() throws {
        var tracker = LiveWaitTracker()
        let rows = [session(.idle)]
        func manifest(at second: Double) -> DelegationManifestRecord {
            DelegationManifestRecord(jobId: job.jobId, parentConversationId: root.rawId,
                childThreadId: worker.rawId, childPid: 2, title: "Manifest task", round: 2, state: .needParentInput,
                lastEventAt: Date(timeIntervalSince1970: base + second))
        }
        func scan(_ second: Double, epoch: UInt64, sources: Set<AgentSource>) -> DelegationResolution {
            let waiting = SessionLogic.reconcileDelegationsDetailed(sessions: rows, manifests: [manifest(at: second)],
                alivePids: [1], authorizedOrphanSources: sources.subtracting([.antigravity]), now: base + second)
            return poll(&tracker, waiting, second, epoch: epoch, sources: sources)
        }
        _ = poll(&tracker, resolve(rows, state: .running), -6, sources: [.antigravity])
        var before = DelegationResolution.empty
        for second in stride(from: 0, through: 240, by: 6) {
            before = scan(Double(second), epoch: 1, sources: [.antigravity])
        }
        let origin = try #require(before.itemByKey[job]?.waitOrigin)
        #expect(origin.ageLabel(observedFormat: "≥%@") == "4m")
        #expect(before.itemByKey[job]?.childSessionKey == nil)
        var latest = before
        let changes: [(Double, UInt64, Set<AgentSource>)] = [(240, 2, all), (246, 3, [.antigravity])]
        for (second, epoch, sources) in changes {
            latest = SessionLogic.pruneForDisabledSources(resolution: latest, rawObservedSessions: rows,
                manifests: [manifest(at: second)], alivePids: [1], allowedSources: sources, now: base + second)
            #expect(latest.itemByKey[job]?.waitOrigin == origin)
            latest = scan(second + 6, epoch: epoch, sources: sources)
            #expect(latest.itemByKey[job]?.waitOrigin == origin)
        }
        tracker.authorize([.claudeCode], epoch: 4)
        #expect(scan(258, epoch: 5, sources: [.antigravity]).itemByKey[job]?.waitOrigin ==
                .init(startedAt: base + 258, evidence: .observed))
    }

    @Test func rollbackReanchorsFutureVisibilityOnce() {
        var tracker = LiveWaitTracker()
        var scope = LiveSourceVisibility(active: [.claudeCode])
        let waiting = resolve([session(.waiting), session(.waiting, key: worker)], state: .running)
        func scan(_ second: Double) -> DelegationResolution {
            tracker.update(waiting, orderedSessions: waiting.sessions, steps: [:], now: base + second,
                           sourceAuthEpoch: 1, enabledSources: all, visibility: scope)
        }
        scope.select(all, at: base + 3840)
        _ = scan(3840)
        var display = scope
        display.reanchor(at: base)
        for second in stride(from: 0, through: 120, by: 6) {
            let result = scan(Double(second))
            let expected = EvidencedWaitOrigin(startedAt: base, evidence: .observed).measured(at: base + Double(second))
            #expect(result.originalParentStates[root]?.waitOrigin == expected)
            #expect(result.itemByKey[job]?.waitOrigin == expected)
            if second == 60 || second == 120 {
                #expect(preview(result, visibility: display)?.status == "CONFIRM · ≥\(second / 60)m")
            }
        }
        // A jump between selections can leave a future entry even when the
        // previous poll precedes the current one. Subsequent real entries win.
        scope.select([.claudeCode], at: base + 121)
        scope.select(all, at: base + 3841)
        #expect(scan(126).originalParentStates[root]?.waitOrigin == .init(startedAt: base + 126, evidence: .observed))
        #expect(scan(132).originalParentStates[root]?.waitOrigin?.startedAt == base + 126)
        scope.select([.claudeCode], at: base + 133)
        scope.select(all, at: base + 134)
        #expect(scan(138).originalParentStates[root]?.waitOrigin?.startedAt == base + 134)
    }

    @Test func unrelatedAuthorizationPrunePreservesVerifiedWaitBeforeNextPoll() throws {
        var tracker = LiveWaitTracker()
        let rows = [session(.waiting), session(.waiting, key: worker)]
        let waiting = resolve(rows, state: .running)
        var before = DelegationResolution.empty
        for second in stride(from: 0, through: 60, by: 6) {
            before = poll(&tracker, waiting, Double(second))
        }
        let manifest = DelegationManifestRecord(jobId: job.jobId, parentConversationId: root.rawId,
            childThreadId: worker.rawId, childPid: 2, title: "Manifest task", round: 2, state: .running,
            lastEventAt: Date(timeIntervalSince1970: base))
        func prune(_ allowed: Set<AgentSource>) -> DelegationResolution {
            SessionLogic.pruneForDisabledSources(resolution: before, rawObservedSessions: rows,
                manifests: [manifest], alivePids: [1, 2], allowedSources: allowed, now: base)
        }
        let kept = prune([.antigravity, .codex])
        #expect(kept.originalParentStates[root]?.waitOrigin?.minutes == 1)
        #expect(kept.itemByKey[job]?.waitOrigin?.minutes == 1)
        #expect(kept.delegationsByParent[root]?.first == kept.itemByKey[job])
        #expect(kept.itemByChildSessionKey[worker] == kept.itemByKey[job])
        let disabled = prune([.antigravity])
        #expect(disabled.originalParentStates[root]?.waitOrigin?.minutes == 1)
        #expect(disabled.itemByKey[job]?.waitOrigin == nil)
    }

    @Test func eitherAGYStepBreaksContinuityWhenTheOtherLags() {
        var tracker = LiveWaitTracker()
        let waiting = resolve([session(.waiting)])
        func scan(_ offset: Double, tx: Int, db: Int) -> EvidencedWaitOrigin? {
            let step = LiveWaitStep.agy(gate: nil, transcript: tx, database: db)
            return poll(&tracker, waiting, offset, step: step).originalParentStates[root]?.waitOrigin
        }
        for offset in stride(from: 0, to: 60, by: 6) { _ = scan(Double(offset), tx: 7, db: 7) }
        #expect(scan(60, tx: 7, db: 7)?.minutes == 1)
        #expect(scan(66, tx: 7, db: 8) == .init(startedAt: base + 66, evidence: .observed))
        #expect(scan(72, tx: 8, db: 8)?.startedAt == base + 72)
        #expect(scan(78, tx: 9, db: 8)?.startedAt == base + 78)
        let gated = LiveWaitStep.agy(gate: 5, transcript: 6, database: 7)
        #expect(gated != LiveWaitStep.agy(gate: 5, transcript: 6, database: 8))
        #expect(gated != LiveWaitStep.agy(gate: 5, transcript: 7, database: 7))
        #expect(gated != LiveWaitStep.agy(gate: 6, transcript: 6, database: 7))
        #expect(LiveWaitStep.agy(gate: nil, transcript: -1, database: nil) == nil)
    }

    @Test func swarmBusyIsNotOwnRunningEvidence() throws {
        for raw in ["IDLE", "WAITING", "RUNNING"] {
            var tracker = LiveWaitTracker()
            func scan(_ offset: Double, workers: Bool, status: String) -> DelegationResolution {
                func detail(_ swarm: Bool) -> LiveSessionResolution {
                    SessionLogic.resolveLiveSessionDetail(swarmWorkerBusy: swarm, rawStatus: status,
                        notFullyIdle: false, transcriptSummary: nil, transcriptFileMtime: nil,
                        dbTelemetry: nil, now: base + offset)
                }
                let display = resolve([session(detail(workers).status)])
                return tracker.update(display, orderedSessions: display.sessions, steps: [:], now: base + offset,
                                      sourceAuthEpoch: 1, enabledSources: all, ownStates: [root: detail(false)])
            }
            let first = scan(0, workers: true, status: raw)
            #expect(first.sessions.first?.status == .busy)
            #expect(first.originalParentStates[root]?.status == .busy)
            var result = DelegationResolution.empty
            for offset in stride(from: 6, through: 66, by: 6) {
                result = scan(Double(offset), workers: false, status: "WAITING")
            }
            let origin = try #require(result.originalParentStates[root]?.waitOrigin)
            #expect(origin.startedAt == base + (raw == "WAITING" ? 0 : 6))
            #expect(origin.ageLabel(observedFormat: "≥%@") == (raw == "RUNNING" ? "1m" : "≥1m"))
        }
    }

    @Test func codexRequestsWithSameToolAndTimestampHaveSeparateGates() throws {
        func step(_ id: String) throws -> LiveWaitStep {
            let event = #"{"timestamp":1800000000,"type":"event_msg","payload":{"type":"exec_approval_request","call_id":"\#(id)"}}"#
            let parsed = SessionLogic.parseCodexLiveSession(headData: Data(), tailData: Data(event.utf8))
            return try #require(parsed.waitStep)
        }
        var tracker = LiveWaitTracker()
        let waiting = resolve([session(.busy), session(.waiting, "exec", key: worker)], state: .running)
        let old = try step("a")
        let new = try step("b")
        #expect(old != new)
        _ = poll(&tracker, waiting, 0, step: old)
        let changed = poll(&tracker, waiting, 6, step: new)
        #expect(preview(changed)?.status == "R2 · CONFIRM")
        #expect(changed.itemByKey[job]?.waitOrigin?.startedAt == base + 6)
        #expect(changed.itemByChildSessionKey[worker] == changed.itemByKey[job])
        #expect(changed.delegationsByParent[root]?.first == changed.itemByKey[job])
        #expect(changed.sessions.first(where: { $0.sessionKey == worker })?.waitOrigin == changed.itemByKey[job]?.waitOrigin)
    }

    @Test func exitedInputTracksJobRoundAndNeverInheritsBubbledBusy() throws {
        var tracker = LiveWaitTracker()
        let running = resolve([session(.idle)], state: .running, turn: "active")
        _ = poll(&tracker, running, 0)
        let exited = resolve([session(.waiting)], state: .needParentInput)
        let result = poll(&tracker, exited, 2)
        let item = try #require(result.itemByKey[job])
        #expect(item.childSessionKey == nil)
        #expect(item.waitOrigin?.evidence == .transition)
        #expect(result.originalParentStates[root]?.waitOrigin?.evidence == .observed)
        #expect(preview(result)?.route == .root(root))
        let next = poll(&tracker, resolve([session(.idle)], state: .needParentInput, round: 3), 4)
        #expect(next.itemByKey[job] == nil)
        #expect(next.delegationsByParent[root]?.first?.waitOrigin == EvidencedWaitOrigin(startedAt: base + 4, evidence: .observed))
        let newTurn = poll(&tracker, resolve([session(.idle)], state: .needParentInput, round: 3, turn: "next"), 6)
        #expect(newTurn.delegationsByParent[root]?.first?.waitOrigin?.startedAt == base + 6)
        #expect(poll(&tracker, resolve([session(.idle)], state: .done), 8).itemByKey.isEmpty)
        #expect(poll(&tracker, exited, 10).itemByKey[job]?.waitOrigin?.evidence == .observed)
    }

    @Test func parentOwnAlertAlwaysWins() {
        for parent in [session(.waiting), SessionInfo(pid: 1, sessionId: root.rawId, cwd: "/repo", status: .idle, hasError: true),
                       SessionInfo(pid: 1, sessionId: root.rawId, cwd: "/repo", status: .busy, isStalled: true)] {
            let result = preview(resolve([parent], state: .needParentInput))
            #expect(result?.route == .root(root))
            #expect(result?.status == (parent.hasError ? "ERR" : parent.isStalled ? "STALLED" : "CONFIRM"))
        }
        let both = resolve([session(.waiting)], state: .failed)
        let p = LiveProjection.buildPilaV41(resolution: both, labels: [:], doneUnseenKeys: [], filter: .all)
        #expect(p.pilaAttentionKeys == [.root(root), .delegation(job)])
        #expect(p.orderedRowKeys == p.pilaAttentionKeys)
        #expect(preview(both, filter: .done)?.route == .root(root))
    }

    @Test func pinnedRootAndOrphanKeepVerifiedJumpAfterPollPublishes() throws {
        var rendered = LiveSourceVisibility(active: [.antigravity])
        rendered.select(all, at: base)
        var published = rendered
        published.didPublish(through: rendered.generation)
        #expect(rendered != published)
        let orphanRows = [session(.waiting, key: worker)]
        let orphan = resolve(orphanRows, state: .running, turn: "one")
        for (key, resolution) in [(root, resolve([session(.waiting)])), (worker, orphan)] {
            let row = LiveRowKey.root(key)
            let p = LiveProjection.buildPilaV41(resolution: resolution, labels: [:], doneUnseenKeys: [], filter: .done)
            #expect(p.pilaAttentionKeys == [row] && p.orderedRowKeys == [row])
            let click = PilaRowActivation(row: row, projection: p, epoch: 1, visibility: rendered)
            let event = try #require(click.event(in: p, resolution: resolution, enabled: all, epoch: 1,
                                                  current: published, expanded: nil))
            var deck = SessionDeckState(filter: .done)
            #expect(SessionDeckMachine.reduce(&deck, event: event) == [.jumpToSessionKey(key)])
            #expect(deck.filter == .done && deck.selectedRowKey == row)
            #expect(click.event(in: p, resolution: resolution, enabled: all, epoch: 2, current: published, expanded: nil) == nil)
            if key == worker {
                #expect(click.fingerprint?.key == job)
                for stale in [resolve(orphanRows, state: .running, round: 3), resolve(orphanRows, state: .running, turn: "two")] {
                    let next = LiveProjection.buildPilaV41(resolution: stale, labels: [:], doneUnseenKeys: [], filter: .done)
                    #expect(click.event(in: next, resolution: stale, enabled: all, epoch: 1, current: published, expanded: nil) == nil)
                }
            }
        }
    }

    @Test func urgentChildAndFilteredRelayTargetActualVisibleRow() throws {
        var tracker = LiveWaitTracker()
        let waiting = resolve([session(.busy), session(.waiting, key: worker)], state: .running)
        var tracked = DelegationResolution.empty
        for offset in stride(from: 0, through: 180, by: 6) {
            tracked = poll(&tracker, waiting, Double(offset))
        }
        for sources in [all, [.antigravity], [.codex]] {
            let target = try #require(preview(tracked, sources: sources))
            #expect(target.title == "Radar review")
            #expect(target.status == "R2 · CONFIRM · ≥3m")
            #expect(target.urgent)
            #expect(target.route.key == .delegation(job))
            guard case .reveal(let fp, let parent) = target.route else {
                Issue.record("Urgent delegation must reveal its own drawer")
                return
            }
            #expect(parent == (sources.contains(.antigravity) ? root : nil))
            #expect(fp.sourceAuthEpoch == 1)
            let visibility = LiveSourceVisibility(active: sources)
            let request = PilaPreviewReveal(fingerprint: fp, parent: parent, visibility: visibility, filter: .all)
            let projection = LiveProjection.build(resolution: tracked, labels: [:], doneUnseenKeys: [],
                                                  filter: .all, activeSources: sources, visualMode: .pila)
            let event = try #require(request.event(in: projection, resolution: tracked, enabled: all,
                                                   epoch: 1, current: visibility))
            let wrongParent = PilaPreviewReveal(fingerprint: fp, parent: worker, visibility: visibility, filter: .all)
            #expect(wrongParent.event(in: projection, resolution: tracked, enabled: all, epoch: 1, current: visibility) == nil)
            var deck = SessionDeckState()
            let effects = SessionDeckMachine.reduce(&deck, event: event)
            #expect(deck.selectedRowKey == .delegation(job))
            #expect(deck.expandedDetailKey == job)
            #expect(effects == [.revealRow(.delegation(job))])
            #expect(preview(tracked, sources: sources, epoch: 2)?.route != target.route)
        }
        let next = resolve([session(.busy), session(.waiting, key: worker)], state: .running, round: 3)
        #expect(preview(next)?.route != preview(tracked)?.route)
        #expect(preview(tracked, filter: .running)?.route.key == .delegation(job))
        #expect(preview(tracked, sources: [.claudeCode]) == nil)
    }

    @Test func doneFilterKeepsOneVerifiedWaitingChild() throws {
        let rows = [session(.busy), session(.waiting, key: worker)]
        let resolution = resolve(rows, state: .running, turn: "one")
        let key = LiveRowKey.delegation(job)
        for active in [all, [.antigravity], [.codex]] {
            let scope = LiveSourceVisibility(active: active)
            let p = LiveProjection.buildPilaV41(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                                 filter: .done, activeSources: active)
            #expect(p == LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                              filter: .done, activeSources: active, visualMode: .pila))
            #expect(p.orderedRowKeys == [key] && p.pilaAttentionKeys == [key])
            #expect(p.workspaceSections.isEmpty && p.visibleRootKeys.isEmpty)
            #expect(p.visibleDelegationKeys == [job] && p.delegationByKey[job] == resolution.itemByKey[job])
            #expect(p.parentKeyByRowKey[key] == root && p.passthroughByKey[job]?.parentSessionKey == root)
            #expect(p.passthroughByKey[job]?.item.childSource.badgeCode == "CDX")
            #expect(p.layoutSignature.pilaListHeightPt == 120)
            let target = try #require(preview(resolution, sources: active, filter: .done))
            guard case .reveal(let fp, let owner) = target.route else {
                Issue.record("Expected urgent reveal")
                return
            }
            #expect(owner == nil && fp.parentSessionKey == root)
            let reveal = PilaPreviewReveal(fingerprint: fp, parent: owner, visibility: scope, filter: .done)
            let click = PilaRowActivation(row: key, projection: p, epoch: 1, visibility: scope)
            let event = try #require(click.event(in: p, resolution: resolution, enabled: all, epoch: 1,
                                                  current: scope, expanded: nil))
            #expect(event == reveal.event(in: p, resolution: resolution, enabled: all, epoch: 1, current: scope))
            var deck = SessionDeckState(filter: .done)
            #expect(SessionDeckMachine.reduce(&deck, event: event) == [.revealRow(key)])
            #expect(deck.selectedRowKey == key && deck.expandedDetailKey == job && deck.filter == .done)
            let close = try #require(click.event(in: p, resolution: resolution, enabled: all, epoch: 1,
                                                  current: scope, expanded: job))
            SessionDeckMachine.reduce(&deck, event: close)
            #expect(deck.expandedDetailKey == nil && deck.filter == .done)
            #expect(click.event(in: p, resolution: resolution, enabled: all, epoch: 2, current: scope, expanded: nil) == nil)
            #expect(reveal.event(in: p, resolution: resolution, enabled: all, epoch: 2, current: scope) == nil)
            for stale in [resolve(rows, state: .running, round: 3), resolve(rows, state: .running, turn: "two")] {
                let latest = LiveProjection.buildPilaV41(resolution: stale, labels: [:], doneUnseenKeys: [],
                                                         filter: .done, activeSources: active)
                #expect(click.event(in: latest, resolution: stale, enabled: all, epoch: 1, current: scope, expanded: nil) == nil)
                #expect(reveal.event(in: latest, resolution: stale, enabled: all, epoch: 1, current: scope) == nil)
            }
        }
        #expect(preview(resolution, sources: [.claudeCode], filter: .done) == nil)
    }

    @Test func stalePreviewCannotExpandOrClearTheLiveFilter() throws {
        let rows = [session(.busy), session(.waiting, key: worker)]
        let original = resolve(rows, state: .running, turn: "one")
        let scope = LiveSourceVisibility(active: all)
        let rendered = try #require(preview(original, filter: .waiting))
        guard case .reveal(let fp, let parent) = rendered.route else {
            Issue.record("Expected urgent child")
            return
        }
        let request = PilaPreviewReveal(fingerprint: fp, parent: parent, visibility: scope, filter: .waiting)
        func click(_ latest: DelegationResolution, epoch: UInt64 = 1, enabled: Set<AgentSource>? = nil,
                   current: LiveSourceVisibility? = nil, filter: SessionStatusFilter = .waiting) -> SessionDeckState {
            var deck = SessionDeckState(filter: filter)
            let visible = current ?? scope
            let projection = LiveProjection.build(resolution: latest, labels: [:], doneUnseenKeys: [],
                                                  filter: filter, activeSources: visible.active, visualMode: .pila)
            if let event = request.event(in: projection, resolution: latest, enabled: enabled ?? all,
                                         epoch: epoch, current: visible) {
                SessionDeckMachine.reduce(&deck, event: event)
            }
            return deck
        }
        let unchanged = SessionDeckState(filter: .waiting)
        #expect(click(original).expandedDetailKey == job)
        #expect(click(original).filter == .waiting)
        #expect(click(original, epoch: 2) == unchanged)
        #expect(click(original, enabled: [.antigravity]) == unchanged)
        #expect(click(original, filter: .running) == SessionDeckState(filter: .running))
        #expect(click(.empty) == unchanged)
        #expect(click(resolve(rows, state: .running, round: 3, turn: "one")) == unchanged)
        #expect(click(resolve(rows, state: .running, turn: "two")) == unchanged)
        var toggled = scope
        toggled.select([.codex], at: base + 1)
        #expect(click(original, current: toggled) == unchanged)
        toggled.select(all, at: base + 2)
        #expect(click(original, current: toggled) == unchanged)
    }

    @Test func orphanAndOrdinaryRelayKeepOriginalRoutes() throws {
        let orphan = resolve([session(.waiting, key: worker)], state: .running)
        #expect(preview(orphan)?.route == .root(worker))
        let running = resolve([session(.busy), session(.busy, key: worker)], state: .running)
        let relay = try #require(preview(running, sources: [.codex]))
        guard case .activate(let fp) = relay.route else {
            Issue.record("Ordinary relay must retain activation")
            return
        }
        #expect(fp.key == job)
        #expect(!relay.urgent)
    }

    @Test func distinctLabelsAndNoAgeOnFaults() {
        let age = EvidencedWaitOrigin(startedAt: base, evidence: .transition).measured(at: base + 60)
        let cases: [(DelegatedChildUrgency, SessionWaitReason?, String?, String)] = [
            (.waiting, .needsConfirmation, nil, "CONFIRM · 1m"),
            (.waiting, .needsInput, "request_user_input", "INPUT · 1m"),
            (.waiting, .needsConfirmation, "run_command", "WAIT · CMD · 1m"),
            (.waiting, nil, nil, "WAIT · 1m"), (.stalled, nil, nil, "STALLED"), (.error, nil, nil, "ERR")
        ]
        for (urgency, reason, tool, label) in cases {
            let item = DelegationItem(key: job, childSource: .codex, round: 2, state: .running,
                                      kind: .matchedLive, urgency: urgency, waitingToolName: tool, waitReason: reason)
            #expect(PilaLiveAlert.child(item)?.label(loc, origin: age) == label)
        }
    }

    @Test func mismatchedVisibleRoundOrScopeCannotReveal() {
        let parent = session(.busy)
        let malformed = DelegationItem(key: job, parentSessionKey: root, childSource: .codex, round: 3,
                                       state: .running, kind: .matchedLive, urgency: .waiting)
        let resolution = DelegationResolution(sessions: [parent], delegationsByParent: [root: [malformed]])
        #expect(preview(resolution) == nil)
        let valid = resolve([parent], state: .needParentInput)
        let projection = LiveProjection.build(resolution: valid, labels: [:], doneUnseenKeys: [],
                                              filter: .all, activeSources: [.antigravity], visualMode: .pila)
        let input = PilaLivePathInput(projection: projection)
        #expect(input.primaryPreview(sourceAuthEpoch: 1, activeSources: [.codex], loc: loc) == nil)
        #expect(preview(valid)?.status == "R2 · INPUT")
        #expect(preview(valid)?.title == "Manifest task")
    }

    @Test func sameRawIdDoesNotShareWaitHistoryAcrossSources() {
        var tracker = LiveWaitTracker()
        let other = SessionKey(source: .claudeCode, rawId: root.rawId)
        _ = poll(&tracker, resolve([session(.waiting), session(.busy, key: other)]), 0)
        let result = poll(&tracker, resolve([session(.waiting), session(.waiting, key: other)]), 6)
        #expect(result.originalParentStates[root]?.waitOrigin?.evidence == .observed)
        #expect(result.originalParentStates[other]?.waitOrigin?.evidence == .transition)
    }

    @Test func bootUsesTurnStartOnly() {
        let start = Date(timeIntervalSince1970: base)
        let ready = start.addingTimeInterval(1.8)
        let timing = DelegationTimings(spawnedAt: start, turnStartedAt: ready, firstEventAt: start.addingTimeInterval(8))
        #expect(timing.pilaBootDuration == "1.8s")
        #expect(DelegationTimings(spawnedAt: start, turnStartedAt: start).pilaBootDuration == "0.0s")
        #expect(DelegationTimings(spawnedAt: ready, turnStartedAt: start).pilaBootDuration == nil)
        #expect(DelegationTimings(spawnedAt: start, firstEventAt: ready).pilaBootDuration == nil)
        #expect(DelegationTimings(turnStartedAt: ready).pilaBootDuration == nil)
        for invalid in [Double.nan, .infinity, -.infinity] {
            let bad = Date(timeIntervalSince1970: invalid)
            #expect(DelegationTimings(spawnedAt: start, turnStartedAt: bad).pilaBootDuration == nil)
        }
    }
}
