import Foundation
import Testing
@testable import KeelCore

extension PilaPrimitivesTests {
    @Test("Path and relay share a title and display each distinct detail once")
    func delegationDisplay() throws {
        let root = SessionInfo(pid: 1, sessionId: "parent", cwd: "/repo", status: .busy)
        let child = SessionKey(source: .codex, rawId: "child")
        func check(snapshot: String? = nil, title: String? = nil, activity: String? = nil, job: String = "job",
                   error: String? = nil, tool: String? = nil, phase: String? = nil,
                   expectedTitle: String, detail: String? = nil) throws {
            let item = DelegationItem(key: .init(childSource: .codex, jobId: job, round: 100),
                parentSessionKey: root.sessionKey, childSessionKey: child, childSource: .codex, round: 100,
                state: .running, kind: .syntheticActive, urgency: .none, waitingToolName: tool, title: title,
                liveActivity: activity, errorSummary: error, phase: phase)
            let resolution = DelegationResolution(sessions: [root], delegationsByParent: [root.sessionKey: [item]])
            let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                                  filter: .all, visualMode: .pila)
            let input = PilaLivePathInput(projection: projection, titlesByKey: snapshot.map { [child: $0] } ?? [:])
            let path = PilaLivePathLayout.build(input: input)
            let node = try #require(path.visibleNodes.first { $0.rowKey == .delegation(item.key) })
            let row = input.delegationDisplay(for: item)
            #expect(node.title == row.title)
            #expect(row.title == expectedTitle)
            #expect(row.detail == detail)
        }
        try check(snapshot: " Snapshot ", title: "Radar review", activity: "Edit the radar layout",
                  expectedTitle: "Snapshot", detail: "Edit the radar layout")
        try check(snapshot: " ", title: "Radar review", activity: "Edit the radar layout",
                  expectedTitle: "Radar review", detail: "Edit the radar layout")
        try check(title: "Radar review", activity: " Radar review ", expectedTitle: "Radar review")
        try check(activity: "Edit", expectedTitle: "Edit")
        try check(error: "Error", tool: "Tool", expectedTitle: "job", detail: "Error · Tool")
        try check(activity: "EDIT", phase: "editing_files", expectedTitle: "EDIT")
        try check(job: "", phase: "thinking", expectedTitle: AgentSource.codex.displayName, detail: "THINK")
    }

    @Test("Path keeps qualified identities, selected overflow, relay pass-through and a single accent")
    func live() throws {
        func root(_ id: String, _ status: SessionStatus, source: AgentSource = .antigravity,
                  error: Bool = false) -> SessionInfo {
            .init(pid: 1, sessionId: id, cwd: "/same", status: status, hasError: error, source: source)
        }
        let roots = [root("same", .busy), root("same", .busy, source: .codex), root("err", .idle, error: true),
                     root("wait", .waiting), root("idle", .idle), root("done", .idle)]
        let parent = roots[0].sessionKey
        let child = DelegationItem(key: .init(childSource: .codex, jobId: "job", round: 1),
                                   parentSessionKey: parent, childSource: .codex, round: 1,
                                   state: .running, kind: .syntheticActive, urgency: .none)
        func path(_ sessions: [SessionInfo], selection: LiveRowKey? = nil,
                  sources: Set<AgentSource> = Set(AgentSource.allCases)) -> PilaLivePathLayout {
            let resolution = DelegationResolution(sessions: sessions, delegationsByParent: [parent: [child]])
            let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [roots[5].sessionKey],
                                                  filter: .all, activeSources: sources, visualMode: .pila)
            return .build(input: .init(projection: projection, selectedRowKey: selection, titlesByKey: [parent: "Snapshot title"]))
        }
        let layout = path(roots)
        #expect(layout == path(roots.reversed()))
        #expect(layout.totalCandidateCount == 7 && layout.overflowCount == 2)
        #expect(layout.visibleNodes.map(\.statusTone) == [.error, .waiting, .running, .running, .running])
        #expect(layout.visibleNodes.map(\.indexLabel) == ["01", "02", "03", "04", "05"])
        #expect(layout.visibleNodes[2].rowKey == .root(parent))
        #expect(layout.visibleNodes[2].title == "Snapshot title")
        #expect(layout.visibleNodes[3].title == "same")
        #expect(layout.visibleNodes[3].rowKey == .root(roots[1].sessionKey))
        #expect(layout.primaryAccentTone == .error)
        let relay = path(roots, sources: [.codex])
        #expect(relay.totalCandidateCount == 2)
        #expect(relay.visibleNodes.last?.identity == .delegation(delegationKey: child.key,
                                                               parentSessionKey: parent, childSessionKey: nil))
        for root in roots {
            let pinned = path(roots, selection: .root(root.sessionKey))
            #expect(pinned.visibleNodes.count == 5)
            #expect(pinned.visibleNodes.filter(\.isSelected).map(\.rowKey) == [.root(root.sessionKey)])
            #expect(pinned.visibleNodes.filter(\.isPrimaryAccent).count == 1)
            if root.status == .busy { #expect(pinned.primaryAccentTone == .running) }
            if root.sessionId == "done" || root.sessionId == "idle" {
                #expect(pinned.visibleNodes.last?.isSelected == true)
                #expect(pinned.primaryAccentTone == .error)
            }
        }
        #expect(path([roots[4]]).primaryAccentTone == nil)
        #expect(path([]).visibleNodes.isEmpty)
        let pinnedChild = path(roots + [root("extra", .busy)], selection: .delegation(child.key))
        #expect(pinnedChild.visibleNodes.last?.rowKey == .delegation(child.key))
        #expect(pinnedChild.visibleNodes.last?.isSelected == true)
        #expect(pinnedChild.visibleNodes.filter(\.isPrimaryAccent).map(\.rowKey) == [.delegation(child.key)])
        #expect(pinnedChild.overflowCount == 3)
        let quiet = path([roots[4], roots[5]])
        #expect(quiet.visibleNodes.map(\.statusTone) == [.done, .idle])
        #expect(quiet.visibleNodes.allSatisfy { !$0.isPrimaryAccent })
        #expect(layout.visibleNodes.allSatisfy { (0.12...0.88).contains($0.xNorm) && (0.14...0.86).contains($0.yNorm) })
        let dots = layout.halftoneGrid(cols: 41, rows: 33)
        #expect(dots.count == 41 * 33)
        #expect(dots.first?.xNorm == 0 && dots.first?.yNorm == 0)
        #expect(dots.last?.xNorm == 1 && dots.last?.yNorm == 1)
        #expect(dots.allSatisfy { (0...1).contains($0.density) && $0.radiusNorm > 0 })
        #expect(try #require(dots.map(\.density).max()) > 0.95)
    }

    @Test("Contact bridge has tangent handles, calibrated waist and finite fallback")
    func contact() throws {
        let g = PilaMetaballGeometry.solve()
        let mean = (g.r1 + g.r2) / 2
        #expect(abs(hypot(g.center1.x - g.center2.x, g.center1.y - g.center2.y) / mean - 3.65) < 1e-12)
        #expect(abs(g.halfNeck / mean - 0.36) < 1e-12)
        #expect(abs(g.holeRadius1 / g.r1 - 0.13) < 1e-12)
        #expect(abs(g.holeRadius2 / g.r2 - 0.13) < 1e-12)
        let upper = try #require(g.upper)
        let lower = try #require(g.lower)
        func midpoint(_ curve: PilaMetaballGeometry.Cubic) -> PilaPoint2D {
            .init(x: (curve.start.x + 3 * curve.control1.x + 3 * curve.control2.x + curve.end.x) / 8,
                  y: (curve.start.y + 3 * curve.control1.y + 3 * curve.control2.y + curve.end.y) / 8)
        }
        let a = midpoint(upper), b = midpoint(lower)
        #expect(abs(hypot(a.x - b.x, a.y - b.y) - 2 * g.halfNeck) < 1e-12)
        for curve in [upper, lower] {
            for (center, point, control) in [(g.center1, curve.start, curve.control1), (g.center2, curve.end, curve.control2)] {
                let dot = (point.x - center.x) * (control.x - point.x) + (point.y - center.y) * (control.y - point.y)
                #expect(abs(dot) < 1e-10)
            }
        }
        for ratio in [0, 1, 2, 100, Double.infinity, .nan, .greatestFiniteMagnitude] {
            let fallback = PilaMetaballGeometry.solve(.init(distanceRatio: ratio))
            #expect(!fallback.hasBridge)
            #expect(fallback.distance.isFinite && fallback.center1.x.isFinite && fallback.center2.y.isFinite)
        }
    }
}

