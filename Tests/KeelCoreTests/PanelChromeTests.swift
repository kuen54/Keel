import Foundation
import Testing
@testable import KeelCore

extension UIStateTests {
    @Test("PanelHeightState dynamically toggles animation on runtime menubar <-> notch switches while preserving memory")
    func panelHeightDynamicSurfaceToggle() {
        var hs = PanelHeightState<String>(initialKey: "cost", defaultHeight: 460.0)

        // Start in Menu Bar mode (allowsAnimation: false)
        _ = hs.recordMeasurement(for: "cost", height: 400.0, allowsAnimation: false)
        _ = hs.switchKey(to: "tokens", allowsAnimation: false)
        _ = hs.recordMeasurement(for: "tokens", height: 510.0, allowsAnimation: false)
        #expect(hs.phase == .measured)

        // Switch to Notch mode (allowsAnimation: true) — memory and .measured phase stay intact, now animates!
        let toCostNotch = hs.switchKey(to: "cost", allowsAnimation: true)
        #expect(toCostNotch == PanelHeightUpdate(height: 400.0, animate: true))

        let notchGrow = hs.recordMeasurement(for: "cost", height: 445.5, allowsAnimation: true)
        #expect(notchGrow == PanelHeightUpdate(height: 445.5, animate: true))

        // Switch back to Menu Bar mode (allowsAnimation: false) — immediately disables height animation & ceils
        let backToTokensMenuBar = hs.switchKey(to: "tokens", allowsAnimation: false)
        #expect(backToTokensMenuBar == PanelHeightUpdate(height: 510.0, animate: false))
        let backToCostMenuBar = hs.switchKey(to: "cost", allowsAnimation: false)
        #expect(backToCostMenuBar == PanelHeightUpdate(height: 446.0, animate: false))
    }

    @Test("TelemetryAnimationGate enforces 0Hz when hidden, reduced-motion, static, or inactive")
    func animationGateMatrix() {
        #expect(TelemetryAnimationGate.shouldAnimate(active: true, panelVisible: true, reduceMotion: false, staticRender: false))
        #expect(!TelemetryAnimationGate.shouldAnimate(active: false, panelVisible: true, reduceMotion: false, staticRender: false))
        #expect(!TelemetryAnimationGate.shouldAnimate(active: true, panelVisible: false, reduceMotion: false, staticRender: false))
        #expect(!TelemetryAnimationGate.shouldAnimate(active: true, panelVisible: true, reduceMotion: true, staticRender: false))
        #expect(!TelemetryAnimationGate.shouldAnimate(active: true, panelVisible: true, reduceMotion: false, staticRender: true))
    }

    @Test("PanelHeightBudget caps scrollable content height strictly inside NotchPanel 860pt and MenuBarPanel bounds")
    func panelHeightBudgetPreventsHeaderTabClipping() {
        // 1. Tall external display (1415pt) in Notch mode MUST still respect 860pt NotchPanel cap
        let notchTall = PanelHeightBudget.maxContentHeight(
            hostAvailableHeight: 1415,
            isNotch: true,
            notchClosedHeight: 38,
            hasUpdateBanner: false
        )
        // Inline header replaces both the old top padding and the menu bar header.
        #expect(notchTall == 710)
        #expect(notchTall + 38 + 4 + 94 + 14 == PanelHeightBudget.notchMaxWindowHeight)

        // 2. Update banner reduces content budget so footer never clips
        let notchWithBanner = PanelHeightBudget.maxContentHeight(
            hostAvailableHeight: 860,
            isNotch: true,
            notchClosedHeight: 38,
            hasUpdateBanner: true
        )
        #expect(notchWithBanner == notchTall - 36)

        // 3. Compact 13" MacBook Air (772pt expanded frame) stays strictly inside 772pt
        let notchSmall = PanelHeightBudget.maxContentHeight(
            hostAvailableHeight: 772,
            isNotch: true,
            notchClosedHeight: 32,
            hasUpdateBanner: false
        )
        #expect(notchSmall == 628)
        #expect(PanelHeightBudget.maxContentHeight(hostAvailableHeight: 772, isNotch: true, notchClosedHeight: 24) == 632)

        // 4. Floating MenuBarPanel on 5K monitor caps cleanly below menuBarMaxPanelHeight
        let menuBar5K = PanelHeightBudget.maxContentHeight(
            hostAvailableHeight: 1415,
            isNotch: false,
            hasUpdateBanner: false
        )
        #expect(menuBar5K + 132 == PanelHeightBudget.menuBarMaxPanelHeight)

        // 5. Degenerate / non-finite heights fall back cleanly without trapping
        #expect(PanelHeightBudget.maxContentHeight(hostAvailableHeight: .nan, isNotch: true) >= PanelHeightBudget.minContentHeight)
        #expect(PanelHeightBudget.maxContentHeight(hostAvailableHeight: 120, isNotch: true) == PanelHeightBudget.minContentHeight)
    }
}
