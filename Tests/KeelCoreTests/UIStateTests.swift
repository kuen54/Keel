import Foundation
import Testing
@testable import KeelCore

@Suite("Core_UIState")
struct UIStateTests {

    @Test("Pila budgets include expanded relays and use the available list height after banners")
    func liveStyleHeights() {
        let instrument = LiveLayoutHeightMetrics.forVisualMode(.instrument)
        let classic = LiveLayoutHeightMetrics.forVisualMode(.classic)
        let pila = LiveLayoutHeightMetrics.forVisualMode(.pila)
        #expect([instrument.filterStripPt, instrument.topDeckPt, instrument.parentRowPt] == [30, 190, 42])
        #expect([classic.filterStripPt, classic.topDeckPt, classic.parentRowPt] == [30, 0, 42])
        #expect([pila.filterStripPt, pila.topDeckPt, pila.parentRowPt, pila.compactChildRowPt] == [38, 136, 34, 24])
        #expect(PilaLiveGeometry.topDeckHeight(hasTopology: false) == 136)
        #expect(PilaLiveGeometry.topDeckHeight(hasTopology: true) == pila.topDeckPt)
        #expect([pila.tallChildRowPt, pila.moreRowPt, pila.detailDrawerPt] == [24, 24, 108])
        #expect([instrument.chromePt, classic.chromePt, pila.chromePt] == [220, 30, 174])
        let roots = (1...2).map { SessionInfo(pid: $0, sessionId: String($0), cwd: "/workspace", status: .busy) }
        let parent = roots[0].sessionKey
        let children = [1, 100, 101].map { round in
            DelegationItem(key: .init(childSource: .codex, jobId: "child", round: round),
                           parentSessionKey: parent, childSource: .codex, round: round,
                           state: .running, kind: .syntheticActive, urgency: .none)
        }
        let resolution = DelegationResolution(sessions: roots, delegationsByParent: [parent: children])
        func layout(_ mode: TelemetryVisualMode, height: Double, expanded: Bool = false) -> LiveLayoutSignature {
            LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [], filter: .all,
                                 expandedMoreParents: expanded ? [parent] : [], expandedDetailKey: children[0].key,
                                 availableListHeightPt: height, visualMode: mode).layoutSignature
        }
        let original = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [], filter: .all,
                                            expandedDetailKey: children[0].key, availableListHeightPt: 319)
        #expect(original.layoutSignature == layout(.instrument, height: 319))
        for mode in TelemetryVisualMode.allCases {
            let threshold: Double = mode == .pila ? 412 : 318
            #expect(layout(mode, height: threshold).isOverflow)
            #expect(!layout(mode, height: threshold + 1).isOverflow)
            #expect(layout(mode, height: threshold + 1, expanded: true).isOverflow)
            if mode == .pila {
                #expect(layout(mode, height: 436, expanded: true).isOverflow)
                #expect(!layout(mode, height: 437, expanded: true).isOverflow)
            } else {
                #expect(!layout(mode, height: 520, expanded: true).isOverflow)
            }
            #expect(layout(mode, height: threshold - 32) == layout(mode, height: threshold))
        }
    }

    @Test func registerFocusAndEmptyHeights() {
        #expect(PilaLiveGeometry.registerChrome == 65)
        #expect(PilaLiveGeometry.registerHeight(sections: 1, focused: false) == 65 + 21)
        #expect(PilaLiveGeometry.registerHeight(sections: 2, focused: false) == 65 + 21 + 33)
        #expect(PilaLiveGeometry.hintHeight == 20)
        let root = SessionInfo(pid: 1, sessionId: "work", cwd: "/work", status: .busy)
        func height(_ rows: [SessionInfo], _ filter: SessionStatusFilter, _ focused: Bool) -> Double {
            let p = LiveProjection.buildPilaV41(resolution: .init(sessions: rows), labels: [:], doneUnseenKeys: [],
                                                filter: filter, registerFocused: focused)
            #expect(p.pilaAttentionKeys.isEmpty && p.attentionGroups.isEmpty && p.attentionPassthroughRows.isEmpty)
            return PilaLiveGeometry.chromeHeight(hasTopology: false) + Double(p.layoutSignature.pilaListHeightPt)
        }
        #expect(height([root], .all, false) == 304)
        #expect(height([root], .all, true) == 324)
        for focused in [false, true] {
            #expect(height([], .all, focused) == PilaLiveGeometry.emptyCardHeight)
            #expect(height([root], .done, focused) == 174 + 10 + 156)
        }
    }

    @Test("Transient week measurements resize the current panel without seeding another visit")
    func transientWeekHeight() {
        var state = PanelHeightState(initialKey: "week")
        _ = state.recordMeasurement(for: "week", height: 480, remember: false)
        #expect(state.currentHeight == 480 && state.memory["week"] == nil)
        _ = state.switchKey(to: "month")
        _ = state.recordMeasurement(for: "month", height: 550)
        #expect(state.switchKey(to: "week") == nil)
    }

    @Test("Pila roots, nested and pass-through rows use fixed heights and register only visible details")
    func pilaLiveGeometry() {
        let roots = (1...3).map { SessionInfo(pid: $0, sessionId: "r\($0)", cwd: "/w\($0)", status: .busy) }
        let parent = roots[0].sessionKey
        let contexts = Set(roots.map(\.sessionKey))
        let viewport = PanelHeightBudget.maxContentHeight(hostAvailableHeight: 900, isNotch: false) - PilaLiveGeometry.metrics.chromePt
        #expect(viewport == 514)
        func projection(round: Int, tagged: Bool = true, expanded: Bool = false,
                        sources: Set<AgentSource> = [.antigravity, .codex]) -> LiveProjection {
            let child = DelegationItem(key: .init(childSource: .codex, jobId: "relay", round: round),
                parentSessionKey: parent, childSource: .codex, round: round, state: .running,
                kind: .syntheticActive, urgency: .none, model: "model", workDir: "/workspace",
                harness: "agy2codex", actionCapability: .copyTakeover(command: "example"), backend: "app-server", activeTurnId: "turn")
            return LiveProjection.build(resolution: .init(sessions: roots, delegationsByParent: [parent: [child]]),
                labels: [:], doneUnseenKeys: [], filter: .all, expandedDetailKey: expanded ? child.key : nil,
                availableListHeightPt: viewport, activeSources: sources, visualMode: .pila, contextKeys: tagged ? contexts : [])
        }
        // One register plus gap (75), three headers (21 + 33 + 33), three roots and a child.
        let normal = projection(round: 1)
        #expect(PilaLiveDetail.allCases.allSatisfy { !$0.isVisible(in: normal.layoutSignature) })
        let expanded = projection(round: 1, expanded: true, sources: [.codex]).layoutSignature
        #expect(PilaLiveDetail.allCases.filter { $0.isVisible(in: expanded) } == [.delegation])
        #expect(normal.layoutSignature.pilaListHeightPt == 288)
        #expect(PilaLiveGeometry.chromeHeight(hasTopology: true) + Double(normal.layoutSignature.pilaListHeightPt) == 462)
        #expect(projection(round: 1, tagged: false).layoutSignature == normal.layoutSignature)
        #expect(projection(round: 100).layoutSignature.pilaListHeightPt == 288)
        #expect(!projection(round: 100).layoutSignature.isOverflow)
        #expect(projection(round: 1, expanded: true).layoutSignature.pilaListHeightPt == 505)
        let relay = projection(round: 1, sources: [.codex])
        #expect(relay.layoutSignature.pilaListHeightPt == 120)
        #expect(projection(round: 1, expanded: true, sources: [.codex]).layoutSignature.pilaListHeightPt == 120 + 217)

        var deck = SessionDeckState()
        let key = DelegationKey(childSource: .codex, jobId: "relay", round: 1)
        let effects = SessionDeckMachine.reduce(&deck, event: .revealDelegation(key, parentKey: parent, isCurrentlyVisible: true))
        #expect(effects == [.revealRow(.delegation(key))])
        #expect(deck.pendingScrollTarget == .delegation(key))
        #expect(deck.expandedDetailKey == key && deck.selectedRowKey == .delegation(key))
        SessionDeckMachine.reduce(&deck, event: .toggleDetail(key, projection: normal))
        #expect(deck.expandedDetailKey == nil)
    }

    @Test("Pila list budgets track host chrome, banners and short relay-only viewports")
    func pilaLiveViewport() {
        let root = SessionInfo(pid: 1, sessionId: "root", cwd: "/workspace", status: .busy)
        let child = DelegationItem(key: .init(childSource: .codex, jobId: "relay", round: 1),
            parentSessionKey: root.sessionKey, childSource: .codex, round: 1, state: .running,
            kind: .syntheticActive, urgency: .none)
        let resolution = DelegationResolution(sessions: [root], delegationsByParent: [root.sessionKey: [child]])
        func relay(budget: Double) -> LiveLayoutSignature {
            LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [], filter: .all,
                                 activeSources: [.codex], visualMode: .pila, pilaContentBudget: budget).layoutSignature
        }
        for notch in [false, true] {
            for banner in [false, true] {
                let budget = PanelHeightBudget.maxContentHeight(hostAvailableHeight: 900, isNotch: notch,
                    notchClosedHeight: 32, hasUpdateBanner: banner)
                let viewport = (notch ? 542.0 : 514.0) - (banner ? 36 : 0)
                #expect(PilaLiveGeometry.listHeight(budget: budget, hasTopology: true) == viewport)
                #expect(PilaLiveGeometry.listHeight(budget: budget, hasTopology: false) == viewport)
                #expect(relay(budget: budget).viewportHeightBucket == (viewport >= 520 ? 2 : 1))
            }
        }
        let noSpace = relay(budget: 174)
        #expect(noSpace.isOverflow && noSpace.viewportHeightBucket == 0)
        #expect(relay(budget: PanelHeightBudget.minContentHeight).isOverflow)
        #expect(relay(budget: 294).isOverflow)
        #expect(relay(budget: 295).pilaListHeightPt == 120)
    }

    @Test("Pila refresh and paired Path lights resume only when motion is allowed")
    func pilaMotion() {
        for tone in [PilaLiveStatusTone.running, .waiting, .error, .idle, .done] {
            let active = tone == .running || tone == .waiting
            #expect(tone.breathes == active)
            for visible in [true, false, true] {
                for reduce in [true, false] {
                    for render in [true, false] {
                        let allowed = TelemetryAnimationGate.shouldAnimate(active: tone.breathes, panelVisible: visible,
                            reduceMotion: reduce, staticRender: render)
                        #expect(allowed == (active && visible && !reduce && !render))
                    }
                }
            }
        }
    }

    @Test("SessionDeckMachine clears stale selection on filter/list change so Return never jumps to hidden session")
    func sessionDeckReconcilesStaleSelection() {
        var deck = SessionDeckState()
        let allIds = ["s-wait", "s-run", "s-idle"]

        // Move keyboard cursor to s-run
        SessionDeckMachine.reduce(&deck, event: .moveKeyboardSelection(delta: 1, visibleIds: allIds))
        SessionDeckMachine.reduce(&deck, event: .moveKeyboardSelection(delta: 1, visibleIds: allIds))
        #expect(deck.selectedSessionId == "s-run")

        // Switch filter to .waiting where only "s-wait" is visible -> stale "s-run" MUST be cleared
        SessionDeckMachine.reduce(&deck, event: .selectFilter(.waiting, visibleIds: ["s-wait"]))
        #expect(deck.filter == .waiting)
        #expect(deck.selectedSessionId == nil)

        // Pressing Return jumps to visible "s-wait", NOT hidden "s-run"!
        let effects = SessionDeckMachine.reduce(&deck, event: .activateSelected(visibleIds: ["s-wait"]))
        #expect(effects == [.jumpToSession("s-wait")])

        // If filter yields 0 visible sessions, Return emits no jump
        let emptyEffects = SessionDeckMachine.reduce(&deck, event: .activateSelected(visibleIds: []))
        #expect(emptyEffects.isEmpty)

        // Hovering a session that later disappears reconciles to nil
        SessionDeckMachine.reduce(&deck, event: .setHoveredSession("s-wait", visibleIds: ["s-wait"]))
        #expect(deck.hoveredSessionId == "s-wait")
        SessionDeckMachine.reduce(&deck, event: .reconcileVisibleIds([]))
        #expect(deck.hoveredSessionId == nil)
    }

    @Test("CursorStackState balances global push/pop strictly on 0->1 and 1->0 across overlapping views")
    func cursorStackBalance() {
        var stack = CursorStackState()

        // First hover pushes
        #expect(stack.setActive(true, token: "row-1") == .pushPointingHand)
        #expect(stack.isPointingHandPushed)

        // Overlapping hover from radar or second row does NOT double-push
        #expect(stack.setActive(true, token: "radar") == .none)
        #expect(stack.setActive(true, token: "row-1") == .none)

        // First view exiting does NOT pop while radar still holds cursor
        #expect(stack.setActive(false, token: "row-1") == .none)
        #expect(stack.isPointingHandPushed)

        // Duplicate exit for already-cleared token does NOT underflow
        #expect(stack.setActive(false, token: "row-1") == .none)

        // Last owner exiting pops once
        #expect(stack.setActive(false, token: "radar") == .popPointingHand)
        #expect(!stack.isPointingHandPushed)

        // releaseAll safety hatch pops once if any tokens remain, no-op if already empty
        #expect(stack.releaseAll() == .none)
        _ = stack.setActive(true, token: "row-2")
        _ = stack.setActive(true, token: "row-3")
        #expect(stack.releaseAll() == .popPointingHand)
        #expect(!stack.isPointingHandPushed)
    }

    @Test("ModelFocusState arbitrates borehole column and row hover and reconciles removed models")
    func modelFocusArbitrationAndReconcile() {
        var focus = ModelFocusState()

        focus.setRowHover("carbon", inside: true)
        #expect(focus.effectiveFocusedId == "carbon")

        // Column hover takes priority while active
        focus.setColumnHover("hydrogen")
        #expect(focus.effectiveFocusedId == "hydrogen")

        // Leaving column smoothly restores row hover without flicker
        focus.setColumnHover(nil)
        #expect(focus.effectiveFocusedId == "carbon")

        // Stale exit for a different row does not clear current row
        focus.setRowHover("neon", inside: false)
        #expect(focus.effectiveFocusedId == "carbon")

        // Model removed by live refresh clears stale focus automatically
        focus.reconcile(validIds: ["neon", "flash"])
        #expect(focus.effectiveFocusedId == nil)
    }

    @Test("TransientBannerState ignores expired timers from older banner generations")
    func transientBannerAntiRace() {
        var banner = TransientBannerState()

        let g1 = banner.show("sessionJumpAppOnly")
        #expect(g1 == 1)
        #expect(banner.messageKey == "sessionJumpAppOnly")

        // Newer banner supersedes g1
        let g2 = banner.show("sessionJumpNeedsPermission")
        #expect(g2 == 2)
        #expect(banner.messageKey == "sessionJumpNeedsPermission")

        // Old timer for g1 firing MUST NOT clear g2!
        #expect(banner.expire(generation: 1) == false)
        #expect(banner.messageKey == "sessionJumpNeedsPermission")

        // Timer for g2 clears cleanly
        #expect(banner.expire(generation: 2) == true)
        #expect(banner.messageKey == nil)
    }

    @Test("TabTransitionState resolves forward/backward slide directions and ignores redundant transitions")
    func tabTransitionDirectionArbiter() {
        let tabs = ["cost", "tokens", "time", "session", "plan"]
        var nav = TabTransitionState(initial: "cost")

        // Same-tab transition is a no-op
        #expect(nav.transition(to: "cost", in: tabs) == nil)
        #expect(nav.activeId == "cost")

        // Moving right -> forward
        #expect(nav.transition(to: "time", in: tabs) == .forward)
        #expect(nav.activeId == "time")
        #expect(nav.direction == .forward)

        // Moving further right -> forward
        #expect(nav.transition(to: "plan", in: tabs) == .forward)
        #expect(nav.direction == .forward)

        // Moving left -> backward
        #expect(nav.transition(to: "tokens", in: tabs) == .backward)
        #expect(nav.activeId == "tokens")
        #expect(nav.direction == .backward)

        // Unknown tab fallback defaults safely to forward
        #expect(nav.transition(to: "unknown", in: tabs) == .forward)
        #expect(nav.activeId == "unknown")
    }

    @Test("SessionKeyRouter accepts macOS [.numericPad, .function] arrows and ignores hidden/inactive panels")
    func sessionKeyRouterMacOSArrowsAndGating() {
        // Real macOS arrow keys carry BOTH .numericPad AND .function simultaneously
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeDownArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true
        ) == .moveSelection(delta: 1))

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeUpArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true
        ) == .moveSelection(delta: -1))

        // Return activates only when panel is visible AND Sessions tab is active
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeReturn,
            modifiers: [],
            isPanelVisible: true,
            isSessionTabActive: true
        ) == .activateSelected)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeReturn,
            modifiers: [],
            isPanelVisible: false,
            isSessionTabActive: true
        ) == .ignore)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeReturn,
            modifiers: [],
            isPanelVisible: true,
            isSessionTabActive: false
        ) == .ignore)

        // Command+Down is ignored (not a plain arrow key)
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeDownArrow,
            modifiers: [.command, .numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true
        ) == .ignore)
    }

    @Test("TokenFlowFocus enforces mutual exclusivity between model and channel hover and reconciles removed models")
    func tokenFlowFocusExclusivity() {
        var focus: TokenFlowFocus<String> = .none
        focus.setModel("carbon")
        #expect(focus.modelId == "carbon" && focus.channel == nil)

        // Hovering a channel immediately clears model focus (impossible to hold both!)
        focus.setChannel("cacheRead")
        #expect(focus.channel == "cacheRead" && focus.modelId == nil)

        // Exiting model while channel is active does NOT clear channel
        focus.setModel(nil)
        #expect(focus.channel == "cacheRead")

        // Model reconciliation clears vanished models
        focus.setModel("argon")
        focus.reconcile(validModelIds: ["carbon", "flash"])
        #expect(focus == .none)
    }

    @Test("ChartInspectionState clears stale hover atomically on scope change")
    func chartInspectionScopeReset() {
        var insp = ChartInspectionState<String, Int>(scope: "2026-01")
        insp.setTarget(31)
        #expect(insp.target == 31)

        // Stepping to Feb clears day 31 so "02/31 NO DATA" can never appear
        #expect(insp.syncScope("2026-02") == true)
        #expect(insp.target == nil)
        #expect(insp.syncScope("2026-02") == false)
    }

    @Test("PanelHeightState transitions .unmeasured -> .measured even when first measure matches initial height")
    func panelHeightLatchAndCompositeMemory() {
        var hs = PanelHeightState<String>(initialKey: "cost-instrument", defaultHeight: 460.0)
        #expect(hs.phase == .unmeasured)

        // First measurement matches defaultHeight within 0.5pt -> returns nil (no resize), BUT marks .measured!
        #expect(hs.recordMeasurement(for: "cost-instrument", height: 460.2) == nil)
        #expect(hs.phase == .measured)

        // Next legitimate resize MUST animate (latch bug fixed!)
        let upd = hs.recordMeasurement(for: "cost-instrument", height: 520.0)
        #expect(upd == PanelHeightUpdate(height: 520.0, animate: true))

        // Outgoing tab measurement does NOT clobber active tab height
        #expect(hs.switchKey(to: "tokens-instrument") == nil)
        #expect(hs.recordMeasurement(for: "cost-instrument", height: 480.0) == nil)
        #expect(hs.currentHeight == 520.0)
    }

    @Test("PanelHeightState suppresses height animation and applies integer ceiling when allowsAnimation is false (Menu Bar mode)")
    func panelHeightMenuBarDiscretePolicy() {
        var hs = PanelHeightState<String>(initialKey: "cost", defaultHeight: 460.0)
        #expect(hs.phase == .unmeasured)

        // First measurement transitions .unmeasured -> .measured, ceils fractional pt, animate == false
        let first = hs.recordMeasurement(for: "cost", height: 412.3, allowsAnimation: false)
        #expect(hs.phase == .measured)
        #expect(first == PanelHeightUpdate(height: 413.0, animate: false))
        #expect(hs.currentHeight == 413.0)

        // Subsequent measurement in Menu Bar mode still returns animate == false
        let second = hs.recordMeasurement(for: "cost", height: 501.2, allowsAnimation: false)
        #expect(second == PanelHeightUpdate(height: 502.0, animate: false))

        // Switch to a second key, measure it, then switch back — switchKey also returns animate == false
        #expect(hs.switchKey(to: "time-week", allowsAnimation: false) == nil)
        let weekMeasure = hs.recordMeasurement(for: "time-week", height: 359.4, allowsAnimation: false)
        #expect(weekMeasure == PanelHeightUpdate(height: 360.0, animate: false))

        let backToCost = hs.switchKey(to: "cost", allowsAnimation: false)
        #expect(backToCost == PanelHeightUpdate(height: 502.0, animate: false))
    }

    @Test("PanelHeightState isolates outgoing TimeRange measurements so YEAR never pollutes WEEK height")
    func panelHeightOutgoingTimeRangeIsolation() {
        var hs = PanelHeightState<String>(initialKey: "time-year", defaultHeight: 460.0)
        _ = hs.recordMeasurement(for: "time-year", height: 500.0, allowsAnimation: false)
        #expect(hs.currentHeight == 500.0)

        // Switch from YEAR to WEEK (first visit to WEEK, unremembered)
        #expect(hs.switchKey(to: "time-week", allowsAnimation: false) == nil)
        let weekUpdate = hs.recordMeasurement(for: "time-week", height: 360.0, allowsAnimation: false)
        #expect(weekUpdate == PanelHeightUpdate(height: 360.0, animate: false))

        // Outgoing YEAR still transitioning out reports 500pt — MUST NOT clobber WEEK's currentHeight or memory!
        #expect(hs.recordMeasurement(for: "time-year", height: 500.0, allowsAnimation: false) == nil)
        #expect(hs.currentHeight == 360.0)
        #expect(hs.memory["time-week"] == 360.0)
        #expect(hs.memory["time-year"] == 500.0)
    }

    @Test("BoundedLRUState promotes hits to MRU and evicts true LRU entry")
    func boundedLRUEvictionOrder() {
        var lru = BoundedLRUState<String, Int>(maxEntries: 2)
        lru.set(1, for: "a")
        lru.set(2, for: "b")
        // Hit "a" promotes it to MRU, so "b" is now LRU
        #expect(lru.get("a") == 1)
        lru.set(3, for: "c")
        #expect(lru.get("b") == nil)
        #expect(lru.get("a") == 1)
        #expect(lru.get("c") == 3)
    }

    @Test("BoundedLRUState.trim(to:) preserves MRU entries in LRU order, handles no-ops, and empties cleanly at 0")
    func boundedLRUTrimBehavior() {
        var lru = BoundedLRUState<String, Int>(maxEntries: 6)
        lru.set(1, for: "a")
        lru.set(2, for: "b")
        lru.set(3, for: "c")
        lru.set(4, for: "d")
        // Promote "a" -> order is now ["b", "c", "d", "a"] (oldest -> newest)
        #expect(lru.get("a") == 1)

        // trim(to: >= count) is a no-op and preserves all entries & order
        lru.trim(to: 4)
        #expect(lru.count == 4)
        lru.trim(to: 10)
        #expect(lru.count == 4)

        // trim(to: 2) evicts oldest ("b", "c") and keeps ("d", "a") in LRU order
        lru.trim(to: 2)
        #expect(lru.count == 2)
        #expect(lru.get("b") == nil)
        #expect(lru.get("c") == nil)

        // Verify remaining LRU order without disturbing order first: trim(to: 1) must evict "d" and keep "a"
        lru.trim(to: 1)
        #expect(lru.count == 1)
        #expect(lru.get("d") == nil)
        #expect(lru.get("a") == 1)

        // trim(to: 0) empties cleanly
        lru.set(5, for: "e")
        #expect(lru.count == 2)
        lru.trim(to: 0)
        #expect(lru.count == 0)
        #expect(lru.get("a") == nil)
        #expect(lru.get("e") == nil)

        // Negative maxCount also empties cleanly and cache stays reusable
        lru.set(6, for: "f")
        lru.trim(to: -3)
        #expect(lru.count == 0)
        lru.set(7, for: "g")
        #expect(lru.count == 1)
        #expect(lru.get("g") == 7)
    }

    @Test("BoundedLRUState.trim(to:keeping:) protects pinned keys while evicting oldest unprotected entries in LRU order")
    func boundedLRUProtectedTrimBehavior() {
        var lru = BoundedLRUState<String, Int>(maxEntries: 8)
        for (idx, k) in ["a", "b", "c", "d", "e", "f"].enumerated() {
            lru.set(idx + 1, for: k)
        }
        // Order oldest -> newest: ["a", "b", "c", "d", "e", "f"]
        // Protect oldest "a" and middle "c"; trim to 3 -> must evict oldest unprotected ("b", "d", "e"), keeping ["a", "c", "f"]
        lru.trim(to: 3, keeping: ["a", "c"])
        #expect(lru.count == 3)
        #expect(lru.keysInLRUOrder == ["a", "c", "f"])
        #expect(lru.get("b") == nil)
        #expect(lru.get("d") == nil)
        #expect(lru.get("e") == nil)
        #expect(lru.get("a") == 1)
        #expect(lru.get("c") == 3)
        #expect(lru.get("f") == 6)

        // When more present keys are protected than maxCount, all present protected keys stay and unprotected keys are evicted
        lru.set(7, for: "g")
        lru.set(8, for: "h")
        // Order: ["a", "c", "f", "g", "h"]
        lru.trim(to: 2, keeping: ["a", "c", "f", "missing"])
        #expect(lru.count == 3)
        #expect(lru.keysInLRUOrder == ["a", "c", "f"])
        #expect(lru.get("g") == nil)
        #expect(lru.get("h") == nil)

        // trim(to: 0, keeping: non-empty) evicts unprotected entries while keeping present protected keys
        lru.set(9, for: "i")
        lru.trim(to: 0, keeping: ["c", "missing"])
        #expect(lru.count == 1)
        #expect(lru.keysInLRUOrder == ["c"])
        #expect(lru.get("c") == 3)

        // trim(to: 0, keeping: absent-only) empties completely
        lru.trim(to: 0, keeping: ["not-present"])
        #expect(lru.count == 0)
        #expect(lru.keysInLRUOrder.isEmpty)

        // removeAll() clears everything unconditionally
        lru.set(10, for: "j")
        lru.removeAll()
        #expect(lru.count == 0)
    }

    @Test("BoundedLRUState conforms to Equatable and Sendable when Key and Value do")
    func boundedLRUEquatableAndSendable() {
        func assertSendable<T: Sendable>(_: T) {}
        var a = BoundedLRUState<String, Int>(maxEntries: 4)
        var b = BoundedLRUState<String, Int>(maxEntries: 4)
        a.set(1, for: "x")
        a.set(2, for: "y")
        b.set(1, for: "x")
        b.set(2, for: "y")
        #expect(a == b)
        // Reordering via get changes LRU order and therefore state equality
        _ = a.get("x")
        #expect(a != b)
        _ = b.get("x")
        #expect(a == b)
        assertSendable(a)
    }

    @Test("SessionDeckMachine manages live/blackBox mode switches, clears live hover, and gates live actions in blackBox")
    func sessionDeckModeTransitions() {
        var deck = SessionDeckState()
        #expect(deck.mode == .live)

        SessionDeckMachine.reduce(&deck, event: .setHoveredSession("s1", visibleIds: ["s1", "s2"]))
        SessionDeckMachine.reduce(&deck, event: .moveKeyboardSelection(delta: 1, visibleIds: ["s1", "s2"]))
        #expect(deck.hoveredSessionId == "s1")
        #expect(deck.selectedSessionId == "s1")

        // Entering blackBox clears live hover and emits .openBlackBox(nil)
        let toBB = SessionDeckMachine.reduce(&deck, event: .setMode(.blackBox))
        #expect(deck.mode == .blackBox)
        #expect(deck.hoveredSessionId == nil)
        #expect(toBB == [.openBlackBox(preferredMissionId: nil)])

        // Redundant setMode(.blackBox) is a no-op
        #expect(SessionDeckMachine.reduce(&deck, event: .setMode(.blackBox)).isEmpty)

        // While in blackBox, live activateSelected & hover are blocked
        #expect(SessionDeckMachine.reduce(&deck, event: .activateSelected(visibleIds: ["s1"])).isEmpty)
        SessionDeckMachine.reduce(&deck, event: .setHoveredSession("s1", visibleIds: ["s1"]))
        #expect(deck.hoveredSessionId == nil)

        // Explicit openBlackBox(preferredMissionId:) works from either mode and clears live hover
        let toLive = SessionDeckMachine.reduce(&deck, event: .setMode(.live))
        #expect(toLive.isEmpty)
        SessionDeckMachine.reduce(&deck, event: .setHoveredSession("s2", visibleIds: ["s1", "s2"]))
        let directReplay = SessionDeckMachine.reduce(&deck, event: .openBlackBox(preferredMissionId: "s2"))
        #expect(deck.mode == .blackBox)
        #expect(deck.hoveredSessionId == nil)
        #expect(directReplay == [.openBlackBox(preferredMissionId: "s2")])
    }

    @Test("SessionKeyRouter routes Space/Left/Right in blackBox mode and isolates live vs blackBox commands")
    func sessionKeyRouterBlackBoxMode() {
        // Space toggles play in blackBox (only with empty modifiers)
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeSpace,
            modifiers: [],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .replayTogglePlay)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeSpace,
            modifiers: [.command],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .ignore)

        // Left / Right step replay events even with macOS [.numericPad, .function] flags
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeLeftArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .replayStepPrev)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeRightArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .replayStepNext)

        // Up/Down/Return are ignored in blackBox mode; Space is ignored in live mode; Left/Right expand/collapse in live mode
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeReturn,
            modifiers: [],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .ignore)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeDownArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .ignore)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeSpace,
            modifiers: [],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .live
        ) == .ignore)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeLeftArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .live
        ) == .collapseSelection)

        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeRightArrow,
            modifiers: [.numericPad, .function],
            isPanelVisible: true,
            isSessionTabActive: true,
            mode: .live
        ) == .expandSelection)

        // Hidden panel still gates blackBox keys
        #expect(SessionKeyRouter.route(
            keyCode: SessionKeyRouter.keyCodeSpace,
            modifiers: [],
            isPanelVisible: false,
            isSessionTabActive: true,
            mode: .blackBox
        ) == .ignore)
    }

    @Test("PolarChronometerInspectionState enforces arc/ledger mutual exclusion, pinning, and week reconciliation")
    func polarChronometerInspectionInvariants() {
        let week1 = ["2026-11-16", "2026-11-17", "2026-11-18", "2026-11-19", "2026-11-20", "2026-11-21", "2026-11-22"]
        let week2 = ["2026-11-23", "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27", "2026-11-28", "2026-11-29"]
        let arcMon = PolarArc(
            dayIndex: 0,
            dayKey: "2026-11-16",
            startAngle: 0.0,
            endAngle: 0.4,
            interval: ActiveInterval(startSec: 36000, endSec: 39600, model: "carbon"),
            inMonth: true
        )
        let arcWed = PolarArc(
            dayIndex: 2,
            dayKey: "2026-11-18",
            startAngle: 0.5,
            endAngle: 1.0,
            interval: ActiveInterval(startSec: 50000, endSec: 54000, model: "argon"),
            inMonth: true
        )

        var insp = PolarChronometerInspectionState(scopeDayKeys: week1)
        #expect(insp.effectiveDayKey == nil)
        #expect(!insp.hasAnyFocus)

        // Pin Tuesday -> effectiveDayKey falls back to pin
        #expect(insp.togglePin(dayKey: "2026-11-17") == true)
        #expect(insp.pinnedDayKey == "2026-11-17")
        #expect(insp.effectiveDayKey == "2026-11-17")
        #expect(insp.isPinnedOnly)

        // Out-of-scope day pin is rejected
        #expect(insp.togglePin(dayKey: "2026-11-25") == false)
        #expect(insp.pinnedDayKey == "2026-11-17")

        // Hovering a dial arc overrides effectiveDayKey and clears any ledger hover
        insp.setHoveredArc(arcMon)
        #expect(insp.hoveredArc == arcMon)
        #expect(insp.hoveredDayKey == nil)
        #expect(insp.effectiveDayKey == "2026-11-16")
        #expect(!insp.isPinnedOnly)

        // Hovering a ledger day atomically replaces dial arc hover (mutual exclusion!)
        insp.setHoveredDay("2026-11-19", inside: true)
        #expect(insp.hoveredArc == nil)
        #expect(insp.hoveredDayKey == "2026-11-19")
        #expect(insp.effectiveDayKey == "2026-11-19")

        // Leaving dial canvas (setHoveredArc(nil)) MUST NOT clobber active ledger hover
        insp.setHoveredArc(nil)
        #expect(insp.hoveredDayKey == "2026-11-19")

        // Stale exit for another day does not clobber current ledger hover
        insp.setHoveredDay("2026-11-16", inside: false)
        #expect(insp.hoveredDayKey == "2026-11-19")

        // Proper exit restores pinned Tuesday cleanly
        insp.setHoveredDay("2026-11-19", inside: false)
        #expect(insp.hover == nil)
        #expect(insp.effectiveDayKey == "2026-11-17")

        // Dial tap while hovering arcWed pins Wednesday; tapping empty dial unpins
        insp.setHoveredArc(arcWed)
        #expect(insp.tapDial() == true)
        #expect(insp.pinnedDayKey == "2026-11-18")
        insp.setHoveredArc(nil)
        #expect(insp.tapDial() == false)
        #expect(insp.pinnedDayKey == nil)
        #expect(insp.tapDial() == nil)

        // Same-week reconcile drops vanished hovered arc while preserving pin
        _ = insp.togglePin(dayKey: "2026-11-17")
        insp.setHoveredArc(arcWed)
        #expect(insp.reconcile(dayKeys: week1, validArcs: [arcMon]) == false)
        #expect(insp.hoveredArc == nil)
        #expect(insp.pinnedDayKey == "2026-11-17")

        // Stepping to week2 resets both hover and pin atomically
        insp.setHoveredDay("2026-11-20", inside: true)
        #expect(insp.reconcile(dayKeys: week2, validArcs: []) == true)
        #expect(insp.scopeDayKeys == week2)
        #expect(insp.hover == nil)
        #expect(insp.pinnedDayKey == nil)
    }

    @Test("MonthElevationFocus and YearContourHoverTarget pair cleanly with ChartInspectionState")
    func monthElevationAndYearContourInspection() {
        var monthInsp = ChartInspectionState<String, MonthElevationFocus>(scope: "2026-11-")
        monthInsp.setTarget(.day(14))
        #expect(monthInsp.target?.dayIndex == 14)
        #expect(monthInsp.target?.diurnalBinIndex == nil)

        monthInsp.setTarget(.diurnalBin(28))
        #expect(monthInsp.target?.dayIndex == nil)
        #expect(monthInsp.target?.diurnalBinIndex == 28)

        #expect(monthInsp.syncScope("2026-12-") == true)
        #expect(monthInsp.target == nil)

        var yearInsp = ChartInspectionState<Int, YearContourHoverTarget>(scope: 2026)
        let target = YearContourHoverTarget(dayKey: "2026-11-22", normX: 0.88, normY: 0.92)
        yearInsp.setTarget(target)
        #expect(yearInsp.target?.dayKey == "2026-11-22")
        #expect(yearInsp.target?.normPos == Point2D(x: 0.88, y: 0.92))

        #expect(yearInsp.syncScope(2025) == true)
        #expect(yearInsp.target == nil)
    }

    @Test("ChartInspectionState preserves target on same-scope sync, deduplicates identical targets, and preserves scope on reset")
    func chartInspectionScopeSyncDeduplicationAndReset() {
        var insp = ChartInspectionState<String, String>(scope: "mission-A")
        #expect(insp.scope == "mission-A")
        #expect(insp.target == nil)

        // Same-scope sync returns false even when target is nil
        #expect(insp.syncScope("mission-A") == false)

        // Setting a target and re-setting the identical target preserves strict value equality (dedup invariant)
        insp.setTarget("worker-1")
        let snapshot = insp
        insp.setTarget("worker-1")
        #expect(insp == snapshot)
        #expect(insp.target == "worker-1")

        // Same-scope sync while hovering MUST NOT drop the active target
        #expect(insp.syncScope("mission-A") == false)
        #expect(insp.target == "worker-1")

        // Switching target within same scope updates target while preserving scope
        insp.setTarget("worker-2")
        #expect(insp != snapshot)
        #expect(insp.scope == "mission-A")
        #expect(insp.target == "worker-2")

        // reset() clears target only and preserves scope; repeated reset() is idempotent
        insp.reset()
        #expect(insp.scope == "mission-A")
        #expect(insp.target == nil)
        let afterReset = insp
        insp.reset()
        #expect(insp == afterReset)

        // Scope change returns true even when target is already nil, and atomically clears non-nil target
        #expect(insp.syncScope("mission-B") == true)
        #expect(insp.scope == "mission-B")
        #expect(insp.target == nil)

        insp.setTarget("worker-9")
        #expect(insp.syncScope("mission-C") == true)
        #expect(insp.scope == "mission-C")
        #expect(insp.target == nil)
    }

    @Test("ModelFocusState enforces dual-axis precedence, selective reconcile per axis, and atomic reset")
    func modelFocusDualAxisArbitrationEdgeCases() {
        var focus = ModelFocusState()
        #expect(focus.columnHoveredId == nil)
        #expect(focus.rowHoveredId == nil)
        #expect(focus.effectiveFocusedId == nil)

        // Row hover sets effective focus; switching rows ignores stale exit from previous row
        focus.setRowHover("carbon", inside: true)
        #expect(focus.effectiveFocusedId == "carbon")
        focus.setRowHover("argon", inside: true)
        #expect(focus.rowHoveredId == "argon")
        #expect(focus.effectiveFocusedId == "argon")
        focus.setRowHover("carbon", inside: false)
        #expect(focus.rowHoveredId == "argon")

        // Column hover overrides row hover; updating row while column is active does not steal focus
        focus.setColumnHover("neon")
        #expect(focus.effectiveFocusedId == "neon")
        focus.setRowHover("flash", inside: true)
        #expect(focus.rowHoveredId == "flash")
        #expect(focus.effectiveFocusedId == "neon")

        // Reconciling out ONLY the column model falls back cleanly to surviving row focus
        focus.reconcile(validIds: ["flash", "claude"])
        #expect(focus.columnHoveredId == nil)
        #expect(focus.rowHoveredId == "flash")
        #expect(focus.effectiveFocusedId == "flash")

        // Reconciling out ONLY the row model preserves surviving column focus
        focus.setColumnHover("claude")
        #expect(focus.effectiveFocusedId == "claude")
        focus.reconcile(validIds: ["claude", "carbon"])
        #expect(focus.columnHoveredId == "claude")
        #expect(focus.rowHoveredId == nil)
        #expect(focus.effectiveFocusedId == "claude")

        // Passing nil to setRowHover(..., inside: false) does not clobber active row; inside: true clears row
        focus.setRowHover("carbon", inside: true)
        focus.setRowHover(nil, inside: false)
        #expect(focus.rowHoveredId == "carbon")
        focus.setRowHover(nil, inside: true)
        #expect(focus.rowHoveredId == nil)

        // Empty validIds clears everything; reset() clears both populated axes atomically
        focus.setRowHover("carbon", inside: true)
        focus.reconcile(validIds: [])
        #expect(focus.columnHoveredId == nil && focus.rowHoveredId == nil && focus.effectiveFocusedId == nil)

        focus.setColumnHover("carbon")
        focus.setRowHover("argon", inside: true)
        focus.reset()
        #expect(focus == ModelFocusState())
    }

    @Test("BoundedLRUState enforces active-key protection, recency promotion on get/set, and unconditional removeAll")
    func boundedLRUActiveProtectionAndRecencyEdgeCases() {
        // maxEntries <= 0 clamps cleanly to capacity 1
        var single = BoundedLRUState<String, Int>(maxEntries: 0)
        #expect(single.maxEntries == 1)
        single.set(10, for: "a")
        single.set(20, for: "b")
        #expect(single.count == 1)
        #expect(single.keysInLRUOrder == ["b"])
        #expect(single.get("a") == nil)
        #expect(single.get("b") == 20)

        // Repeated access & in-place value overwrite promote recency without duplicating keys
        var lru = BoundedLRUState<String, Int>(maxEntries: 6)
        for (idx, k) in ["k1", "k2", "k3", "k4", "k5"].enumerated() {
            lru.set(idx + 1, for: k)
        }
        // Missing key lookup must not disturb order
        #expect(lru.get("missing") == nil)
        #expect(lru.keysInLRUOrder == ["k1", "k2", "k3", "k4", "k5"])

        // Repeated get on k1 promotes it to MRU; repeated get when already MRU is a stable no-op
        #expect(lru.get("k1") == 1)
        #expect(lru.get("k1") == 1)
        #expect(lru.keysInLRUOrder == ["k2", "k3", "k4", "k5", "k1"])

        // Overwriting existing key k2 updates value, promotes to MRU, and keeps count == 5
        lru.set(200, for: "k2")
        #expect(lru.count == 5)
        #expect(lru.keysInLRUOrder == ["k3", "k4", "k5", "k1", "k2"])
        #expect(lru.get("k2") == 200)

        // Protected trim with maxCount == 0 keeps ONLY present protected keys in exact relative LRU order
        lru.trim(to: 0, keeping: ["k3", "k1", "absent"])
        #expect(lru.count == 2)
        #expect(lru.keysInLRUOrder == ["k3", "k1"])
        #expect(lru.get("k4") == nil && lru.get("k5") == nil && lru.get("k2") == nil)

        // protectedKeys.count > maxCount when all protected keys are present: all protected survive, unprotected evicted oldest-first
        lru.set(6, for: "k6")
        lru.set(7, for: "k7")
        // Order: ["k3", "k1", "k6", "k7"]
        lru.trim(to: 1, keeping: ["k3", "k1", "k7"])
        #expect(lru.count == 3)
        #expect(lru.keysInLRUOrder == ["k3", "k1", "k7"])
        #expect(lru.get("k6") == nil)

        // protectedKeys.count > maxCount when only 1 protected key is actually present -> target maxCount is respected
        lru.set(8, for: "k8")
        lru.set(9, for: "k9")
        // Order: ["k3", "k1", "k7", "k8", "k9"]
        lru.trim(to: 2, keeping: ["k3", "missingA", "missingB", "missingC"])
        #expect(lru.count == 2)
        #expect(lru.keysInLRUOrder == ["k3", "k9"])
        #expect(lru.get("k1") == nil && lru.get("k7") == nil && lru.get("k8") == nil)

        // removeAll clears everything unconditionally even after protected trims, and cache remains reusable
        lru.removeAll()
        #expect(lru.count == 0)
        #expect(lru.keysInLRUOrder.isEmpty)
        #expect(lru.get("k3") == nil && lru.get("k9") == nil)
        lru.trim(to: 0, keeping: ["k3"])
        #expect(lru.count == 0)
        lru.set(42, for: "fresh")
        #expect(lru.count == 1 && lru.get("fresh") == 42)
    }

    // MARK: - Stage 2: LiveProjection, LiveLayoutSignature & Typed SessionDeckMachine

    @Test("LiveProjection caps ordinary children at 2 + .more, keeps urgent/selected/revealed visible, preserves unfiltered hasAnyDelegation, and builds O(1) radarNodeToVisibleRow")
    func liveProjectionMoreCapHoverMapAndLayoutSignature() {
        let now: Double = 1_780_000_000
        let p1 = SessionInfo(pid: 100, sessionId: "agy-1", cwd: "/repo/alpha", status: .busy, updatedAt: now * 1000, source: .antigravity)
        let p2 = SessionInfo(pid: 101, sessionId: "agy-2", cwd: "/repo/beta", status: .idle, updatedAt: (now - 10) * 1000, source: .antigravity)
        let c1 = SessionInfo(pid: 201, sessionId: "tid-1", cwd: "/repo/alpha", status: .busy, updatedAt: now * 1000, source: .codex)
        let c2 = SessionInfo(pid: 202, sessionId: "tid-2", cwd: "/repo/alpha", status: .busy, updatedAt: now * 1000, source: .codex)
        let c3 = SessionInfo(pid: 203, sessionId: "tid-3", cwd: "/repo/alpha", status: .busy, updatedAt: now * 1000, source: .codex)

        func manifest(_ jobId: String, tid: String, pid: Int?, state: DelegationState, startedOffset: Double, endedOffset: Double? = nil) -> DelegationManifestRecord {
            DelegationManifestRecord(
                jobId: jobId, parentConversationId: "agy-1", rootConversationId: "agy-1",
                parentSource: .antigravity, childSource: .codex, childThreadId: tid, childPid: pid,
                round: 1, state: state, lastEventAt: Date(timeIntervalSince1970: now - 2),
                startedAt: Date(timeIntervalSince1970: now - startedOffset),
                endedAt: endedOffset.map { Date(timeIntervalSince1970: now - $0) },
                harness: "agy2codex"
            )
        }
        // 1 urgent error child + 3 ordinary running children under p1
        let mErr = manifest("j-err", tid: "tid-err", pid: nil, state: .failed, startedOffset: 90, endedOffset: 10)
        let mRun1 = manifest("j-r1", tid: "tid-1", pid: 201, state: .running, startedOffset: 60)
        let mRun2 = manifest("j-r2", tid: "tid-2", pid: 202, state: .running, startedOffset: 50)
        let mRun3 = manifest("j-r3", tid: "tid-3", pid: 203, state: .running, startedOffset: 40)

        let res = SessionLogic.reconcileDelegationsDetailed(
            sessions: [p1, p2, c1, c2, c3],
            manifests: [mErr, mRun1, mRun2, mRun3],
            alivePids: [100, 101, 201, 202, 203],
            authorizedOrphanSources: [],
            now: now
        )
        let dkErr = DelegationKey(childSource: .codex, jobId: "j-err", round: 1)
        let dk1 = DelegationKey(childSource: .codex, jobId: "j-r1", round: 1)
        let dk2 = DelegationKey(childSource: .codex, jobId: "j-r2", round: 1)
        let dk3 = DelegationKey(childSource: .codex, jobId: "j-r3", round: 1)

        // Default ALL projection: p1 promoted ONCE to 04.2 (removed from workspace), p2 stays in workspace
        let proj = LiveProjection.build(resolution: res, labels: ["/repo/alpha": "alpha", "/repo/beta": "beta"], doneUnseenKeys: [p2.sessionKey], filter: .all)
        #expect(proj.attentionGroups.count == 1)
        #expect(proj.workspaceSections.map(\.label) == ["beta"])
        #expect(proj.attentionGroups[0].visibleChildren.map(\.key) == [dkErr, dk1, dk2])
        #expect(proj.attentionGroups[0].hiddenOrdinaryCount == 1)
        #expect(!proj.attentionGroups[0].canCollapseMore)
        #expect(proj.orderedRowKeys == [
            .root(p1.sessionKey),
            .delegation(dkErr),
            .delegation(dk1),
            .delegation(dk2),
            .more(parentKey: p1.sessionKey),
            .root(p2.sessionKey),
        ])
        // O(1) radar hover map: visible child -> .delegation, collapsed 3rd child -> .root (still interactive!)
        #expect(proj.radarNodeToVisibleRow[c1.sessionKey] == .delegation(dk1))
        #expect(proj.radarNodeToVisibleRow[c3.sessionKey] == .root(p1.sessionKey))
        #expect(proj.radarInteractiveKeys.contains(c3.sessionKey))
        #expect(proj.hasAnyDelegation)
        #expect(proj.layoutSignature.shouldPersistSharedHeight)

        // Switching to .done filter shows 0 children, yet hasAnyDelegation stays true (prevents 14pt icon column shift!)
        let doneProj = LiveProjection.build(resolution: res, labels: [:], doneUnseenKeys: [p2.sessionKey], filter: .done)
        #expect(doneProj.hasAnyDelegation)
        #expect(doneProj.orderedRowKeys == [.root(p2.sessionKey)])
        #expect(!doneProj.radarInteractiveKeys.contains(c1.sessionKey))
        #expect(!doneProj.layoutSignature.shouldPersistSharedHeight)

        // Expanding .more reveals 3rd child, enables canCollapseMore, and flips hover map to exact child row
        let expandedProj = LiveProjection.build(resolution: res, labels: [:], doneUnseenKeys: [p2.sessionKey], filter: .all, expandedMoreParents: [p1.sessionKey])
        #expect(expandedProj.attentionGroups[0].visibleChildren.map(\.key) == [dkErr, dk1, dk2, dk3])
        #expect(expandedProj.attentionGroups[0].hiddenOrdinaryCount == 0)
        #expect(expandedProj.attentionGroups[0].canCollapseMore)
        #expect(expandedProj.radarNodeToVisibleRow[c3.sessionKey] == .delegation(dk3))
        #expect(!expandedProj.layoutSignature.shouldPersistSharedHeight)

        // Selected/detail-pinned 3rd child stays visible even when not expanded
        let pinnedProj = LiveProjection.build(resolution: res, labels: [:], doneUnseenKeys: [], filter: .all, expandedDetailKey: dk3)
        #expect(pinnedProj.attentionGroups[0].visibleChildren.map(\.key).contains(dk3))
        #expect(!pinnedProj.layoutSignature.shouldPersistSharedHeight)
    }

    @Test("Typed SessionDeckMachine handles screen-order ↑/↓/←/→/↵, single detail drawer, reveal filter reset, stale discard & copy feedback generation")
    func typedSessionDeckMachineWorkflow() {
        let now: Double = 1_780_000_000
        let p1 = SessionInfo(pid: 100, sessionId: "agy-1", cwd: "/repo/a", status: .busy, updatedAt: now * 1000, source: .antigravity)
        let m1 = DelegationManifestRecord(jobId: "j1", parentConversationId: "agy-1", parentSource: .antigravity, childSource: .codex, childThreadId: "t1", childPid: 201, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now - 1), startedAt: Date(timeIntervalSince1970: now - 30), harness: "agy2codex")
        let m2 = DelegationManifestRecord(jobId: "j2", parentConversationId: "agy-1", parentSource: .antigravity, childSource: .codex, childThreadId: "t2", childPid: 202, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now - 1), startedAt: Date(timeIntervalSince1970: now - 20), harness: "agy2codex")
        let m3 = DelegationManifestRecord(jobId: "j3", parentConversationId: "agy-1", parentSource: .antigravity, childSource: .codex, childThreadId: "t3", childPid: 203, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now - 1), startedAt: Date(timeIntervalSince1970: now - 10), harness: "agy2codex")

        let res = SessionLogic.reconcileDelegationsDetailed(sessions: [p1], manifests: [m1, m2, m3], alivePids: [100, 201, 202, 203], authorizedOrphanSources: [], now: now)
        let dk1 = DelegationKey(childSource: .codex, jobId: "j1", round: 1)
        let dk3 = DelegationKey(childSource: .codex, jobId: "j3", round: 1)

        var deck = SessionDeckState()
        func proj() -> LiveProjection {
            LiveProjection.build(resolution: res, labels: [:], doneUnseenKeys: [], filter: deck.filter, expandedMoreParents: deck.expandedMoreParents, expandedDetailKey: deck.expandedDetailKey, selectedRowKey: deck.selectedRowKey)
        }

        // Move down twice: .root -> .delegation(dk1)
        _ = SessionDeckMachine.reduce(&deck, event: .moveSelectionRow(delta: 1, projection: proj()))
        #expect(deck.selectedRowKey == .root(p1.sessionKey))
        _ = SessionDeckMachine.reduce(&deck, event: .moveSelectionRow(delta: 1, projection: proj()))
        #expect(deck.selectedRowKey == .delegation(dk1))
        #expect(deck.pendingScrollTarget == .delegation(dk1))

        // Right arrow opens inline detail drawer; Left arrow closes detail drawer first, then moves to root!
        _ = SessionDeckMachine.reduce(&deck, event: .expandSelectionRow(projection: proj()))
        #expect(deck.expandedDetailKey == dk1)
        _ = SessionDeckMachine.reduce(&deck, event: .collapseSelectionRow(projection: proj()))
        #expect(deck.expandedDetailKey == nil)
        #expect(deck.selectedRowKey == .delegation(dk1))
        _ = SessionDeckMachine.reduce(&deck, event: .collapseSelectionRow(projection: proj()))
        #expect(deck.selectedRowKey == .root(p1.sessionKey))

        // Activating hidden 3rd child before expanding is discarded cleanly (NEVER jumps to root #0!)
        #expect(SessionDeckMachine.reduce(&deck, event: .activateRow(.delegation(dk3), projection: proj())).isEmpty)
        #expect(SessionDeckMachine.reduce(&deck, event: .requestDelegationAction(dk3, projection: proj())).isEmpty)

        // Reveal hidden 3rd child while filtered to .waiting -> switches filter to .all, expands .more, opens detail & scrolls!
        deck.filter = .waiting
        let revEff = SessionDeckMachine.reduce(&deck, event: .revealDelegation(dk3, parentKey: p1.sessionKey, isCurrentlyVisible: false))
        #expect(deck.filter == .all)
        #expect(deck.expandedMoreParents.contains(p1.sessionKey))
        #expect(deck.expandedDetailKey == dk3)
        #expect(deck.selectedRowKey == .delegation(dk3))
        #expect(revEff == [.revealRow(.delegation(dk3))])

        // Collapsing .more while 3rd child is selected/open closes its drawer and moves selection to parent root!
        _ = SessionDeckMachine.reduce(&deck, event: .collapseMore(parentKey: p1.sessionKey, projection: proj()))
        #expect(!deck.expandedMoreParents.contains(p1.sessionKey))
        #expect(deck.expandedDetailKey == nil)
        #expect(deck.selectedRowKey == .root(p1.sessionKey))

        // Copy feedback generation prevents stale timer from clearing newer feedback
        let fb1 = SessionDeckMachine.reduce(&deck, event: .recordCopyFeedback(rowKey: .delegation(dk1), action: .takeover, outcome: .copied))
        #expect(fb1 == [.scheduleCopyFeedbackClear(generation: 1, after: 1.5)])
        _ = SessionDeckMachine.reduce(&deck, event: .recordCopyFeedback(rowKey: .root(p1.sessionKey), action: .compact, outcome: .copied))
        _ = SessionDeckMachine.reduce(&deck, event: .expireCopyFeedback(generation: 1))
        #expect(deck.copyFeedback?.generation == 2)
        _ = SessionDeckMachine.reduce(&deck, event: .expireCopyFeedback(generation: 2))
        #expect(deck.copyFeedback == nil)
    }

    @Test("Stage 2 R2 P0-06/P0-04/P0-08/P1-6: selectionInvalidated discards Return, replay waits for verification, generation-checked scroll consume, viewport layout signature, bounded PanelHeightState & heartbeat-stable root order")
    func stage2R2DeckSelectionScrollViewportAndStableOrder() throws {
        let now: Double = 1_780_000_000
        let pA = SessionInfo(pid: 100, sessionId: "agy-A", cwd: "/repo/a", status: .busy, startedAt: (now - 100) * 1000, updatedAt: (now - 50) * 1000, source: .antigravity)
        let pB = SessionInfo(pid: 101, sessionId: "agy-B", cwd: "/repo/a", status: .busy, startedAt: (now - 60) * 1000, updatedAt: (now - 1) * 1000, source: .antigravity)
        let mB1 = DelegationManifestRecord(jobId: "j-b1", parentConversationId: "agy-B", parentSource: .antigravity, childSource: .codex, childThreadId: "t-b1", childPid: 201, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now - 1), startedAt: Date(timeIntervalSince1970: now - 20), harness: "agy2codex")

        let resFull = SessionLogic.reconcileDelegationsDetailed(sessions: [pA, pB], manifests: [mB1], alivePids: [100, 101, 201], authorizedOrphanSources: [], now: now)
        let resNoChild = SessionLogic.reconcileDelegationsDetailed(sessions: [pA, pB], manifests: [], alivePids: [100, 101], authorizedOrphanSources: [], now: now)
        let dkB1 = DelegationKey(childSource: .codex, jobId: "j-b1", round: 1)

        // 1. P0-06: Fresh deck (.initialUnselected) activates row 0 on Enter
        var freshDeck = SessionDeckState()
        #expect(freshDeck.selectionStatus == .initialUnselected)
        let projFull = LiveProjection.build(resolution: resFull, labels: [:], doneUnseenKeys: [], filter: .all)
        let freshEff = SessionDeckMachine.reduce(&freshDeck, event: .activateSelectedRow(projection: projFull))
        #expect(freshEff == [.jumpToSessionKey(pA.sessionKey)])

        // Select B's child -> scan removes B's child -> selectionStatus becomes .selectionInvalidated -> Enter MUST NOT jump to A!
        var deck = SessionDeckState(selectedRowKey: .delegation(dkB1))
        let projNoChild = LiveProjection.build(resolution: resNoChild, labels: [:], doneUnseenKeys: [], filter: .all)
        _ = SessionDeckMachine.reduce(&deck, event: .syncProjection(projNoChild))
        #expect(deck.selectionStatus == .selectionInvalidated)
        #expect(deck.selectedRowKey == nil)
        // Subsequent sync preserves .selectionInvalidated
        _ = SessionDeckMachine.reduce(&deck, event: .syncProjection(projNoChild))
        #expect(deck.selectionStatus == .selectionInvalidated)
        // Pressing Enter while .selectionInvalidated MUST discard cleanly (never activate pA!)
        let enterAfterVanish = SessionDeckMachine.reduce(&deck, event: .activateSelectedRow(projection: projNoChild))
        #expect(enterAfterVanish.isEmpty)
        // Explicit down arrow re-establishes .selected(row0), and NOW Enter activates row0
        _ = SessionDeckMachine.reduce(&deck, event: .moveSelectionRow(delta: 1, projection: projNoChild))
        #expect(deck.selectionStatus == .selected(.root(pA.sessionKey)))
        #expect(SessionDeckMachine.reduce(&deck, event: .activateSelectedRow(projection: projNoChild)) == [.jumpToSessionKey(pA.sessionKey)])

        // 2. P0-04: requestDelegationReplay emits fingerprint WITHOUT prematurely flipping deck.mode to .blackBox
        var deckReplay = SessionDeckState()
        let repEff = SessionDeckMachine.reduce(&deckReplay, event: .requestDelegationReplay(dkB1, projection: projFull))
        #expect(deckReplay.mode == .live)
        if case .openBlackBoxForDelegation(let fp) = repEff.first {
            #expect(fp.key == dkB1)
            #expect(fp.verifiedThreadId == "t-b1")
        } else {
            Issue.record("Expected .openBlackBoxForDelegation(fingerprint:)")
        }

        // 3. P0-08: consumeScrollTarget(generation:) ignores stale callback from an earlier reveal
        var deckScroll = SessionDeckState()
        _ = SessionDeckMachine.reduce(&deckScroll, event: .revealDelegation(dkB1, parentKey: pB.sessionKey, isCurrentlyVisible: true))
        let gen1 = deckScroll.scrollTargetGeneration
        _ = SessionDeckMachine.reduce(&deckScroll, event: .moveSelectionRow(delta: -1, projection: projFull))
        let gen2 = deckScroll.scrollTargetGeneration
        #expect(gen2 > gen1)
        _ = SessionDeckMachine.reduce(&deckScroll, event: .consumeScrollTarget(generation: gen1))
        #expect(deckScroll.pendingScrollTarget != nil)
        _ = SessionDeckMachine.reduce(&deckScroll, event: .consumeScrollTarget(generation: gen2))
        #expect(deckScroll.pendingScrollTarget == nil)

        // 4. P1-6: Viewport-aware LiveLayoutSignature, heartbeat-stable root order & bounded PanelHeightState memory
        let projCompact = LiveProjection.build(resolution: resFull, labels: [:], doneUnseenKeys: [], filter: .all, availableListHeightPt: 180)
        let projTall = LiveProjection.build(resolution: resFull, labels: [:], doneUnseenKeys: [], filter: .all, availableListHeightPt: 600)
        #expect(projCompact.layoutSignature.viewportHeightBucket == 0)
        #expect(projTall.layoutSignature.viewportHeightBucket == 2)
        // Heartbeat tick updating pB.updatedAt newer than pA MUST NOT swap pA and pB (same status, pA started earlier)
        let pBHeartbeat = SessionInfo(pid: 101, sessionId: "agy-B", cwd: "/repo/a", status: .busy, startedAt: (now - 60) * 1000, updatedAt: (now + 99) * 1000, source: .antigravity)
        let resHeartbeat = SessionLogic.reconcileDelegationsDetailed(sessions: [pBHeartbeat, pA], manifests: [], alivePids: [100, 101], authorizedOrphanSources: [], now: now + 99)
        let projHb = LiveProjection.build(resolution: resHeartbeat, labels: [:], doneUnseenKeys: [], filter: .all)
        #expect(projHb.workspaceSections[0].groups.map(\.session.sessionId) == ["agy-A", "agy-B"])

        // PanelHeightState memory stays strictly bounded at maxMemoryEntries (64)
        var heightState = PanelHeightState<Int>(initialKey: 0, maxMemoryEntries: 64)
        for k in 0..<100 {
            _ = heightState.recordMeasurement(for: k, height: 300.0 + Double(k))
        }
        #expect(heightState.memory.count == 64)
        #expect(heightState.memory[0] != nil) // activeKey protected!

        // 5. R2 P1-3: collapseMore clears stale pendingScrollTarget & bumps generation so revealed 3rd child is NOT pinned visible
        let mC1 = DelegationManifestRecord(jobId: "c1", parentConversationId: "agy-A", parentSource: .antigravity, childSource: .codex, childPid: 501, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now), startedAt: Date(timeIntervalSince1970: now - 30))
        let mC2 = DelegationManifestRecord(jobId: "c2", parentConversationId: "agy-A", parentSource: .antigravity, childSource: .codex, childPid: 502, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now), startedAt: Date(timeIntervalSince1970: now - 20))
        let mC3 = DelegationManifestRecord(jobId: "c3", parentConversationId: "agy-A", parentSource: .antigravity, childSource: .codex, childPid: 503, round: 105, state: .running, lastEventAt: Date(timeIntervalSince1970: now), startedAt: Date(timeIntervalSince1970: now - 10))
        let res3 = SessionLogic.reconcileDelegationsDetailed(sessions: [pA], manifests: [mC1, mC2, mC3], alivePids: [100, 501, 502, 503], authorizedOrphanSources: [], now: now)
        let dk3 = DelegationKey(childSource: .codex, jobId: "c3", round: 105)
        var deckCollapse = SessionDeckState()
        _ = SessionDeckMachine.reduce(&deckCollapse, event: .revealDelegation(dk3, parentKey: pA.sessionKey, isCurrentlyVisible: false))
        let genBeforeCollapse = deckCollapse.scrollTargetGeneration
        #expect(deckCollapse.pendingScrollTarget == .delegation(dk3))
        let projExpanded = LiveProjection.build(
            resolution: res3, labels: [:], doneUnseenKeys: [], filter: .all,
            expandedMoreParents: deckCollapse.expandedMoreParents,
            expandedDetailKey: deckCollapse.expandedDetailKey,
            selectedRowKey: deckCollapse.selectedRowKey,
            revealedDelegationKey: deckCollapse.pendingScrollTarget?.delegationKey
        )
        #expect(projExpanded.visibleDelegationKeys.contains(dk3))
        // R2 P1-5: round >= 100 child triggers tallChildRowBucket == 1!
        #expect(projExpanded.layoutSignature.tallChildRowBucket == 1)
        let projLargeText = LiveProjection.build(
            resolution: res3, labels: [:], doneUnseenKeys: [], filter: .all,
            expandedMoreParents: deckCollapse.expandedMoreParents,
            usesLargeTypeForChildren: true
        )
        #expect(projLargeText.layoutSignature.tallChildRowBucket == 3)

        _ = SessionDeckMachine.reduce(&deckCollapse, event: .collapseMore(parentKey: pA.sessionKey, projection: projExpanded))
        #expect(deckCollapse.pendingScrollTarget == nil)
        #expect(deckCollapse.scrollTargetGeneration > genBeforeCollapse)
        let projCollapsed = LiveProjection.build(
            resolution: res3, labels: [:], doneUnseenKeys: [], filter: .all,
            expandedMoreParents: deckCollapse.expandedMoreParents,
            expandedDetailKey: deckCollapse.expandedDetailKey,
            selectedRowKey: deckCollapse.selectedRowKey,
            revealedDelegationKey: deckCollapse.pendingScrollTarget?.delegationKey
        )
        #expect(!projCollapsed.visibleDelegationKeys.contains(dk3))

        // R2 P1-5: Expanded orphan detail sets hasExpandedOrphanDetail & blocks shared height persistence
        let mOrph = DelegationManifestRecord(jobId: "orph-1", parentConversationId: nil, parentSource: .antigravity, childSource: .codex, childPid: 509, round: 1, state: .running, lastEventAt: Date(timeIntervalSince1970: now), startedAt: Date(timeIntervalSince1970: now - 10))
        let resOrph = SessionLogic.reconcileDelegationsDetailed(sessions: [], manifests: [mOrph], alivePids: [509], authorizedOrphanSources: [.codex], now: now)
        let orphKey = try #require(resOrph.sessions.first?.sessionKey)
        let projOrphOpen = LiveProjection.build(resolution: resOrph, labels: [:], doneUnseenKeys: [], filter: .all, expandedOrphanKey: orphKey)
        #expect(projOrphOpen.layoutSignature.hasExpandedOrphanDetail)
        #expect(projOrphOpen.layoutSignature.hasTransientLayoutState)
        #expect(!projOrphOpen.layoutSignature.shouldPersistSharedHeight)

        let orphan = try #require(resOrph.orphanBySessionKey[orphKey])
        let pilaOrphan = LiveProjection.build(resolution: resOrph, labels: [:], doneUnseenKeys: [], filter: .all,
                                              expandedOrphanKey: orphKey, visualMode: .pila)
        #expect(PilaLiveDetail.allCases.filter { $0.isVisible(in: pilaOrphan.layoutSignature) } == [.orphan])
        let filtered = LiveProjection.build(resolution: resOrph, labels: [:], doneUnseenKeys: [], filter: .done,
                                            expandedOrphanKey: orphKey, visualMode: .pila)
        #expect(PilaLiveDetail.allCases.allSatisfy { !$0.isVisible(in: filtered.layoutSignature) })
        #expect(filtered.layoutSignature.pilaListHeightPt == 166)
        #expect(pilaOrphan.layoutSignature.pilaListHeightPt == 130 + Int(orphan.pilaDetailHeight(codexAvailable: false)))
    }
}

