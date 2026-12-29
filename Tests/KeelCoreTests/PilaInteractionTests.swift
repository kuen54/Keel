import Foundation
import Testing
@testable import KeelCore

@Suite("Pila v4 panel interactions")
struct PilaInteractionTests {
    @Test func timeStepperFollowsVisibleHeader() {
        for mode in TelemetryVisualMode.allCases {
            for year in [false, true] {
                let route = TimeStepperRoute.resolve(mode: mode, isYear: year)
                #expect(route == (mode == .pila ? .pila : year ? .year : .month))
            }
        }
    }

    private func route(_ key: UInt16, _ mode: SessionDeckMode, _ focus: SessionKeyFocus,
                       _ mods: SessionKeyModifiers = []) -> SessionKeyAction {
        SessionKeyRouter.route(keyCode: key, modifiers: mods, isPanelVisible: true,
                               isSessionTabActive: true, mode: mode, focus: focus)
    }

    @Test func focusedControlsOwnActivation() {
        for focus in [SessionKeyFocus.nativeControl, .selector, .action, .scrubber] {
            #expect(route(36, .live, focus) == .ignore)
            #expect(route(76, .live, focus, .numericPad) == .ignore)
            #expect(route(49, .blackBox, focus) == .ignore)
        }
        #expect(route(36, .live, .canvas) == .activateSelected)
        #expect(route(49, .blackBox, .canvas) == .replayTogglePlay)
        #expect(route(123, .blackBox, .canvas) == .replayStepPrev)
        #expect(route(124, .blackBox, .action) == .replayStepNext)
        #expect(route(124, .blackBox, .selector) == .ignore)
        #expect(route(124, .blackBox, .nativeControl) == .ignore)
    }

    @Test func continuousScrubOnlyWhenFocused() {
        let fine = ReplayScrubCommand.step(forward: false, coarse: false)
        let coarse = ReplayScrubCommand.step(forward: true, coarse: true)
        #expect(route(123, .blackBox, .scrubber, [.numericPad, .function]) == .replayScrub(fine))
        #expect(route(124, .blackBox, .scrubber, [.shift, .function]) == .replayScrub(coarse))
        #expect(route(124, .blackBox, .scrubber, [.command]) == .ignore)
        #expect(route(115, .blackBox, .scrubber, .function) == .replayScrub(.start))
        #expect(route(119, .blackBox, .scrubber, .function) == .replayScrub(.end))
        #expect(fine.progress(from: 0.5) == 0.49)
        #expect(coarse.progress(from: 0.5) == 0.6)
        #expect(fine.progress(from: 0.004) == 0)
        #expect(coarse.progress(from: 0.99) == 1)
        #expect(ReplayScrubCommand.start.progress(from: 0.45) == 0)
        #expect(ReplayScrubCommand.end.progress(from: 0.45) == 1)
    }

    @Test func weekRowCommitsDayWithoutHour() {
        let today = "2026-12-16"
        let key = "2026-12-11"
        #expect(PilaTimeSelection.fullDay(key, today: today) == .init(dayKey: key, hour: nil))
        #expect(PilaTimeSelection.fullDay(today, today: today) == .init(dayKey: today))
        #expect(PilaTimeSelection.fullDay("2026-12-17", today: today) == nil)
        #expect(PilaTimeSelection.fullDay("1969-12-31", today: today) == nil)
    }

    @Test func weekdayContrastFollowsSelectabilityEvenForStaticLabels() {
        let today = "2026-12-16"
        let selected = PilaTimeSelection(dayKey: "2026-12-14", hour: 9)
        func ink(_ key: String) -> PilaWeekdayInk {
            .resolve(day: .fullDay(key, today: today), isToday: key == today, selection: selected)
        }
        #expect(ink(today) == .ink)
        #expect(ink(selected.dayKey) == .ink)
        #expect(ink("2026-12-15") == .inkQuiet)
        #expect(ink("2026-12-17") == .inkMuted)
        #expect(ink("2026-11-31") == .inkMuted)
        #expect(PilaWeekdayInk.resolve(day: nil, isToday: false, selection: nil) == .inkMuted)
    }

    @Test func usageEscapeExitsActionsBeforeUnwindingChartsAndCanvas() {
        func route(_ focus: PopoverEscapeRoute.Focus) -> PopoverEscapeRoute {
            .resolve(mode: .pila, isUsageTab: true, responder: .view, focus: focus)
        }
        for focus in [PopoverEscapeRoute.Focus.barcode, .matrix, .canvas] {
            var stack = PilaEscapeStack()
            for layer in PilaUsageEscape.allCases { stack.push(id: layer.rawValue) }
            for layer in [PilaUsageEscape.drillDown, .modelFocus, .pinnedDay] {
                // Period selectors and ordinary SwiftUI actions both publish telemetryAction.
                #expect(route(.action) == .passToResponder)
                #expect(route(focus) == .unwind)
                #expect(stack.top?.id == layer.rawValue)
                let dismissed = stack.dismissTop()
                #expect(dismissed)
            }
            #expect(route(.action) == .passToResponder)
            #expect(route(focus) == .unwind)
            let dismissed = stack.dismissTop()
            #expect(!dismissed) // No remaining layer, so the panel closes.
        }
    }