extension PilaFoundationTests {
    @Test func throughput() {
        func bars(_ samples: [Double], working: Bool = true, thinking: Bool = false, current: Double = 22) -> PilaThroughputBarsLayout {
            .build(snapshot: .init(currentTPS: current, peakTPS: 22, perSessionTPS: [:], sparkline: samples,
                                   isWorking: working, shouldShowInNotch: !thinking, thinkingSessionCount: thinking ? 1 : 0),
                   isFilteredScope: true)
        }
        let samples = (1...22).map(Double.init)
        let live = bars(samples)
        #expect(live.isFilteredScope && live.isObserved)
        #expect(live.bars.count == 20 && live.bars.first?.tps == 3)
        #expect(live.frontierIndex == 19 && live.bars.filter(\.isFrontier).count == 1)
        #expect(live.bars.last?.heightFraction == 1)
        #expect(bars([4, 0]).frontierIndex == nil)
        #expect(bars(samples, thinking: true).isPrefillThinking)
        for paused in [bars(samples, working: false), bars(samples, thinking: true), bars(samples, current: 0)] {
            #expect(paused.frontierIndex == nil && paused.bars.allSatisfy { !$0.isFrontier })
            #expect(paused.bars.map(\.heightFraction) == live.bars.map(\.heightFraction))
            #expect(paused.geometryDigest == live.geometryDigest)
        }
        for empty in [bars([]), bars([.nan, -1]), .build(snapshot: .idle)] {
            #expect(empty.frontierIndex == nil)
            #expect(empty.bars.allSatisfy { !$0.isFrontier && $0.heightFraction == 0 })
            #expect(empty.geometryDigest != live.geometryDigest)
        }
    }