extension UIStateTests {
    @Test("Click and Return retain the rendered orphan job, run and authorization epoch")
    func interactiveOrphanRootActivation() throws {
        let child = SessionInfo(pid: 42, sessionId: "thread", cwd: "/repo", status: .busy, source: .codex)
        let key = child.sessionKey
        func resolve(_ job: String, _ run: String) -> DelegationResolution {
            let manifest = DelegationManifestRecord(jobId: job, childThreadId: child.sessionId, childPid: child.pid,
                state: .running, lastEventAt: Date(timeIntervalSince1970: 99), runId: run)
            return SessionLogic.reconcileDelegationsDetailed(sessions: [child], manifests: [manifest],
                alivePids: [42], authorizedOrphanSources: [.codex], now: 100)
        }
        let original = resolve("job", "run-1")
        let item = try #require(original.orphanBySessionKey[key])
        #expect(item.kind == .matchedLive)
        for mode in [TelemetryVisualMode.classic, .instrument, .pila] {
            let projection = LiveProjection.build(resolution: original, labels: [:], doneUnseenKeys: [], filter: .all,
                visualMode: mode, sourceAuthEpoch: 7)
            let click = try #require(projection.orphanFingerprint(for: key))
            #expect(click.matches(item) && click.sourceAuthEpoch == 7)
            for event in [SessionDeckEvent.activateRow(.root(key), projection: projection), .activateSelectedRow(projection: projection)] {
                var deck = SessionDeckState()
                let effects = SessionDeckMachine.reduce(&deck, event: event)
                #expect(effects == [.jumpToSessionKey(key, orphan: click)])
                guard case .jumpToSessionKey(_, let fingerprint?) = effects.first else { continue }
                func focus(_ current: DelegationResolution, epoch: UInt64 = 7, enabled: Set<AgentSource> = [.codex],
                           target: Bool = true) -> DelegationActionVerificationResult {
                    SessionLogic.verifyDelegationFocusChild(fingerprint: fingerprint, currentResolution: current,
                        enabledSources: enabled, currentSourceAuthEpoch: epoch, hasInteractiveTarget: target)
                }
                #expect(focus(original) == .verifiedFocusChild(childSessionKey: key))
                for stale in [focus(original, epoch: 8), focus(resolve("job", "run-2")), focus(resolve("other", "run-1")),
                              focus(original, target: false), focus(original, enabled: []), focus(.empty)] {
                    #expect(stale == .stale(reason: "taskUpdated"))
                }
            }
        }
    }

