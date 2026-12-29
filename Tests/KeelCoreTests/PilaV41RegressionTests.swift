import Foundation
import Testing
@testable import KeelCore

@Suite("Pila v4.1 · brand, LIVE and PLAN")
struct PilaV41RegressionTests {
    @Test func allS1BrandsUseMatricesByDefault() {
        #expect(AgentSource.allCases.filter(PilaBrandStyle.usesVector).isEmpty)
        #expect([12, 15, 16].map(PilaBrandStyle.vectorSize) == [12, 15, 16])
    }

    @Test func attentionIsOnePrefixAndPagesFollowVisibleKeyboardOrder() throws {
        let parent = SessionInfo(pid: 1, sessionId: "A", cwd: "/repo", status: .waiting,
                                 waitingFor: "permission prompt")
        let owner = parent.sessionKey
        func child(_ name: String, urgent: Bool = false) -> DelegationItem {
            DelegationItem(key: .init(childSource: .codex, jobId: name, round: 1),
                           parentSessionKey: owner, childSource: .codex, round: 1,
                           state: urgent ? .needParentInput : .running,
                           kind: urgent ? .needParentInput : .syntheticActive, urgency: urgent ? .waiting : .none)
        }
        let x = child("X"), y = child("Y", urgent: true), z = child("Z")
        let attention: [LiveRowKey] = [.root(owner), .delegation(y.key)]
        let visible = attention + [.delegation(x.key)]
        for overflow in [false, true] {
            let children = overflow ? [x, y, z] : [x, y]
            let resolution = DelegationResolution(sessions: [parent, parent],
                delegationsByParent: [owner: children + [x, y]],
                itemByKey: Dictionary(uniqueKeysWithValues: children.map { ($0.key, $0) }))
            let projection = LiveProjection.buildPilaV41(resolution: resolution, labels: [:], doneUnseenKeys: [],
                                                          filter: .all, maxOrdinaryChildrenPerParent: 1)
            let expected = overflow ? visible + [.more(parentKey: owner)] : visible
            #expect(projection.pilaAttentionKeys == attention)
            #expect(projection.orderedRowKeys == expected)
            #expect(Set(expected).count == projection.orderedRowKeys.count)
            let sections = projection.workspaceSections.flatMap { projection.orderedRowKeys[$0.pilaRowRange] }
            #expect(projection.pilaAttentionKeys + sections == expected)
            #expect(projection.visibleDelegationKeys == [x.key, y.key])
            #expect(projection.layoutSignature.pilaListHeightPt == 211 + (overflow ? 24 : 0))
            for (i, item) in [y, x].enumerated() {
                let page = projection.pilaDetailPage(for: .delegation(item.key))
                #expect(page.index == i + 1 && page.count == 2)
            }

            var deck = SessionDeckState()
            let visibility = LiveSourceVisibility(active: Set(AgentSource.allCases))
            for row in expected {
                SessionDeckMachine.reduce(&deck, event: .moveSelectionRow(delta: 1, projection: projection))
                #expect(deck.selectedRowKey == row)
                let click = PilaRowActivation(row: row, projection: projection, epoch: 1, visibility: visibility)
                #expect(click.event(in: projection, resolution: resolution, enabled: visibility.active,
                                    epoch: 1, current: visibility, expanded: nil) != nil)
            }
            if overflow {
                let expanded = LiveProjection.buildPilaV41(resolution: resolution, labels: [:], doneUnseenKeys: [],
                    filter: .all, expandedMoreParents: [owner], maxOrdinaryChildrenPerParent: 1)
                #expect(expanded.orderedRowKeys == visible + [.delegation(z.key), .more(parentKey: owner)])
                let page = expanded.pilaDetailPage(for: .delegation(z.key))
                #expect(page.index == 3 && page.count == 3)
            }
        }
    }

    @Test func planEscRemovesOneLayerAndDirectRemovalPreservesOtherEntries() {
        typealias Layer = PlanExpansionState.Layer
        var stack = PilaEscapeStack()
        var state = PlanExpansionState()
        let a = AgentSource.antigravity, b = AgentSource.claudeCode
        let all = Set(AgentSource.allCases)
        func send(_ event: PlanExpansionState.Event, active: Set<AgentSource>? = nil) {
            let before = state
            state.apply(event, active: active ?? all, mode: .pila, onPlan: true)
            let delta = state.changes(from: before)
            #expect(delta.push.count <= 1)
            for layer in delta.remove { stack.remove(id: layer.id) }
            for layer in delta.push { stack.push(id: layer.id) }
        }
        func escape(_ expected: Layer) {
            #expect(stack.top?.id == expected.id)
            let depth = stack.entries.count
            stack.dismissTop()
            send(.dismiss(expected))
            #expect(stack.entries.count == depth - 1)
        }
        send(.toggleOverflow(a))
        send(.select(.codex))
        send(.toggleOverflow(b))
        escape(.overflow(b))
        #expect(state.detail == .codex && state.overflows == [a])
        escape(.detail(.codex))
        #expect(state.detail == nil && state.overflows == [a])
        escape(.overflow(a))
        #expect(stack.top == nil)

        send(.toggleOverflow(a))
        send(.toggleOverflow(b))
        escape(.overflow(b))
        #expect(state.overflows == [a])
        send(.toggleOverflow(b))
        send(.toggleOverflow(a))
        #expect(stack.entries.map(\.id) == [Layer.overflow(b).id])
        send(.select(.codex))
        send(.disclose(true))
        send(.sourcesChanged, active: [a, .codex])
        #expect(state.overflows.isEmpty)
        escape(.login)
        escape(.detail(.codex))
        #expect(stack.top == nil)
        send(.toggleOverflow(a))
        send(.availability(detail: nil, overflow: []))
        #expect(stack.top == nil)
    }

    @Test func loginFollowsOnlyTheMountedCodexDetail() {
        let both: Set<AgentSource> = [.codex, .antigravity]
        var state = PlanExpansionState()
        state.apply(.disclose(true), active: [.codex], mode: .pila, onPlan: true)
        #expect(state.login)
        state.apply(.sourcesChanged, active: both, mode: .pila, onPlan: true)
        #expect(!state.login && state.detail == nil)
        state.apply(.sourcesChanged, active: [.codex], mode: .pila, onPlan: true)
        #expect(!state.login)
        for event in [PlanExpansionState.Event.select(nil), .select(.antigravity), .close,
                      .availability(detail: nil, overflow: [])] {
            state.apply(.select(.codex), active: both, mode: .pila, onPlan: true)
            state.apply(.disclose(true), active: both, mode: .pila, onPlan: true)
            #expect(state.login)
            state.apply(event, active: both, mode: .pila, onPlan: true)
            #expect(!state.login)
        }
        for mode in TelemetryVisualMode.allCases {
            state.apply(.disclose(true), active: both, mode: mode, onPlan: true)
            #expect(state.login == (mode != .pila))
            state.apply(.sourcesChanged, active: [.antigravity], mode: mode, onPlan: true)
            #expect(!state.login)
            state.apply(.disclose(true), active: [.codex], mode: mode, onPlan: true)
            state.apply(.sourcesChanged, active: [.codex], mode: mode, onPlan: false)
            #expect(!state.login)
        }
    }

    @Test func planCardsUseOuterViewportAndTransientHeight() throws {
        // The app renderer additionally checks real PanelHeightKeys and live fitting heights.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Sources/Views_PilaPlan.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let cards = try #require(source.components(separatedBy: "private struct PilaPlanCards:").dropFirst().first?
            .components(separatedBy: "private struct PilaPlanGauge:").first)
        #expect(!cards.contains("ScrollView"))
        #expect(cards.contains(".id(\"plan-detail\")"))
        var state = PanelHeightState<AgentSource?>(initialKey: nil)
        _ = state.recordMeasurement(for: nil, height: 277)
        for source in AgentSource.allCases {
            let detail = PilaPlanDetail.expandedSource(source, mode: .pila, onPlan: true)
            _ = state.switchKey(to: detail)
            _ = state.recordMeasurement(for: detail, height: 610, remember: detail == nil)
            #expect(state.currentHeight == 610 && state.memory.count == 1 && state.memory[detail] == nil)
            _ = state.switchKey(to: nil)
            #expect(state.currentHeight == 277)
        }
    }
}