    @Test("Real tracker idle keeps only the dimmed curve within the same Live scope")
    func trackerIdleHistory() {
        var tracker = LiveTPSTracker()
        var history = PilaSparklineHistory<String>()
        let sample = OutputTokenSample(stepIndex: 1, timestamp: 100, outputTokens: 100, durationSeconds: 2)
        let busy = tracker.update(busySessionIds: ["worker"], samplesBySession: ["worker": [sample]], now: 100)
        let live = PilaThroughputBarsLayout.build(snapshot: busy)
        #expect(live.frontierIndex != nil)
        #expect(history.update(busy.sparkline, isWorking: busy.isWorking, scopeKey: "codex/all") == busy.sparkline)

        let idle = tracker.update(busySessionIds: [], samplesBySession: [:], now: 105)
        #expect(idle == .idle && idle.sparkline.isEmpty)
        func idleCurve(_ scope: String) -> [Double] {
            history.update(idle.sparkline, isWorking: idle.isWorking, scopeKey: scope)
        }
        let curve = idleCurve("codex/all")
        let paused = PilaThroughputBarsLayout.build(snapshot: .init(currentTPS: idle.currentTPS,
            peakTPS: idle.peakTPS, perSessionTPS: idle.perSessionTPS, sparkline: curve, isWorking: idle.isWorking))
        #expect(paused.geometryDigest == live.geometryDigest && paused.isObserved)
        #expect(paused.frontierIndex == nil && paused.bars.allSatisfy { !$0.isFrontier })
        #expect(idleCurve("codex/all") == busy.sparkline)
        #expect(idleCurve("codex/waiting").isEmpty)
        #expect(idleCurve("codex/all").isEmpty)
        _ = history.update(busy.sparkline, isWorking: true, scopeKey: "codex/all")
        #expect(idleCurve("claude/all").isEmpty)
    }

    @Test func pilaLiveBudgetIsIndependentOfVisibleTopology() {
        let solo = SessionInfo(pid: 1, sessionId: "solo", cwd: "/work", status: .busy)
        let swarm = SessionInfo(pid: 2, sessionId: "swarm", cwd: "/work", status: .idle, swarmWorkerCount: 2)
        func signature(_ filter: SessionStatusFilter) -> LiveLayoutSignature {
            LiveProjection.build(resolution: .init(sessions: [solo, swarm]), labels: [:], doneUnseenKeys: [],
                                 filter: filter, visualMode: .pila, pilaContentBudget: 490).layoutSignature
        }
        let all = signature(.all), running = signature(.running)
        #expect(!all.hasAnyDelegation && all.hasPilaTopology)
        #expect(!running.hasPilaTopology)
        #expect(all.viewportHeightBucket == 0)
        #expect(running.viewportHeightBucket == all.viewportHeightBucket)
        #expect(running.pilaListHeightPt == 130)
        #expect(PilaLiveGeometry.chromeHeight(hasTopology: true) == 174)
        #expect(PilaLiveGeometry.chromeHeight(hasTopology: false) == 174)
    }

    @Test func topology() throws {
        let parent = SessionInfo(pid: 1, sessionId: "root", cwd: "/work", status: .busy)
        let other = SessionInfo(pid: 2, sessionId: "same workspace", cwd: "/work", status: .busy)
        let swarm = SessionInfo(pid: 3, sessionId: "swarm", cwd: "/work", status: .busy, swarmWorkerCount: 4)
        func strip(_ roots: [SessionInfo], _ children: [DelegationItem] = [],
                   sources: Set<AgentSource> = [.antigravity, .codex]) -> PilaTopologyStripLayout {
            let resolution = DelegationResolution(sessions: roots, delegationsByParent: [parent.sessionKey: children])
            let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                                  filter: .all, activeSources: sources, visualMode: .pila)
            let layout = PilaTopologyStripLayout.build(projection: projection)
            #expect(projection.layoutSignature.hasPilaTopology == layout.shouldShowTopology)
            return layout
        }
        #expect(!strip([parent]).shouldShowTopology)
        #expect(strip([parent, other]).tracks.isEmpty)
        let workers = try #require(strip([swarm]).tracks.first)
        #expect(workers.swarmWorkerCount == 4 && workers.branches.isEmpty)
        let child = SessionKey(source: .codex, rawId: "child")
        let items = (1...2).map { round in
            DelegationItem(key: .init(childSource: .codex, jobId: "job", round: round),
                           parentSessionKey: parent.sessionKey, childSessionKey: round == 1 ? child : nil,
                           childSource: .codex, round: round, state: .running, kind: .syntheticActive,
                           urgency: round == 1 ? .waiting : .none)
        }
        let passthrough = strip([parent], [items[0]], sources: [.codex])
        #expect(passthrough.totalActiveRoots == 1)
        #expect(passthrough.tracks.first?.isPassthroughCluster == true)
        for filtered in [false, true] {
            let layout = strip([parent, other], items, sources: filtered ? [.codex] : [.antigravity, .codex])
            let track = try #require(layout.tracks.first)
            #expect(layout.tracks.count == 1 && track.id == parent.sessionKey)
            #expect(track.isPassthroughCluster == filtered)
            #expect(track.rootRowKey == (filtered ? nil : .root(parent.sessionKey)))
            #expect(track.branches.map(\.childSessionKey) == [child, nil])
            #expect(track.branches.map(\.rowKey) == items.map { .delegation($0.key) })
            #expect(track.branches.allSatisfy { $0.isCrossSource })
        }
    }
}

