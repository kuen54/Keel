import Foundation
import Testing
@testable import KeelCore

struct KeelLiveTests {
    let all = Set(AgentSource.allCases)
    let parent = SessionInfo(pid: 1, sessionId: "parent", cwd: "/repo", status: .busy)

    func relay(_ id: String, _ urgency: DelegatedChildUrgency = .none, to source: AgentSource = .codex,
               finished: Bool = false) -> DelegationItem {
        let waiting = urgency == .waiting
        let failed = urgency == .error
        return DelegationItem(
            key: .init(childSource: source, jobId: id, round: 1), parentSessionKey: parent.sessionKey,
            childSessionKey: .init(source: source, rawId: id), manifestThreadId: "thread-" + id,
            childSource: source, round: 1,
            state: finished ? .done : waiting ? .needParentInput : failed ? .failed : .running,
            kind: waiting ? .needParentInput : failed ? .faultRecord : .matchedLive, urgency: urgency,
            actionCapability: waiting ? .jumpParent : .none)
    }

    func resolution(_ children: [DelegationItem], other: [SessionInfo] = []) -> DelegationResolution {
        .init(sessions: [parent] + other, originalParentStates: [parent.sessionKey: .init(status: .idle)],
              delegationsByParent: [parent.sessionKey: children],
              itemByKey: Dictionary(uniqueKeysWithValues: children.map { ($0.key, $0) }))
    }

    @Test func indicators() throws {
        let wait = SessionInfo(pid: 2, sessionId: "wait", cwd: "/repo", status: .waiting, source: .claudeCode)
        let err = SessionInfo(pid: 3, sessionId: "err", cwd: "/repo", status: .idle, hasError: true, source: .codex)
        let snapshot = AgentLiveStatusResolver.build(resolution: .init(sessions: [parent, wait, err]),
            doneUnseenKeys: [parent.sessionKey, wait.sessionKey, err.sessionKey], enabledSources: all)
        #expect(snapshot.anyBusy && snapshot.anyDoneUnseen && snapshot.anyError && snapshot.anyWaiting)
        #expect(snapshot.indicators[.antigravity]?.isBusy == true)
        #expect(snapshot.indicators[.antigravity]?.dot == .doneUnseenGreen)
        #expect(snapshot.indicators[.claudeCode]?.dot == .waitingAmber)
        #expect(snapshot.indicators[.codex]?.dot == .errorRed)
        #expect(snapshot.keelDot == .errorRed)

        let children = [relay("cc", to: .claudeCode), relay("b"), relay("a"), relay("w", .waiting), relay("f", .error)]
        let result = AgentLiveStatusResolver.build(resolution: resolution(children),
            doneUnseenKeys: [.init(source: .codex, rawId: "done")], enabledSources: all)
        let owner = try #require(result.indicators[.antigravity])
        #expect(!owner.isBusy && owner.dot == .none)
        #expect(owner.activeRelayTargets == [.codex, .claudeCode])
        #expect(result.activeRelayEdges == [.init(from: .antigravity, to: .codex), .init(from: .antigravity, to: .claudeCode)])
        let codex = try #require(result.indicators[.codex])
        #expect(codex.isBusy && codex.isWaiting && codex.hasError && codex.hasDoneUnseen && codex.dot == .errorRed)
        let disabled = AgentLiveStatusResolver.build(resolution: resolution(children), doneUnseenKeys: [wait.sessionKey],
                                                     enabledSources: [.codex])
        #expect(disabled.activeRelayEdges.isEmpty && disabled.indicators.count == 1 && !disabled.anyDoneUnseen)
        #expect(disabled.anyBusy)
        let orphan = DelegationResolution(sessions: [err], originalParentStates: [err.sessionKey: .init(status: .busy)],
                                          orphanBySessionKey: [err.sessionKey: relay("err", .error)])
        let reconciled = AgentLiveStatusResolver.build(resolution: orphan, doneUnseenKeys: [], enabledSources: all)
        #expect(!reconciled.anyBusy && reconciled.anyError)
    }