extension PilaV41RegressionTests {
    @Test("420pt delegation and orphan budgets reserve drawer-only rows at the overflow boundary")
    func v2DrawerBudgets() {
        let parent = SessionInfo(pid: 1, sessionId: "parent", cwd: "/repo", status: .busy)
        let key = DelegationKey(childSource: .codex, jobId: "job", round: 123)
        for orphan in [false, true] {
            func fixture(_ extended: Bool) -> DelegationItem {
                DelegationItem(key: key, parentSessionKey: orphan ? nil : parent.sessionKey,
                    childSource: .codex, round: key.round, state: .running, kind: .syntheticActive,
                    urgency: .none, workDir: "/" + String(repeating: "very-long-directory/", count: 50),
                    mode: extended ? "readonly" : nil, protectionState: extended ? .stopUnconfirmed : .normal,
                    contextTelemetry: extended ? .init(contextWindowFillPct: 78, compactionCount: 1) : nil,
                    lineage: extended ? .init(kind: .fork, sourceJobId: "prior-job") : nil)
            }
            let plain = fixture(false), rich = fixture(true)
            #expect(plain.pilaDetailHeight(codexAvailable: false) == 176)
            #expect(rich.pilaDetailHeight(codexAvailable: false) == 176 + 10 + 5 * 17)
            for mode in [TelemetryVisualMode.pila, .classic, .instrument] {
                let metrics = LiveLayoutHeightMetrics.forVisualMode(mode)
                func signature(_ item: DelegationItem, expanded: Bool, budget: Double = 800) -> LiveLayoutSignature {
                    let resolution = DelegationResolution(sessions: [parent],
                        delegationsByParent: orphan ? [:] : [parent.sessionKey: [item]],
                        orphanDelegations: orphan ? [item] : [], itemByKey: [key: item],
                        orphanBySessionKey: orphan ? [parent.sessionKey: item] : [:])
                    return LiveProjection.build(resolution: resolution, labels: [:], doneUnseenKeys: [],
                        filter: .all, expandedDetailKey: expanded && !orphan ? key : nil,
                        expandedOrphanKey: expanded && orphan ? parent.sessionKey : nil,
                        availableListHeightPt: budget, visualMode: mode).layoutSignature
                }
                let collapsed = signature(plain, expanded: false)
                #expect(collapsed == signature(rich, expanded: false))
                let expected: Double
                if mode == .pila {
                    expected = Double(collapsed.pilaListHeightPt) + rich.pilaDetailHeight(codexAvailable: false)
                    #expect(signature(rich, expanded: true).pilaListHeightPt == Int(expected))
                } else {
                    #expect(plain.detailHeight(metrics: metrics) == 96)
                    #expect(rich.detailHeight(metrics: metrics) == 96 + 18 + 29 + 17 + 17)
                    expected = metrics.sectionHeaderPt + metrics.parentRowPt + (orphan ? 0 : metrics.tallChildRowPt)
                        + rich.detailHeight(metrics: metrics)
                }
                #expect(!signature(plain, expanded: true, budget: expected).isOverflow)
                #expect(signature(rich, expanded: true, budget: expected).isOverflow)
                #expect(!signature(rich, expanded: true, budget: expected + 1).isOverflow)
            }
        }
    }