    @Test("M4 row action priority and turn-specific copy availability")
    func delegationRowAction() {
        func child(_ state: DelegationState, source: AgentSource = .codex,
                   backend: String = "app-server", turn: String? = nil) -> DelegationItem {
            DelegationItem(key: DelegationKey(childSource: source, jobId: "job", round: 1),
                parentSessionKey: SessionKey(source: .antigravity, rawId: "parent"),
                manifestThreadId: "thread-123", childSource: source, round: 1, state: state,
                kind: state.needsParentInput ? .needParentInput : .syntheticActive, urgency: .none,
                harness: "agy2codex", actionCapability: .copyHandoffOnly(command: "agy2codex takeover job"),
                backend: backend, activeTurnId: turn)
        }
        #expect(child(.needParentInput).rowAction(codexAvailable: true) == .parent)
        #expect(child(.running).rowAction(codexAvailable: true) == .codex)
        #expect(child(.running).rowAction(codexAvailable: false) == .copy(.watch))
        #expect(child(.running, source: .claudeCode).rowAction(codexAvailable: true) == .copy(.watch))
        #expect(child(.running, backend: "exec").rowAction(codexAvailable: false) == .copy(.handoffOnly))
        #expect(child(.running, backend: "exec", turn: "one").steerCommand == nil)
        #expect(child(.running).steerCommand == nil)
        #expect(child(.running, turn: "one").steerCommand != nil)
        #expect(child(.needParentInput, turn: "one").steerCommand == nil)
        #expect(child(.starting).watchCommand == nil)
    }
}

