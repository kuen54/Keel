import Testing
@testable import KeelCore

@Suite("Pila v1.2 · selected replay track")
struct PilaV12ReplayRulerTests {
    private let meta = ReplayMissionMeta(conversationId: "root", title: "Verification", workspaceLabel: "Keel")

    private func track(_ anatomy: ReplayPhaseAnatomy?, synthetic: Bool = false) -> ReplayTrack {
        let segment = ReplaySegment(id: "verify", kind: .verify, startSec: 41, endSec: 93,
                                    stepCount: synthetic ? 0 : 1, isSyntheticManifestOnly: synthetic)
        return ReplayTrack(id: "verifier", name: "verifier", roleLabel: "Verifier", kind: .subagent,
                           parentTrackId: "root", depth: 1, modelClass: .carbon, segments: [segment],
                           totalTokens: 0, outputTokens: 0, estimatedCostUSD: 0, retryCount: 0,
                           retryWasteUSD: 0, anatomy: anatomy, isSyntheticManifestOnly: synthetic)
    }

    private func ruler(_ track: ReplayTrack?) -> PilaReplayPhaseRulerLayout? {
        guard let track, let anatomy = track.anatomy else { return nil }
        return PilaReplayPhaseRulerLayout.build(
            ttftSec: anatomy.ttftSec, decodeSec: anatomy.decodeSec, toolSec: anatomy.toolSec,
            gateWaitSec: anatomy.gateWaitSec, isSyntheticTrack: track.isSyntheticManifestOnly, tickBudget: 28)
    }

    @Test func recordedPhasesIgnoreWallTimeAndMissingMeasurements() throws {
        let two = try #require(ruler(track(.init(decodeSec: 3, gateWaitSec: 1))))
        #expect(two.segments.map(\.kind) == [.decode, .gateWait])
        #expect(two.segments.map(\.share) == [0.75, 0.25])
        let three = try #require(ruler(track(.init(ttftSec: 0.001, decodeSec: 3, toolSec: 2))))
        #expect(three.segments.map(\.kind) == [.ttft, .decode, .tool])
        #expect(three.segments.first?.tickCount == 1)
        let four = try #require(ruler(track(.init(ttftSec: 1.4, decodeSec: 14.2, toolSec: 5.8, gateWaitSec: 0.6))))
        #expect(four.recordedTotalSec == 22)
        #expect(four.segments.map(\.kind) == [.ttft, .decode, .tool, .gateWait])
        #expect(four.segments.map(\.firstTickIndex) == [0, 3, 20, 27])
    }

    @Test func humanWaitingTimeDoesNotSupplyAMissingGate() throws {
        let human = ReplaySegment(id: "human", kind: .humanWait, startSec: 20, endSec: 90, stepCount: 0)
        #expect(PilaReplayBand.segment(human) == .humanWait)
        let layout = try #require(ruler(track(.init(ttftSec: 1, decodeSec: 5, toolSec: 2))))
        #expect(layout.recordedTotalSec == 8)
        #expect(layout.segments.allSatisfy { $0.kind != .gateWait })
    }

    @Test func incompleteAndManifestOnlyTracksFallBack() {
        #expect(ruler(track(.init(ttftSec: 1, decodeSec: 2), synthetic: true)) == nil)
        #expect(ruler(track(.init(gateWaitSec: 1, thinkingTokens: 34, responseTokens: 66))) == nil)
        #expect(ruler(track(.init(thinkingTokens: 34, responseTokens: 66))) == nil)
        #expect(ruler(track(nil)) == nil)
    }