    @Test func motion() {
        let modes: [(GlyphVisualKind, GlyphMotionMode)] = [(.keel, .keelRelayPulse), (.agent(.antigravity), .agySheen),
            (.agent(.codex), .codexSpin), (.agent(.claudeCode), .claudeRadiate)]
        for (kind, mode) in modes {
            for reduced in [false, true] {
                for busy in [false, true] {
                    let visual = GlyphVisualState.resolve(kind: kind, isBusy: busy, dot: .waitingAmber,
                                                          reduceMotion: reduced, isActive: false)
                    #expect(visual.mode == (busy ? (reduced ? .reducedBreathe : mode) : .idle))
                    #expect(visual.isDimmed == (kind != .keel))
                    #expect(visual.dot == .waitingAmber)
                }
            }
        }
    }

    @Test func relayOnlyWorkspaceOrder() {
        let owner = SessionInfo(pid: 1, sessionId: "parent", cwd: "/repo", status: .idle)
        let idle = SessionInfo(pid: 2, sessionId: "idle", cwd: "/aaa", status: .idle, source: .codex)
        func child(_ id: String, _ start: Double?, _ source: AgentSource = .codex, round: Int = 1) -> DelegationItem {
            .init(key: .init(childSource: source, jobId: id, round: round), parentSessionKey: owner.sessionKey,
                  childSource: source, round: round, state: .running, kind: .matchedLive, urgency: .none, startedAt: start)
        }
        let ordered = [child("early", 1), child("z", 2, .claudeCode), child("a", 2),
                       child("a", 2, round: 2), child("b", 2), child("absent", nil)]
        let refreshed = SessionInfo(pid: 1, sessionId: "parent", cwd: "/repo", status: .busy, updatedAt: 100)
        for (snapshot, children) in [(owner, ordered), (refreshed, Array(ordered.reversed()))] {
            let input = DelegationResolution(sessions: [idle, snapshot], delegationsByParent: [owner.sessionKey: children])
            let projection = LiveProjection.build(resolution: input, labels: [:], doneUnseenKeys: [],
                                                  filter: .all, activeSources: [.codex, .claudeCode])
            #expect(projection.workspaceSections.map(\.cwd) == ["/repo", "/aaa"])
            #expect(projection.workspaceSections.first?.passthroughRows.map(\.id) == ordered.map(\.key))
        }
    }