extension UIStateTests {
    @Test("Live action effects bind the rendered epoch, including keyboard and replay paths")
    func delegationEpochEffects() throws {
        let parent = SessionInfo(pid: 1, sessionId: "p", cwd: "/repo", status: .busy)
        let key = DelegationKey(childSource: .codex, jobId: "job", round: 105)
        for mode in [TelemetryVisualMode.classic, .instrument, .pila] {
            for capability in [DelegationActionCapability.copyTakeover(command: "take"),
                               .copyResume(command: "resume"), .copyHandoffOnly(command: "manual"), .jumpParent] {
                let item = DelegationItem(key: key, parentSessionKey: parent.sessionKey, childSource: .codex,
                    round: key.round, state: .running, kind: .syntheticActive, urgency: .none,
                    actionCapability: capability, handoffOnlyCommand: "manual", runId: "run")
                let resolution = DelegationResolution(sessions: [parent],
                    delegationsByParent: [parent.sessionKey: [item]], itemByKey: [key: item])
                let projection = LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                    filter: .all, visualMode: mode, sourceAuthEpoch: 42)
                #expect(projection.sourceAuthEpoch == 42)
                var deck = SessionDeckState()
                let requests: [SessionDeckEvent] = [.requestDelegationAction(key, projection: projection),
                    .requestDelegationHandoffOnly(key, projection: projection), .requestDelegationReplay(key, projection: projection)]
                for request in requests {
                    let effects = SessionDeckMachine.reduce(&deck, event: request)
                    let effect = try #require(effects.first)
                    switch effect {
                    case .copyDelegationCommand(let fp, let action):
                        #expect(fp.sourceAuthEpoch == 42)
                        #expect(fp.expectedCommand == SessionLogic.resolvedCopyCommand(for: item, action: action))
                        for epoch: UInt64 in [42, 43] {
                            let result = SessionLogic.verifyDelegationCopyAction(fingerprint: fp, action: action,
                                currentResolution: resolution, enabledSources: [.codex], currentSourceAuthEpoch: epoch)
                            #expect(result.isStale == (epoch != 42))
                        }
                    case .openBlackBoxForDelegation(let fp), .focusDelegationParent(let fp):
                        #expect(fp.sourceAuthEpoch == 42 && fp.matches(item))
                    default: Issue.record("Unexpected delegation effect")
                    }
                }
                let activation = PilaRowActivation(row: .delegation(key), projection: projection, epoch: 42,
                    visibility: LiveSourceVisibility(active: [.antigravity, .codex]))
                #expect(activation.fingerprint?.sourceAuthEpoch == 42)
            }
        }
    }

    @Test("Delegation preview maps steer markers to fixed phrases without reflecting payloads")
    func localizedSteerMarkers() {
        let markers = ["delivered", "not_observed", "unverifiable", "pending", "failed", "private"]
        let lines = markers.map { marker in
            #"{"type":"steer.\#(marker)","message":"private","error":"private","prompt":"private"}"#
        }
        let entries = SessionLogic.parseDelegationStreamTail(data: Data(lines.joined(separator: "\n").utf8), maxEntries: 6)
        #expect(entries.compactMap(\.localizedSummaryKey) == ["delegationSteerDelivered", "delegationSteerNotObserved",
            "delegationSteerUnverifiable", "delegationSteerPending", "delegationSteerFailed", "delegationSteerUpdate"])
        #expect(entries.allSatisfy { !$0.summary.contains("private") })
        let command = DelegationStreamPreviewEntry(id: 1, kind: .command, summary: "steer.delivered", timestamp: nil)
        #expect(command.localizedSummaryKey == nil)
    }
}