@Suite("Pila v4 · LIVE and replay")
struct PilaV4LiveTests {
    private func snapshot(_ samples: [Double], current: Double = 95, working: Bool = true,
                          thinking: Bool = false) -> LiveTPSSnapshot {
        .init(currentTPS: current, peakTPS: 999, perSessionTPS: [:], sparkline: samples,
              isWorking: working, shouldShowInNotch: !thinking, thinkingSessionCount: thinking ? 1 : 0)
    }

    @Test func shapePreservingCubic() {
        for samples in [[0.0, 120, 5, 180, 0, 95], [8, 4, 2, 2, 4, 8, 10], [3, 4],
                        [10, 10, 10], [0, 1e200, 1.5e200, 0]] {
            let mist = PilaLiveHalftoneMistLayout.build(snapshot: snapshot(samples))
            #expect(mist.isActive && !mist.isFlat)
            #expect(mist.slopes.first == 0 && mist.slopes.last == 0)
            #expect(mist.slopes.allSatisfy { $0.isFinite })
            #expect(mist.interpolatedRate(atSamplePosition: -1) == samples.first)
            #expect(mist.interpolatedRate(atSamplePosition: .infinity) == samples.last)
            for i in samples.indices {
                #expect(mist.interpolatedRate(atSamplePosition: Double(i)) == samples[i])
                guard i + 1 < samples.count else { continue }
                let lo = min(samples[i], samples[i + 1]), hi = max(samples[i], samples[i + 1])
                var previous = samples[i]
                for step in 1...100 {
                    let rate = mist.interpolatedRate(atSamplePosition: Double(i) + Double(step) / 100)
                    #expect(rate >= lo && rate <= hi)
                    #expect(samples[i] < samples[i + 1] ? rate >= previous : rate <= previous)
                    previous = rate
                }
            }
        }
        let rising = PilaLiveHalftoneMistLayout.build(snapshot: snapshot([0, 2, 6]))
        #expect(rising.slopes == [0, 8.0 / 3, 0])
        #expect(abs(rising.interpolatedRate(atSamplePosition: 0.5) - 2.0 / 3) < 1e-12)
    }

    private func field(_ input: LiveTPSSnapshot) -> PilaHalftonePathLayout {
        .build(snapshot: input, width: 190, height: 136, bleed: true)
    }

    @Test func quietGuard() {
        let rates = [50.0, 100, 60]
        let flat = field(.idle)
        let idleMist = PilaLiveHalftoneMistLayout.build(snapshot: .idle)
        let neutral = idleMist.sampleGrid(width: 190, height: 136)
        #expect(!neutral.isEmpty && neutral.allSatisfy { $0.chromaticOpacity == 0 && $0.mintSpillOpacity == 0 })
        let stale = LiveTPSSnapshot(currentTPS: 60, peakTPS: 100, perSessionTPS: [:], sparkline: rates,
                                    isWorking: true, shouldShowInNotch: true, isStale: true)
        for input in [snapshot(rates, working: false), snapshot(rates, thinking: true), stale,
                      snapshot(rates, current: 0), snapshot(rates, current: .nan),
                      snapshot([]), snapshot([0, 0]), snapshot([.nan, -4, .infinity])] {
            let path = field(input)
            #expect(input.pilaStreamCandidate == nil)
            let mist = PilaLiveHalftoneMistLayout.build(snapshot: input)
            #expect(mist.isFlat && mist.frontierBeads.isEmpty)
            #expect(mist.geometryDigest == idleMist.geometryDigest)
            #expect(mist.sampleGrid(width: 190, height: 136) == neutral)
            #expect(!path.isActive && path.nodes.isEmpty)
            #expect(path.geometryDigest == flat.geometryDigest)
            #expect(path.sampleCount == min(20, input.pilaPresentation.sparkline.count))
            #expect(!path.dots.isEmpty && path.dots == flat.dots)
            #expect(path.dots.allSatisfy { $0.density == 0 && $0.diameter == 1 })
        }
    }

    @Test func samplingAndCapacity() {
        let rates = (0...24).map(Double.init)
        for n in 1...rates.count {
            let samples = Array(rates.suffix(n))
            let path = field(snapshot(samples))
            #expect(path.sampleCount == min(n, 20))
            #expect(path.nodes.count == min(n, 8))
            #expect(path.nodes.last?.x == 172)
            #expect(path.nodes.allSatisfy { (18...172).contains($0.x) && (18...118).contains($0.y) })
            // Equal TPS steps still have equal spacing after vertical recentering.
            let steps = zip(path.nodes, path.nodes.dropFirst()).map { $0.y - $1.y }
            #expect(steps.allSatisfy { $0 > 0 && abs($0 - steps[0]) < 1e-9 })
            #expect(path.geometryDigest == field(snapshot(Array(samples.suffix(8)))).geometryDigest)
        }
        let path = field(snapshot([-5, .nan, .infinity, 8]))
        #expect(Set(path.nodes.prefix(3).map(\.y)).count == 1 && path.nodes.last?.y == 18)
        #expect(path.dots.contains { $0.density > 0.7 })
        #expect(path.dots.allSatisfy { (1...4.6).contains($0.diameter) })
    }