    @Test func passthrough() throws {
        let run = relay("run"), wait = relay("waiting", .waiting), error = relay("error", .error)
        let session = SessionInfo(pid: 2, sessionId: "cdx", cwd: "/repo", status: .idle, source: .codex)
        let input = resolution([run, wait, error, relay("finished", finished: true), relay("cc", to: .claudeCode)], other: [session])
        func project(_ filter: SessionStatusFilter, _ active: Set<AgentSource> = [.codex]) -> LiveProjection {
            .build(resolution: input, labels: ["/repo": "Work"], doneUnseenKeys: [session.sessionKey],
                   filter: filter, expandedDetailKey: run.key, activeSources: active)
        }
        let p = project(.all)
        let row = try #require(p.passthroughByKey[run.key])
        #expect(row.viaSource == .antigravity && row.parentSessionKey == parent.sessionKey)
        #expect(row.workspaceLabel == "Work" && row.parentSession == parent)
        #expect(row.rowKey == .delegation(run.key))
        #expect(p.parentKeyByRowKey[row.rowKey] == parent.sessionKey)
        #expect(p.filterCounts == LiveFilterCounts(all: 4, running: 1, waiting: 2, done: 1))
        #expect(p.filteredLiveCount == 4 && p.visibleRootKeys == [session.sessionKey])
        #expect(p.workspaceSections.count == 1 && p.workspaceSections.first?.passthroughRows == [row])
        #expect(p.attentionPassthroughRows.map(\.id) == [error.key, wait.key])
        #expect(p.orderedRowKeys == [.delegation(error.key), .delegation(wait.key), .root(session.sessionKey), row.rowKey])
        #expect(p.visibleDelegationKeys == [error.key, wait.key, run.key])
        #expect(p.radarInteractiveKeys.contains(run.childSessionKey!))
        #expect(!p.radarInteractiveKeys.contains(parent.sessionKey))
        #expect(p.radarNodeToVisibleRow[run.childSessionKey!] == row.rowKey)
        #expect(p.layoutSignature.childRowBucket == 3 && p.layoutSignature.hasExpandedDetail)
        #expect(p.layoutSignature.sectionBucket == 2 && p.layoutSignature.parentRowBucket == 1)
        let running = project(.running)
        #expect(running.filteredLiveCount == 4 && running.orderedRowKeys == [row.rowKey])
        #expect(!running.layoutSignature.isEmpty && running.visibleRootKeys.isEmpty)
        #expect(project(.waiting).orderedRowKeys == [.delegation(error.key), .delegation(wait.key)])
        #expect(project(.done).orderedRowKeys == [.root(session.sessionKey)])
        #expect(project(.all, []).orderedRowKeys.isEmpty)
        let tree = project(.all, [.antigravity])
        #expect(tree.filteredLiveCount == 1 && tree.passthroughByKey.isEmpty)
        #expect(tree.orderedRowKeys.contains(row.rowKey))
        #expect(tree.rootGroupByKey[parent.sessionKey]?.allChildren.count == 5)

        var deck = SessionDeckState()
        SessionDeckMachine.reduce(&deck, event: .activateRow(row.rowKey, projection: p))
        SessionDeckMachine.reduce(&deck, event: .setHoveredRow(row.rowKey, projection: p))
        SessionDeckMachine.reduce(&deck, event: .syncProjection(tree))
        #expect(deck.selectedRowKey == row.rowKey && deck.hoveredRowKey == row.rowKey)
        #expect(deck.expandedDetailKey == run.key)
        SessionDeckMachine.reduce(&deck, event: .syncProjection(p))
        SessionDeckMachine.reduce(&deck, event: .toggleDetail(run.key, projection: p))
        #expect(deck.expandedDetailKey == nil && deck.selectedRowKey == row.rowKey)
        let parentAction = SessionDeckMachine.reduce(&deck, event: .requestDelegationAction(wait.key, projection: p))
        #expect(parentAction == [.focusDelegationParent(fingerprint: wait.actionFingerprint)])
        let item = try #require(p.delegationByKey[run.key])
        #expect(item.rowAction(codexAvailable: true) == .codex)
        let url = SessionLogic.verifiedCodexThreadURL(key: item.key, fingerprint: .init(item: item, sourceAuthEpoch: 1),
            currentResolution: input, enabledSources: all, sourceAuthEpoch: 1)
        #expect(url?.absoluteString == "codex://threads/thread-run")
        let replay = SessionDeckMachine.reduce(&deck, event: .requestDelegationReplay(run.key, projection: p))
        #expect(replay == [.openBlackBoxForDelegation(fingerprint: run.actionFingerprint)])
        #expect(deck.mode == .live)
    }

