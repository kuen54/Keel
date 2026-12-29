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

extension UIStateTests {
    @Test("Pila Esc unwinds the visible track's transient entries before panel cancellation")
    func pilaDismissalOrder() {
        var entries = PilaEscapeStack()
        for key in ["pinnedDay", "modelFocus", "drilldown"] {
            entries.push(id: key, ownerTrack: "A")
        }
        for key in ["drilldown", "modelFocus", "pinnedDay"] {
            #expect(entries.top?.id == key)
            let consumed = entries.dismissTop()
            #expect(consumed)
        }
        let empty = entries.dismissTop()
        #expect(!empty)
        #expect(entries.top == nil)
    }

    @Test("Pila tab width reserves the full LIVE suffix before either fallback")
    func pilaTabWidths() {
        func items(_ label: Double) -> [PilaTabLayout.Width] {
            (0..<5).map { i in
                .init(label: label, short: 22, liveSuffix: i == 3 ? 37.2 : 0)
            }
        }
        let normal = PilaTabLayout(items(30))
        #expect(normal.style == .indexed)
        #expect(normal.intrinsic == 278)
        #expect(normal.spacing == 18.5)
        let four = PilaTabLayout(Array(items(30).prefix(4)))
        #expect(four.style == .indexed)
        #expect(four.intrinsic + 3 * four.spacing == 352)
        #expect(PilaTabLayout(items(30), available: 326).style == .indexed)
        #expect(PilaTabLayout(items(30), available: 325.5).style == .labels)
        let noIndex = PilaTabLayout(items(48))
        #expect(noIndex.style == .labels)
        #expect(noIndex.intrinsic + 4 * noIndex.spacing == 352)
        let abbreviated = PilaTabLayout(items(64))
        #expect(abbreviated.style == .short)
        #expect(abbreviated.intrinsic == 148)
        #expect(abbreviated.spacing == 51)
        #expect(PilaTabLayout(items(64), available: 100).spacing == 0)
    }

    @Test("Selection, capped LIVE counts and the alert never displace a slot at any fallback level")
    func pilaTabOriginsAndOverlay() {
        for n in [4, 5] {
            for label in [24.8, 60, 96] {
                let layout = PilaTabLayout((0..<n).map { i in
                    .init(label: label, short: 12.4, liveSuffix: i == 3 ? 37.2 : 0)
                })
                let live = layout.slots[3]
                #expect(layout.slots.first?.x == 0)
                #expect(live.suffixWidth == 38)
                #expect(abs(layout.slots[n - 1].maxX - 352) < 1e-6)
                for selection in 0..<n {
                    for count in [0, 9, 99, 100, 999] {
                        for alert in [false, true] {
                            let items = layout.items(selected: selection, liveCount: count, hasAlert: alert)
                            #expect(items.map(\.slot) == layout.slots)
                            #expect(items.allSatisfy { $0.slot.nameX == $0.slot.x + (layout.style == .indexed ? 18 : 0) })
                            let suffix = count == 0 ? "" : count > 99 ? " · 99+" : " · \(count)"
                            #expect(items[3].suffix == suffix)
                            #expect(live.nameX + live.nameWidth + Double(suffix.count) * 6.2 <= 352)
                            if alert && selection != 3 {
                                #expect(items[3].alertCenterX == (n == 4 ? 352 : live.maxX + 2))
                            } else {
                                #expect(items[3].alertCenterX == nil)
                            }
                            #expect(items.enumerated().allSatisfy { i, entry in
                                i == 3 || (entry.suffix.isEmpty && entry.alertCenterX == nil)
                            })
                        }
                    }
                }
            }
        }
    }

    @Test("Pila panel budget follows alert specificity, distinct faces and compact vs expanded limits")
    func pilaPanelGrantTransitions() {
        func alert(_ id: String, _ specificity: Int) -> PilaOrbCandidate {
            .init(id: id, priority: .p1, semantic: .rose, faceId: id,
                  dedupKey: "live.alert", specificity: specificity)
        }
        let tab = alert("shell.tabbar", 1)
        let preview = alert("preview", 2)
        let row = alert("row", 3)
        let stream = PilaOrbCandidate(id: "stream", priority: .p2, semantic: .blue, faceId: "row")
        let peak = PilaOrbCandidate(id: "peak", priority: .p3, semantic: .indigo, faceId: "cost")
        let done = PilaOrbCandidate(id: "done", priority: .p4, semantic: .mint, faceId: "notch.compact.right")
        var candidates = [done, peak]
        #expect(PilaOrbBudget.grants(for: candidates) == ["peak", "done"])
        candidates += [tab, stream]
        #expect(PilaOrbBudget.grants(for: candidates) == ["shell.tabbar", "stream", "peak"])
        candidates.append(preview)
        #expect(PilaOrbBudget.grants(for: candidates) == ["preview", "stream", "peak"])
        candidates.append(row)
        #expect(PilaOrbBudget.grants(for: candidates) == ["row", "peak", "done"])
        #expect(PilaOrbBudget.grants(for: candidates, limit: 1) == ["row"])
        #expect(PilaOrbBudget.grants(for: [done, stream], limit: 1) == ["stream"])
        #expect(PilaOrbBudget.grants(for: [done], limit: 1) == ["done"])
    }
}
