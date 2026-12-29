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

extension LiveTelemetryTests {
    @Test("Pila typed compact presentation preserves delegation identity and drops stale rates")
    func pilaTypedWingOrder() {
        let owner = SessionKey(source: .antigravity, rawId: "owner")
        let input = NotchWingPresentation(ownerSessionKey: owner, triggerSource: .codex,
            delegationKey: .init(childSource: .codex, jobId: "job", round: 2),
            workspace: "Keel", reason: .childInput, needsConfirm: false)
        let done = NotchWingPresentation(ownerSessionKey: owner, triggerSource: .antigravity,
            workspace: "Keel", surface: "CLI", reason: .done, needsConfirm: false, isDone: true)
        let stream = LiveTPSSnapshot(currentTPS: 45, peakTPS: 50, perSessionTPS: [:], sparkline: [50, 45],
                                     isWorking: true, thinkingSessionCount: 2)
        let think = LiveTPSSnapshot(currentTPS: 0, peakTPS: 0, perSessionTPS: [:], sparkline: [],
                                    isWorking: true, thinkingSessionCount: 2)
        let stale = LiveTPSSnapshot(currentTPS: 45, peakTPS: 50, perSessionTPS: [:], sparkline: [50, 45],
                                    isWorking: true, isStale: true)
        func resolve(_ notice: NotchWingPresentation?, _ tps: LiveTPSSnapshot) -> NotchCompactWingPresentation {
            NotchLiveTelemetryWingResolver.resolvePresentation(activePresentation: notice, liveTPS: tps.pilaPresentation)
        }
        #expect(resolve(input, stream) == .alert(input, abbreviatedToolTag: nil))
        #expect(resolve(done, stream) == .streaming(tps: 45))
        #expect(resolve(done, think) == .thinking(count: 2))
        #expect(resolve(done, stale) == .done(done))
        #expect(resolve(nil, stale) == .fallbackValue)
    }
}

extension LiveTelemetryTests {
    @Test("S1 selection and busy marks stay inside a single 24pt source target")
    func pilaSourceMarks() {
        typealias Mark = PilaBrandButtonState
        #expect(Mark.target == 24)
        #expect(Mark.busyDiameter == 4 && Mark.busyX == 21 && Mark.busyY == 3)
        let radius = Mark.busyDiameter / 2
        for center in [Mark.busyX, Mark.busyY] {
            #expect(center - radius > 0 && center + radius < Mark.target)
        }
        #expect(Mark.underlineWidth == 10)
        #expect(Mark.underlineY - Mark.underlineHeight / 2 == 22)
        #expect(Mark.underlineY + Mark.underlineHeight / 2 == 23)
        for busy in [true, false] {
            for highlighted in [true, false] {
                let selected = Mark(enabled: true, selected: true, highlighted: highlighted, busy: busy)
                let available = Mark(enabled: true, selected: false, highlighted: highlighted, busy: busy)
                let disabled = Mark(enabled: false, selected: false, highlighted: highlighted, busy: busy)
                #expect(selected.underlined && selected.ink == .ink)
                #expect(!available.underlined && available.ink == (highlighted ? .ink : .inkQuiet))
                #expect(!disabled.underlined && disabled.ink == .inkFaint)
                #expect([selected, available, disabled].allSatisfy { $0.busy == busy })
            }
        }
    }
}