    @Test func stableStreamAndMostSpecificAlert() throws {
        let stream = try #require(snapshot([1]).pilaStreamCandidate)
        #expect(stream == snapshot([56, 3, 99], current: 99).pilaStreamCandidate)
        #expect(stream.priority == .p2 && stream.semantic == .mint)
        #expect(stream.role == .focalLamp && stream.faceId == "live.deck.field" && stream.cardId == "live.deck")
        #expect(snapshot([42.6], current: 42.6).pilaFlowValue == "42.6 T/S")
        #expect(snapshot([0.09], current: 0.09).pilaFlowValue == "<0.1 T/S")
        let thinking = snapshot([2], thinking: true)
        #expect(thinking.pilaFlowValue == "—" && thinking.pilaDeckLamp.semantic == .blue)
        let idle = snapshot([2], working: false)
        #expect(idle.pilaFlowValue == "0 T/S" && idle.pilaDeckLamp.semantic == .mint)
        let oldestVisible = snapshot([45] + Array(repeating: 0, count: 19))
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: oldestVisible)
        #expect(mist.isActive && oldestVisible.pilaStreamCandidate == stream)
        #expect(mist.frontierBeads.map(\.sampleIndex) == [16, 17, 18, 19])
        #expect(mist.frontierBeads.first?.rampMix == 0 && mist.frontierBeads.last?.rampMix == 1)
        let old = snapshot([45] + Array(repeating: 0, count: 20))
        #expect(PilaLiveHalftoneMistLayout.build(snapshot: old).isFlat)
        #expect(!field(old).isActive && old.pilaStreamCandidate == nil)
        #expect(LiveTPSSnapshot.idle.pilaFlowValue == "—")
        for input in [thinking, idle, .idle, old] {
            let lamp = input.pilaDeckLamp
            #expect(lamp.role == .lamp && lamp.priority == .p4)
            #expect(lamp.faceId == "live.deck" && lamp.cardId == stream.cardId)
            #expect(PilaOrbBudget.grants(for: [lamp, stream]) == [stream.id])
        }
        let key = LiveRowKey.delegation(.init(childSource: .codex, jobId: "same", round: 2))
        let other = LiveRowKey.delegation(.init(childSource: .codex, jobId: "same", round: 3))
        #expect(key.pilaAlertKey != other.pilaAlertKey)
        let row = PilaLiveAlert.confirm.candidate(for: key, faceId: "row", specificity: 3, order: 1)
        let preview = PilaLiveAlert.confirm.candidate(for: key, faceId: "live-readout", specificity: 2, order: 0)
        let tab = PilaLiveAlert.confirm.candidate(for: key, faceId: "tab", specificity: 1, order: 0)
        let later = PilaLiveAlert.input.candidate(for: other, faceId: "second", specificity: 3, order: 2)
        let fault = PilaLiveAlert.error.candidate(for: other, faceId: "second", specificity: 3, order: 9)
        #expect(row.role == .inline && row.role.layoutSize == 14 && row.priority == .p1)
        #expect(row.semantic == .rose && fault.semantic == .coral)
        #expect(PilaOrbBudget.grants(for: [tab, preview]) == [preview.id])
        #expect(PilaOrbBudget.grants(for: [later, stream, tab, preview, row]) == [row.id, stream.id])
        #expect(PilaOrbBudget.grants(for: [row, preview, tab, fault]) == [fault.id])
    }

    @Test func bothDetailOwnersDismissBeforePanel() {
        var stack = PilaEscapeStack()
        stack.push(id: "panel")
        stack.push(id: PilaLiveDetail.delegation.rawValue, ownerTrack: "C")
        stack.push(id: PilaLiveDetail.orphan.rawValue, ownerTrack: "C")
        #expect(stack.top?.id == PilaLiveDetail.orphan.rawValue)
        stack.dismissTop()
        #expect(stack.top?.id == PilaLiveDetail.delegation.rawValue)
        stack.dismissTop()
        #expect(stack.top?.id == "panel")
    }

    @Test func humanGapIsNeverAToolGate() throws {
        let human = ReplaySegment(id: "human", kind: .humanWait, startSec: 0, endSec: 9, stepCount: 0)
        let gate = ReplaySegment(id: "tool", kind: .work, startSec: 9, endSec: 10, stepCount: 1,
                                 digest: .init(gateToolName: "edit_file"))
        #expect(PilaReplayBand.segment(human) == .humanWait)
        #expect(PilaReplayBand.segment(gate) == .wait)
        let folded = try #require(ReplayLogic.foldEpisodes(segments: [human]).first)
        #expect(PilaReplayBand.episode(folded) == .humanWait)
    }
}