    @Test func escapeRespectsNativeRespondersAndNonUsagePages() {
        for usage in [false, true] {
            for focus in [PopoverEscapeRoute.Focus.canvas, .action, .barcode, .matrix] {
                func route(_ responder: PopoverEscapeRoute.Responder) -> PopoverEscapeRoute {
                    .resolve(mode: .pila, isUsageTab: usage, responder: responder, focus: focus)
                }
                #expect(route(.editableText) == .passToResponder)
                #expect(route(.button) == .clearFocus)
                #expect(route(.nativeControl) == .passToResponder)
                #expect(route(.none) == .unwind)
                if !usage { #expect(route(.view) == .passToResponder) }
            }
            for mode in [TelemetryVisualMode.classic, .instrument] {
                #expect(PopoverEscapeRoute.resolve(mode: mode, isUsageTab: usage, responder: .view, focus: .action) == .unwind)
                #expect(PopoverEscapeRoute.resolve(mode: mode, isUsageTab: usage, responder: .editableText, focus: .canvas) == .passToResponder)
            }
        }
    }

    @Test func focusLossRestoresPointerThenPinOrSummary() {
        var state = PilaBarcodeInspection()
        let pin = "2026-12-11"
        state.inspect("2026-12-10")
        #expect(state.target == "2026-12-10")
        state.inspect(nil)
        #expect((state.target ?? pin) == pin)
        #expect(state.target == nil)
        state.hover("2026-12-08")
        state.inspect("2026-12-09")
        #expect(state.target == "2026-12-09")
        state.inspect(nil)
        #expect(state.target == "2026-12-08")
        state.hover(nil)
        #expect(state.target == nil)
    }

    @Test func usageDismissalOrderIsIndependentOfRegistrationOrder() {
        for mask in 0..<8 {
            let active = PilaUsageEscape.allCases.filter { mask & (1 << $0.priority) != 0 }
            var stack = PilaEscapeStack()
            for layer in active.reversed() { stack.push(id: layer.rawValue) }
            for layer in active.reversed() {
                #expect(stack.top?.id == layer.rawValue)
                let popped = stack.dismissTop()
                #expect(popped)
            }
            #expect(stack.top == nil)
        }
    }

    @Test func earUsesMeasuredContextIncludingBadgeChrome() {
        #expect(PlanSummaryBuilder.compactTierLabel("ChatGPT Business") == "Business")
        #expect(PlanSummaryBuilder.compactTierLabel(" custom plan ") == "custom plan")
        let ears = PilaNotchEars(cameraWidth: 216)
        #expect(ears.width == 96)
        #expect(!ears.requiresLowerRow(measuredWidth: 96))
        #expect(ears.requiresLowerRow(measuredWidth: 96.1))
        #expect(ears.requiresLowerRow(measuredWidth: 118.5))
        #expect(ears.requiresLowerRow(measuredWidth: 580))
        #expect(!ears.requiresLowerRow(measuredWidth: 72))
        #expect(PilaNotchEars(cameraWidth: 288).requiresLowerRow(measuredWidth: 72))
    }

    @Test func occlusionStopsTicksAndOnlyResumesInterruptedPlayback() {
        let covered = ReplayPlaybackGate(enabled: true, isWindowVisible: false, reduceMotion: false, usesPila: true)
        let visible = ReplayPlaybackGate(enabled: true, isWindowVisible: true, reduceMotion: false, usesPila: true)
        let hidden = ReplayPlaybackGate(enabled: false, isWindowVisible: false, reduceMotion: false, usesPila: true)
        var state = ReplayPlaybackState(progress: 0.37, isPlaying: true, loadedTimelineId: "live", loadedDurationSec: 120)
        func send(_ gate: ReplayPlaybackGate) -> [ReplayPlaybackEffect] {
            ReplayPlaybackMachine.reduce(&state, event: gate.event)
        }
        #expect(!covered.isActive && visible.isActive)
        #expect(send(covered) == [.stopTimer])
        #expect(state.playPhase == .occluded && !state.isTimerRunning)
        #expect(send(covered).isEmpty)
        #expect(send(visible) == [.startTimer])
        #expect(state.isTimerRunning && state.progress == 0.37)
        #expect(send(visible).isEmpty)
        #expect(send(covered) == [.stopTimer])
        #expect(send(hidden).isEmpty)
        #expect(send(visible).isEmpty)
        #expect(state.playPhase == .paused && !state.isTimerRunning)
        #expect(send(covered).isEmpty)
        #expect(send(visible).isEmpty)
        #expect(!state.isTimerRunning)
    }

    @Test func planDetailIsTransientAndDismissedOnce() {
        for mode in TelemetryVisualMode.allCases {
            for source in AgentSource.allCases {
                var focus: AgentSource? = source
                #expect(PilaPlanDetail.expandedSource(focus, mode: mode, onPlan: false) == nil)
                let detail = PilaPlanDetail.expandedSource(focus, mode: mode, onPlan: true)
                #expect(detail == (mode == .pila ? source : nil))
                let consumed = PilaPlanDetail.dismiss(&focus)
                #expect(consumed && focus == nil)
                let again = PilaPlanDetail.dismiss(&focus)
                #expect(!again)
            }
        }
    }

    @Test func planPanelCloseEffects() {
        for surface in AppDisplaySurface.allCases {
            let notch = surface == .notch
            var state = AppPresentationState(surface: surface, popoverOpen: !notch, notchOpen: notch,
                                             isNotchControllerRunning: notch)
            let close: AppPresentationEvent = notch ? .notchOpenChanged(false) : .popoverClosed
            let effects = AppPresentationMachine.reduce(&state, event: close)
            #expect(effects == [.syncPanelVisibility(false)])
            #expect(!state.isPanelVisible)
        }
    }
}