    @Test func collapsedScopeUsesOnlyEnabledSourcesWithData() {
        let pair: Set<AgentSource> = [.antigravity, .codex]
        func badge(_ active: Set<AgentSource>, data: Set<AgentSource>?,
                   limit: Int = 2) -> CollapsedScopeBadge {
            .resolve(activeSources: active, enabledSources: all, maxInlineIcons: limit, sourcesWithData: data)
        }
        #expect(badge(pair, data: nil) == .icons([.antigravity, .codex]))
        #expect(badge(pair, data: []) == .icons([.antigravity, .codex]))
        #expect(CollapsedScopeBadge.resolve(activeSources: [.codex], enabledSources: pair,
                                            sourcesWithData: [.claudeCode]) == .icons([.codex]))
        #expect(CollapsedScopeBadge.resolve(activeSources: [.codex], enabledSources: pair,
                                            sourcesWithData: [.codex, .claudeCode]) == .none)
        #expect(badge(pair, data: pair) == .none)
        #expect(badge(pair, data: [.codex], limit: 1) == .none)
        #expect(badge([.codex], data: [.codex]) == .none)
        #expect(badge([.codex], data: pair) == .icons([.codex]))
        #expect(badge([.claudeCode], data: pair) == .icons([.claudeCode]))
        #expect(badge(pair, data: all, limit: 1) == .fraction(selected: 2, total: 3))
    }

    @Test func alertsAndScope() {
        func badge(_ active: Set<AgentSource>, limit: Int = 2) -> CollapsedScopeBadge {
            .resolve(activeSources: active, enabledSources: all, maxInlineIcons: limit)
        }
        #expect(badge(all, limit: 1) == .none)
        #expect(badge([]) == .none)
        #expect(CollapsedScopeBadge.resolve(activeSources: all, enabledSources: [.codex]) == .none)
        #expect(badge([.claudeCode]) == .icons([.claudeCode]))
        #expect(badge([.claudeCode, .codex]) == .icons([.codex, .claudeCode]))
        #expect(badge([.claudeCode, .codex], limit: 1) == .fraction(selected: 2, total: 3))
        #expect(badge([.codex], limit: 0) == .fraction(selected: 1, total: 3))
        let state = DataSourceSelectionState(enabledSources: all, activeSources: [.antigravity])
        let waiting = SessionInfo(pid: 2, sessionId: "cc", cwd: "/repo", status: .waiting, source: .claudeCode)
        let error = SessionInfo(pid: 3, sessionId: "err", cwd: "/repo", status: .idle, hasError: true, source: .claudeCode)
        let input = resolution([relay("f", .error), relay("w", .waiting)], other: [waiting, error])
        let snapshots = NotchLiveWingMachine.alertSnapshots(from: input, labels: [:], doneUnseenKeys: [],
                                                             enabledSources: state.enabledSources)
        let alerts = snapshots.flatMap(\.alertCandidates)
        #expect(alerts.contains { $0.triggerSource == .codex && $0.reason == .childError })
        #expect(alerts.contains { $0.triggerSource == .codex && $0.reason == .childInput })
        #expect(alerts.contains { $0.triggerSource == .claudeCode && $0.reason == .parentInput })
        #expect(alerts.contains { $0.triggerSource == .claudeCode && $0.reason == .parentError })
        let muted = NotchLiveWingMachine.alertSnapshots(from: input, labels: [:], doneUnseenKeys: [],
                                                        enabledSources: [.antigravity])
        #expect(muted.flatMap(\.alertCandidates).isEmpty)
        let child = NotchLiveWingMachine.alertSnapshots(from: input, labels: [:], doneUnseenKeys: [], enabledSources: [.codex])
        #expect(child.first?.triggerSource == .codex && child.count == 1)
    }

    @Test func replayScope() {
        func mission(_ source: AgentSource, _ children: Set<AgentSource> = []) -> ReplayMissionSummary {
            .init(id: source.rawValue, title: "", workspaceLabel: "", topology: .solo, startedAt: 1, lastActiveAt: 2,
                  durationSec: 1, trackCount: 1, stepCount: 2, isLive: false, source: source, delegatedSources: children)
        }
        let a = mission(.antigravity, [.codex]), b = mission(.claudeCode), c = mission(.codex)
        #expect(ReplayLogic.filterMissions([a, b, c], activeSources: [.codex]) == [a, c])
        #expect(ReplayLogic.filterMissions([a, b, c], activeSources: [.antigravity, .codex]) == [a, c])
        #expect(ReplayLogic.filterMissions([a, b, c], activeSources: []) == [])
    }
}