extension PilaV36BoundaryTests {
    @Test func sameStepStreamingRefreshesMistAndNotch() {
        var tracker = LiveTPSTracker()
        func tick(_ tokens: Int, _ now: Double) -> LiveTPSSnapshot {
            let sample = OutputTokenSample(stepIndex: 5, timestamp: 2000, outputTokens: tokens, durationSeconds: 10)
            return tracker.update(busySessionIds: ["sub"], samplesBySession: ["sub": [sample]], now: now)
        }
        #expect(tick(1000, 2010).currentTPS == 100)
        #expect(tick(1000, 2014).pilaPresentation == .idle)
        let live = tick(1500, 2016)
        #expect(!live.isStale && live.pilaPresentation.isWorking)
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: live)
        #expect(mist.isActive && mist.currentTPS == 150)
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: live.pilaPresentation) == .streaming(tps: 150))
    }

    @Test func hungStreamDoesNotPresentDecayingRate() {
        var tracker = LiveTPSTracker()
        let gen = LiveGeneratingStep(stepIndex: 2, startedAt: 100, streamStartedAt: 100,
                                     streamedBytes: 720, lastObservedActivityAt: 200)
        let baseline = OutputTokenSample(stepIndex: 1, timestamp: 90, outputTokens: 800, durationSeconds: 10)
        let current = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [baseline]],
                                     generatingBySession: ["a": gen], now: 700)
        #expect(!current.isStale && current.currentTPS == 80)
        #expect(PilaLiveHalftoneMistLayout.build(snapshot: current).isActive)
        let hung = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [baseline]],
                                  generatingBySession: ["a": gen], now: 702)
        #expect(hung.isWorking && hung.isStale && abs(hung.currentTPS - 70.4) < 1e-9)
        let mist = PilaLiveHalftoneMistLayout.build(snapshot: hung)
        #expect(mist.isFlat && mist.currentTPS == 0 && mist.frontierBeads.isEmpty)
        #expect(hung.pilaPresentation == .idle)
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: hung.pilaPresentation) == .fallbackValue)
        let fresh = OutputTokenSample(stepIndex: 1, timestamp: 704, outputTokens: 100, durationSeconds: 2)
        let mixed = tracker.update(busySessionIds: ["a", "b"], samplesBySession: ["b": [fresh]],
                                   generatingBySession: ["a": gen], now: 704)
        #expect(!mixed.isStale && mixed.pilaPresentation.shouldShowInNotch)
        #expect(abs(mixed.currentTPS - 111.952) < 1e-9 && mixed.sparkline.last == mixed.currentTPS)
        #expect(mixed.perSessionTPS.count == 2 && mixed.peakTPS == mixed.currentTPS)
        let display = mixed.pilaPresentation
        #expect(display.currentTPS == 50 && display.perSessionTPS == ["b": 50])
        #expect(display.sparkline == [50] && display.peakTPS == 50)
        #expect(display.pilaPresentation == display)
        let mixedMist = PilaLiveHalftoneMistLayout.build(snapshot: mixed)
        #expect(mixedMist.isActive && mixedMist.currentTPS == 50)
        #expect(mixedMist.samples == [50] && mixedMist.peakSampleTPS == 50)
        #expect(mixedMist == PilaLiveHalftoneMistLayout.build(snapshot: display))
        #expect(PilaThroughputBarsLayout.build(snapshot: mixed).bars.map(\.tps) == [50])
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: display) == .streaming(tps: 50))
        let quiet = tracker.update(busySessionIds: ["b"], samplesBySession: ["b": [fresh]], now: 717)
        #expect(quiet.isStale && quiet.currentTPS > 0 && quiet.pilaPresentation == .idle)
        let resumed = tracker.update(busySessionIds: ["a", "b"], samplesBySession: [:],
            generatingBySession: ["a": gen, "b": .init(stepIndex: 3, startedAt: 716, streamedBytes: 360)], now: 718)
        #expect(!resumed.isStale && resumed.activeGeneratingCount == 1)
    }

    @Test func quietTailDoesNotDrivePrefillOrFreshHysteresis() {
        var tracker = LiveTPSTracker(sparklineCapacity: 2)
        let old = OutputTokenSample(stepIndex: 1, timestamp: 100, outputTokens: 800, durationSeconds: 10)
        _ = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [old]], now: 112)
        let prefill = LiveGeneratingStep(stepIndex: 2, startedAt: 114)
        let thinking = tracker.update(busySessionIds: ["a"], samplesBySession: ["a": [old]],
                                      generatingBySession: ["a": prefill], now: 114)
        #expect(thinking.shouldShowInNotch && !thinking.isStale)
        #expect(thinking.pilaPresentation.isPrefillThinking && thinking.pilaPresentation.currentTPS == 0)
        #expect(NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: nil,
            liveTPS: thinking.pilaPresentation) == .thinking(count: 1))
        func tick(_ tokens: Int, _ now: Double) -> LiveTPSSnapshot {
            let live = OutputTokenSample(stepIndex: 1, timestamp: now, outputTokens: tokens, durationSeconds: 10)
            return tracker.update(busySessionIds: ["a", "b"], samplesBySession: ["a": [old], "b": [live]], now: now)
        }
        let low = tick(6, 116)
        #expect(low.shouldShowInNotch && !low.pilaPresentation.shouldShowInNotch)
        #expect(low.pilaPresentation.perSessionTPS == ["b": 0.6])
        #expect(tick(10, 118).pilaPresentation.shouldShowInNotch)
        let held = tick(6, 120).pilaPresentation
        #expect(held.shouldShowInNotch && held.sparkline == [1, 0.6])
        #expect(tick(5, 121).pilaPresentation.sparkline == [1, 0.5])
        tracker.reset()
        let reset = tick(6, 122).pilaPresentation
        #expect(!reset.shouldShowInNotch && reset.sparkline == [0.6])
    }
}

