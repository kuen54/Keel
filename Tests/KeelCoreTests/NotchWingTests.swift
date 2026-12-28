import Foundation
import Testing
@testable import KeelCore

extension LiveTelemetryTests {
    // MARK: - Pre-First-Token Prefill Thinking & Notch Live Wing Resolution

    @Test("Tracks prefill-thinking sessions during silent status=8 TTFT and resolves Notch wing priority total order")
    func prefillThinkingAndNotchWingResolution() {
        var tracker = LiveTPSTracker()

        // Turn 1 silent thinking: status=8, streamStartedAt=nil, streamedBytes=0 -> currentTPS=0, isPrefillThinking=true
        let prefillGen = LiveGeneratingStep(
            stepIndex: 1, startedAt: 1000.0, streamStartedAt: nil, streamedBytes: 0,
            modelHint: "gemini-4-carbon-high", lastObservedActivityAt: 1005.0
        )
        #expect(prefillGen.isPrefillThinking == true)

        let snapThink = tracker.update(
            busySessionIds: ["s1"],
            samplesBySession: [:],
            generatingBySession: ["s1": prefillGen],
            now: 1015.0
        )
        #expect(snapThink.currentTPS == 0.0)
        #expect(snapThink.activeGeneratingCount == 1)
        #expect(snapThink.thinkingSessionCount == 1)
        #expect(snapThink.shouldShowInNotch == false)
        #expect(snapThink.isPrefillThinking == true)

        // First token arrives -> transitions smoothly from THINK to live streaming TPS
        let streamGen = LiveGeneratingStep(
            stepIndex: 1, startedAt: 1000.0, streamStartedAt: 1020.0, streamedBytes: 360,
            modelHint: "gemini-4-carbon-high", lastObservedActivityAt: 1022.0
        )
        #expect(streamGen.isPrefillThinking == false)
        let snapStream = tracker.update(
            busySessionIds: ["s1"],
            samplesBySession: [:],
            generatingBySession: ["s1": streamGen],
            now: 1022.0
        )
        #expect(snapStream.activeGeneratingCount == 1)
        #expect(snapStream.thinkingSessionCount == 0)
        #expect(snapStream.shouldShowInNotch == true)
        #expect(snapStream.isPrefillThinking == false)

        // Hung silent status=8 step (>1800s) does NOT stay stuck in THINK
        var hungTracker = LiveTPSTracker()
        let hungSnap = hungTracker.update(
            busySessionIds: ["hung"],
            samplesBySession: [:],
            generatingBySession: ["hung": prefillGen],
            now: 3000.0
        )
        #expect(hungSnap.activeGeneratingCount == 0)
        #expect(hungSnap.thinkingSessionCount == 0)
        #expect(hungSnap.isPrefillThinking == false)

        // NotchLiveTelemetryWingResolver total priority order: waiting(tool) > streaming > thinking > done > fallback
        let waitWing = NotchWingKind.waiting(sessionId: "s1", workspace: "Keel", surface: "CLI", needsConfirm: true)
        let doneWing = NotchWingKind.done(sessionId: "s2", workspace: "Keel", surface: "CLI")

        // 1. Waiting with tool name beats streaming and thinking
        #expect(
            NotchLiveTelemetryWingResolver.resolve(activeWing: waitWing, waitingToolName: "run_command", liveTPS: snapStream)
                == .waiting(sessionId: "s1", workspace: "Keel", surface: "CLI", needsConfirm: true, toolTag: "CMD")
        )
        // 2. Streaming beats done banner
        if case .streaming(let rate) = NotchLiveTelemetryWingResolver.resolve(activeWing: doneWing, waitingToolName: nil, liveTPS: snapStream) {
            #expect(rate == snapStream.currentTPS)
        } else {
            Issue.record("Expected .streaming to take priority over .done")
        }
        // 3. Thinking beats done banner and fallback
        #expect(
            NotchLiveTelemetryWingResolver.resolve(activeWing: doneWing, waitingToolName: nil, liveTPS: snapThink)
                == .thinking(count: 1)
        )
        // 4. Done banner beats fallback when idle
        #expect(
            NotchLiveTelemetryWingResolver.resolve(activeWing: doneWing, waitingToolName: nil, liveTPS: .idle)
                == .done(sessionId: "s2", workspace: "Keel", surface: "CLI")
        )
        // 5. Idle with no wing falls back to menuBarValue
        #expect(
            NotchLiveTelemetryWingResolver.resolve(activeWing: nil, waitingToolName: nil, liveTPS: .idle)
                == .fallbackValue
        )
    }
}