    @Test("Shipped delegation strings cover all four locales, manual custody and compact register width")
    func localizedV2Drawers() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let file = directory.appendingPathComponent("../../Sources/Localization.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        let protection = ["Quarantined", "TakeoverPending", "StopUnconfirmed", "HumanHeld", "HandedBack", "Unverified"]
        let risks = ["RiskTakeover", "CodexRisk", "RiskHandoffOnly"]
        let manualKeys = ["CopyHandoff", "ActionCopyHandoff", "A11yCopyHandoffFmt"]
        let keys = protection + protection.map { $0 + "Note" } + risks + manualKeys + [
            "ReadOnly", "ContextFmt", "CompactFmt", "HandoffRecommended", "SteerTemplateHelp",
            "SteerDelivered", "SteerNotObserved", "SteerUnverifiable", "SteerPending", "SteerFailed", "SteerUpdate",
            "HandoffFrom", "ForkedFrom", "Protection", "Context", "Lineage", "CodexViewOnly", "CodexHelp"
        ]
        let banned = ["releases its lock", "release the repo lock", "释放仓库锁", "释放锁", "釋放儲存庫鎖", "釋放鎖",
                      "ロックを解除", "ロックが解放"]
        for (locale, manual) in [("en", "Manual Takeover"), ("zhHans", "手动接管"), ("zhHant", "手動接管"), ("ja", "手動引継")] {
            let table = try #require(source.components(separatedBy: ".\(locale): [").dropFirst().first)
            let entries = try #require(table.components(separatedBy: "\n    ],").first)
            var values = [String: String]()
            for suffix in keys {
                let marker = "\"delegation\(suffix)\":"
                let matches = entries.components(separatedBy: marker)
                try #require(matches.count == 2, "\(locale) · \(suffix)")
                let line = try #require(matches[1].split(separator: "\n").first)
                let literal = line.trimmingCharacters(in: .whitespaces).dropLast()
                let phrase = try JSONDecoder().decode(String.self, from: Data(literal.utf8))
                #expect(!phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                values[suffix] = phrase
            }
            for key in risks {
                let text = try #require(values[key])
                #expect(!banned.contains(where: text.lowercased().contains))
                #expect(text.contains("agy2codex handback <jobId>"))
            }
            for key in manualKeys {
                #expect(values[key]?.lowercased().contains(manual.lowercased()) == true)
            }
            #expect(values["SteerTemplateHelp"]?.contains("--message \"\"") == true)
            #expect(values["A11yCopyHandoffFmt"]?.contains("R%d") == true)
            let item = DelegationItem(key: .init(childSource: .codex, jobId: "job", round: 123),
                childSource: .codex, round: 123, state: .running, kind: .syntheticActive, urgency: .none,
                mode: "readonly", contextTelemetry: .init(contextWindowFillPct: 78, compactionCount: 1))
            let strip = item.compactMetadata { values[String($0.dropFirst("delegation".count))]! }.text
            #expect(strip.contains("78%") && strip.contains("1"))
            // The static Pila card has 352pt of content and a 104pt key column.
            let width = strip.unicodeScalars.reduce(0) { $0 + ($1.isASCII ? 7 : 11) }
            #expect(width <= 352 - 104)
        }
    }
}