@Suite("Pila v1.2 · recorded phases")
struct PilaV12RulerTests {
    private typealias Ruler = PilaReplayPhaseRulerLayout

    private func build(_ ttft: Double, _ decode: Double, _ tool: Double, _ gate: Double,
                       budget: Int = 28, synthetic: Bool = false) -> Ruler? {
        Ruler.build(ttftSec: ttft, decodeSec: decode, toolSec: tool, gateWaitSec: gate,
                    isSyntheticTrack: synthetic, tickBudget: budget)
    }

    @Test func rejectsSyntheticAndUnmeasuredTracks() {
        #expect(build(1, 2, 3, 4, synthetic: true) == nil)
        #expect(build(0, 0, 0, 0) == nil)
        #expect(build(0, 1, 0, 0) == nil)
        #expect(build(.nan, .infinity, -1, 2) == nil)
        #expect(build(.greatestFiniteMagnitude, .greatestFiniteMagnitude, 1, 2) == nil)
    }

    @Test func invalidPhasesLeaveNoGapOrDuration() throws {
        let ruler = try #require(build(.nan, 4, .infinity, 1))
        #expect(ruler == build(0, 4, -1, 1))
        #expect(ruler.recordedTotalSec == 5)
        #expect(ruler.segments.map(\.kind) == [.decode, .gateWait])
        #expect(ruler.segments.map(\.seconds) == [4, 1])
        #expect(ruler.segments.map(\.share) == [0.8, 0.2])
    }

    @Test func everyPhaseSubsetAndBudget() throws {
        let kinds: [Ruler.Kind] = [.ttft, .decode, .tool, .gateWait]
        let durations = [0.00001, 25.0, 0.54, 4.0]
        for mask in 1...15 where mask.nonzeroBitCount >= 2 {
            var values = [Double](repeating: 0, count: 4)
            var expected: [Ruler.Kind] = []
            for index in kinds.indices where mask & (1 << index) != 0 {
                values[index] = durations[index]
                expected.append(kinds[index])
            }
            for requested in [Int.min] + Array(24...32) + [Int.max] {
                let ruler = try #require(build(values[0], values[1], values[2], values[3], budget: requested))
                #expect(ruler.tickBudget == min(32, max(24, requested)))
                #expect(ruler.segments.map(\.kind) == expected)
                #expect(ruler.recordedTotalSec == values.reduce(0, +))
                var end = 0
                var share = 0.0
                for segment in ruler.segments {
                    #expect(segment.firstTickIndex == (end == 0 ? 0 : end + 1))
                    #expect(segment.tickCount >= 1)
                    #expect(segment.share == segment.seconds / ruler.recordedTotalSec)
                    end = segment.firstTickIndex + segment.tickCount
                    share += segment.share
                }
                #expect(end == ruler.tickBudget)
                #expect(abs(share - 1) < 1e-12)
            }
        }
    }

    @Test func proportionalAllocationAndStableDigest() throws {
        let ruler = try #require(Ruler.build(ttftSec: 1.4, decodeSec: 14.2, toolSec: 5.8, gateWaitSec: 0.6,
                                             isSyntheticTrack: false))
        #expect(ruler.tickBudget == 28)
        #expect(ruler.recordedTotalSec == 22)
        #expect(ruler.segments.map(\.tickCount) == [2, 16, 6, 1])
        #expect(ruler.digest == 0x47bf130526f4c068)
        #expect(ruler.digest == build(1.4, 14.2, 5.8, 0.6)?.digest)
        #expect(ruler.digest != build(1.4, 14.2, 5.8, 0.6, budget: 29)?.digest)
        #expect(ruler.digest != build(1.4, 14.2, 5.8, 0.61)?.digest)
        let tie = try #require(build(1, 1, 0, 0))
        #expect(tie.segments.map(\.tickCount) == [14, 13])
        #expect(tie.digest != build(0, 0, 1, 1)?.digest)
    }
}