    @Test func aggregateCannotSupplyMissingTrackPhases() throws {
        let root = ReplayRawStep(stepIndex: 0, timestamp: 100, type: "PLANNER_RESPONSE", status: "DONE", decodeSec: 3)
        let tool = ReplayRawStep(stepIndex: 0, timestamp: 110, type: "TOOL", status: "DONE", toolSec: 2)
        let child = ReplayChildInput(conversationId: "child", name: "worker", roleLabel: "Worker",
                                     kind: .subagent, parentId: "root", depth: 1, steps: [tool])
        let timeline = ReplayLogic.buildTimeline(meta: meta, rootSteps: [root], children: [child], boardEvents: [])
        let aggregate = try #require(timeline.anatomy)
        #expect(aggregate.decodeSec == 3 && aggregate.toolSec == 2)
        #expect(timeline.tracks.count == 2)
        for item in timeline.tracks { #expect(ruler(item) == nil) }
        let gap = ReplayLogic.inspectedSegment(in: timeline, currentSec: 5, hoveredTrackId: "child", hoveredSec: 5)
        #expect(ruler(gap?.track) == nil)
    }

    @Test func focusedGapOwnsScrubEvenWhenParentHasMeasuredPhases() throws {
        let parent = ReplayTrack(id: "root", name: "root", roleLabel: "", kind: .root, parentTrackId: nil,
                                 depth: 0, modelClass: .carbon,
                                 segments: [.init(id: "work", kind: .work, startSec: 0, endSec: 120, stepCount: 28)],
                                 totalTokens: 0, outputTokens: 0, estimatedCostUSD: 0, retryCount: 0, retryWasteUSD: 0,
                                 anatomy: .init(ttftSec: 1, decodeSec: 2))
        let child = ReplayTrack(id: "child", name: "child", roleLabel: "", kind: .subagent, parentTrackId: "root",
                                depth: 1, modelClass: .carbon,
                                segments: [.init(id: "span", kind: .work, startSec: 20, endSec: 95,
                                                 stepCount: 0, isSyntheticManifestOnly: true)],
                                totalTokens: 0, outputTokens: 0, estimatedCostUSD: 0, retryCount: 0, retryWasteUSD: 0,
                                isSyntheticManifestOnly: true)
        let tracks = [parent, child]
        let timeline = ReplayTimeline(id: "root", title: "", workspaceLabel: "", topology: .subagentTree,
                                      dateLabel: "", totalDurationSec: 120, tracks: tracks, beams: [], totalCostUSD: 0,
                                      totalTokens: 0, retryWasteUSD: 0, retryWastePercent: 0, humanWaitSec: 0,
                                      humanWaitPercent: 0, totalRetryLoops: 0)
        let fallback = ReplayLogic.inspectedSegment(in: timeline, currentSec: 110, hoveredTrackId: nil, hoveredSec: nil)
        let folded = tracks.first { track in
            ReplayLogic.foldEpisodes(segments: track.segments).contains { $0.startSec <= 110 && $0.endSec >= 110 }
        }
        #expect(parent.shouldSuggestEpisodeFolding)
        #expect(ruler(parent)?.recordedTotalSec == 3)
        for preferred in [fallback?.track.id, folded?.id] {
            #expect(preferred == parent.id)
            let inspected = PilaReplayInspection.trackID(hover: nil, focus: child.id, fallback: preferred)
            #expect(inspected == child.id)
            #expect(ruler(tracks.first { $0.id == inspected }) == nil)
            #expect(PilaReplayInspection.trackID(hover: parent.id, focus: child.id, fallback: nil) == parent.id)
            #expect(PilaReplayInspection.trackID(hover: nil, focus: nil, fallback: preferred) == parent.id)
        }
    }

    @Test func scrubbingAcrossInferredHumanWaitKeepsRecordedGateSeparate() throws {
        let steps = [
            ReplayRawStep(stepIndex: 0, timestamp: 100, type: "USER_INPUT", status: "DONE"),
            ReplayRawStep(stepIndex: 1, timestamp: 120, type: "PLANNER_RESPONSE", status: "DONE",
                          decodeSec: 9, gateWaitSec: 1),
            ReplayRawStep(stepIndex: 2, timestamp: 420, type: "USER_INPUT", status: "DONE"),
            ReplayRawStep(stepIndex: 3, timestamp: 440, type: "PLANNER_RESPONSE", status: "DONE")
        ]
        let timeline = ReplayLogic.buildTimeline(meta: meta, rootSteps: steps, children: [], boardEvents: [])
        #expect(timeline.humanWaitSec == 300)
        let selected = try #require(timeline.tracks.first)
        #expect(selected.segments.contains { $0.kind == .humanWait && $0.durationSec == 300 })
        let reference = try #require(ruler(selected))
        #expect(reference.recordedTotalSec == 10)
        #expect(reference.segments.map(\.share) == [0.9, 0.1])
        for second in [10.0, 120, 330] {
            let hit = ReplayLogic.inspectedSegment(in: timeline, currentSec: second, hoveredTrackId: nil, hoveredSec: nil)
            #expect(ruler(hit?.track)?.digest == reference.digest)
        }
        let refreshed = try #require(ruler(track(.init(decodeSec: 9, gateWaitSec: 1.01))))
        #expect(refreshed.segments.map(\.tickCount) == reference.segments.map(\.tickCount))
        #expect(refreshed.digest != reference.digest)
    }
}