extension PilaPrimitivesTests {
    @Test("Shared drawer metadata masks startup, keeps a safe origin and uses finite context readings")
    func compactDelegationDetails() {
        func job(_ telemetry: DelegationContextTelemetry? = nil, state: DelegationState = .running,
                 phase: String? = nil, origin: String = "cdx-20261228-094652-799fad",
                 kind: DelegationLineage.Kind = .handoff) -> DelegationItem {
            .init(key: .init(childSource: .codex, jobId: "test", round: 123), childSource: .codex,
                  round: 123, state: state, kind: .syntheticActive, urgency: .none, phase: phase,
                  mode: " ReadOnly\n", contextTelemetry: telemetry, lineage: .init(kind: kind, sourceJobId: origin))
        }
        let labels = ["delegationReadOnly": "READ-ONLY", "delegationContextFmt": "CTX %.0f%%",
                      "delegationCompactFmt": "COMPACT %lld×"]
        let telemetry = DelegationContextTelemetry(contextWindowFillPct: 77.6, lastInputFillPct: 90,
                                                   compactionCount: 1, handoffRecommended: true)
        let parts = job(telemetry).compactMetadata { labels[$0]! }
        #expect(parts.text == "READ-ONLY · CTX 78% · COMPACT 1×")
        #expect(parts.handoffRecommended)
        #expect(job(telemetry, state: .starting).compactMetadata { labels[$0]! }.text == "READ-ONLY")
        #expect(job(.init(compactionCount: 0)).effectiveDisplayTelemetry == nil)
        for invalid in [Double.nan, .infinity, -1] {
            let fallback = job(.init(contextWindowFillPct: invalid, lastInputFillPct: 0, compactionCount: -1))
            #expect(fallback.compactMetadata { labels[$0]! }.text == "READ-ONLY · CTX 0%")
        }
        #expect(job(phase: "calling_mcp").phaseCue == "MCP")
        #expect(job(phase: "searching_web").phaseCue == "WEB")
        #expect(job(state: .starting, phase: "searching_web").phaseCue == nil)
        #expect(job().compactLineage?.prefixKey == "delegationHandoffFrom")
        #expect(job().compactLineage?.shortJobId == "cdx-…799fad")
        #expect(job(origin: "task-2", kind: .fork).compactLineage?.prefixKey == "delegationForkedFrom")
        for unsafe in ["", "  ", "/Users/private", "../job", "sk-sensitive", "password", "a;b", "x\ny"] {
            #expect(job(origin: unsafe).compactLineage == nil)
        }
    }

    @Test("Protection and readonly action policy is shared by Pila and Instrument")
    func protectedDelegationDetails() {
        let takeover = DelegationActionCapability.copyTakeover(command: "takeover")
        let manual = DelegationActionCapability.copyHandoffOnly(command: "manual")
        func job(_ capability: DelegationActionCapability, protection: DelegationProtectionState = .normal,
                 mode: String? = nil, harness: String? = "agy2codex", state: DelegationState = .running) -> DelegationItem {
            .init(key: .init(childSource: .codex, jobId: "test", round: 100),
                  parentSessionKey: .init(source: .antigravity, rawId: "parent"),
                  manifestThreadId: "thread-123", childSource: .codex, round: 100, state: state,
                  kind: .syntheticActive, urgency: .none, harness: harness, actionCapability: capability,
                  handoffOnlyCommand: "manual", backend: "exec", activeTurnId: "turn", mode: mode,
                  protectionState: protection)
        }
        #expect(job(takeover).codexLinkTooltipKey() == "delegationCodexRisk")
        #expect(job(takeover).codexLinkTooltipKey(harnessAllowsTakeover: false) == "delegationCodexViewOnly")
        #expect(job(.copyResume(command: "resume"), harness: "unknown").codexLinkTooltipKey() == "delegationCodexViewOnly")
        #expect(job(takeover, state: .done).codexLinkTooltipKey() == "delegationCodexHelp")
        #expect(job(takeover).protectionBadgeKey == nil && job(takeover).protectionNoteKey == nil)
        let states: [DelegationProtectionState] = [.quarantined, .takeoverPending, .stopUnconfirmed,
            .humanHeld(kind: .manual, epoch: "a"), .malformed, .handedBack]
        #expect(Set(states.compactMap { job(takeover, protection: $0).protectionBadgeKey }).count == 6)
        #expect(Set(states.compactMap { job(takeover, protection: $0).protectionNoteKey }).count == 6)
        for protection in states where protection.blocksMutatingCommands {
            for capability in [takeover, manual, .copyResume(command: "resume"), .awaitingThread] {
                let item = job(capability, protection: protection)
                #expect(item.pilaCopyActions == [.watch])
                #expect(item.drawerCommand(preview: .takeover) == item.watchCommand)
                #expect(item.rowAction(codexAvailable: false) == .copy(.watch))
                #expect(item.rowAction(codexAvailable: true) == .codex)
                #expect(item.codexLinkTooltipKey() == "delegationCodexViewOnly")
                let noWatch = job(capability, protection: protection, harness: nil)
                #expect(noWatch.pilaCopyActions.isEmpty && noWatch.rowAction(codexAvailable: false) == .parent)
            }
        }
        for capability in [takeover, manual] {
            let item = job(capability, mode: "readonly")
            #expect(item.rowAction(codexAvailable: false) == .copy(.watch))
            #expect(item.rowAction(codexAvailable: true) == .codex)
            #expect(item.pilaCopyActions.count == 2 && item.readOnlyTakeoverNoteKey != nil)
            #expect(job(capability, mode: "readonly", state: .failed).rowAction(codexAvailable: false) == .none)
        }
    }
}
