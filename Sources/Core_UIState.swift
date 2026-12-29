import Foundation

// Interactive UI state machines: Sessions deck/keys, cursor stack, focus arbiters,
// chart inspection, panel height, bounded LRU, animation gate & tab transitions.
public enum SessionDeckMode: String, CaseIterable, Equatable, Sendable { case live, blackBox }

// MARK: - Stage 2 Typed Live Row Keys, Layout Signature & Projection

public enum LiveRowKey: Hashable, Equatable, Sendable {
    case root(SessionKey)
    case delegation(DelegationKey)
    case more(parentKey: SessionKey)

    public var rootSessionKey: SessionKey? {
        if case .root(let k) = self { return k }
        return nil
    }

    public var delegationKey: DelegationKey? {
        if case .delegation(let k) = self { return k }
        return nil
    }

    public var moreParentKey: SessionKey? {
        if case .more(let k) = self { return k }
        return nil
    }
}

public enum LiveCopyAction: String, Codable, Equatable, Hashable, Sendable {
    case watch
    case steer
    case takeover
    case resume
    case handoffOnly
    case compact
}

extension LiveCopyAction {
    var delegationLabelKey: String {
        switch self {
        case .compact: "contextCompactHint"
        case .watch: "delegationCopyWatch"
        case .steer: "delegationCopySteer"
        case .takeover: "delegationCopyTakeover"
        case .resume: "delegationCopyResume"
        case .handoffOnly: "delegationCopyHandoff"
        }
    }
}

public enum DelegationRowAction: Equatable, Sendable {
    case parent, codex, copy(LiveCopyAction), starting, none
}

extension DelegationItem {
    public func rowAction(codexAvailable: Bool) -> DelegationRowAction {
        if state.needsParentInput || kind == .needParentInput {
            return parentSessionKey != nil ? .parent : .none
        }
        if codexAvailable, codexThreadURL != nil { return .codex }
        let restricted = protectionState.blocksMutatingCommands
        if backend == "app-server" || isReadOnlyMode || restricted, watchCommand != nil { return .copy(.watch) }
        if restricted { return parentSessionKey == nil ? .none : .parent }
        switch actionCapability {
        case .jumpParent: return .parent
        case .copyTakeover: return isReadOnlyMode ? .none : .copy(.takeover)
        case .copyResume: return .copy(.resume)
        case .copyHandoffOnly: return isReadOnlyMode ? .none : .copy(.handoffOnly)
        case .awaitingThread: return .starting
        case .none: return .none
        }
    }

    public var phaseCue: String? {
        guard state == .running else { return nil }
        switch phase {
        case "thinking": return "THINK"
        case "executing_command": return "CMD"
        case "editing_files": return "EDIT"
        case "responding": return "REPLY"
        case "finalizing": return "FINAL"
        case "planning": return "PLAN"
        case "calling_mcp": return "MCP"
        case "searching_web": return "WEB"
        default: return nil
        }
    }
}

extension DelegationItem {
    private var protectionKeys: (badge: String, note: String)? {
        switch protectionState {
        case .normal: return nil
        case .quarantined: return ("delegationQuarantined", "delegationQuarantinedNote")
        case .takeoverPending: return ("delegationTakeoverPending", "delegationTakeoverPendingNote")
        case .stopUnconfirmed: return ("delegationStopUnconfirmed", "delegationStopUnconfirmedNote")
        case .humanHeld: return ("delegationHumanHeld", "delegationHumanHeldNote")
        case .handedBack: return ("delegationHandedBack", "delegationHandedBackNote")
        case .malformed: return ("delegationUnverified", "delegationUnverifiedNote")
        }
    }

    public var protectionBadgeKey: String? { protectionKeys?.badge }
    public var protectionNoteKey: String? { protectionKeys?.note }

    public var supportsTakeoverCopy: Bool {
        if case .copyTakeover = actionCapability { return !protectionState.blocksMutatingCommands }
        return false
    }

    public func codexLinkTooltipKey(harnessAllowsTakeover: Bool? = nil) -> String {
        guard state == .running else { return "delegationCodexHelp" }
        return (harnessAllowsTakeover ?? supportsTakeoverCopy) ? "delegationCodexRisk" : "delegationCodexViewOnly"
    }

    public var compactLineage: (prefixKey: String, shortJobId: String)? {
        guard let lineage, SessionLogic.isSafeAgy2CodexJobId(lineage.sourceJobId) else { return nil }
        let id = lineage.sourceJobId
        let lower = id.lowercased()
        guard !["secret", "token", "password", "api_key", "api-key", "credential"].contains(where: lower.contains),
              !["sk-", "ghp_", "github_pat_", "xoxb-", "bearer", "akia"].contains(where: lower.hasPrefix) else { return nil }
        let prefix = lineage.kind == .handoff ? "delegationHandoffFrom" : "delegationForkedFrom"
        return (prefix, id.count <= 14 ? id : id.prefix(4) + "…" + id.suffix(6))
    }

    var hasCompactMetadata: Bool {
        let metrics = effectiveDisplayTelemetry
        return isReadOnlyMode || metrics?.contextWindowFillPct != nil || metrics?.compactionCount != nil
    }

    var handoffHintWithoutStrip: Bool {
        !hasCompactMetadata && effectiveDisplayTelemetry?.handoffRecommended == true
    }

    /// Keep recommendations out of the visible strip. Format without narrowing untrusted numbers to Int32.
    public func compactMetadata(localize: (String) -> String) -> (text: String, handoffRecommended: Bool) {
        var parts: [String] = []
        let metrics = effectiveDisplayTelemetry
        if isReadOnlyMode { parts.append(localize("delegationReadOnly")) }
        if let percent = metrics?.contextWindowFillPct {
            parts.append(String(format: localize("delegationContextFmt"), percent.rounded()))
        }
        if let count = metrics?.compactionCount {
            parts.append(String(format: localize("delegationCompactFmt"), Int64(count)))
        }
        return (parts.joined(separator: " · "), metrics?.handoffRecommended == true)
    }

    var readOnlyTakeoverNoteKey: String? {
        guard isReadOnlyMode, !protectionState.blocksMutatingCommands else { return nil }
        if supportsTakeoverCopy { return "delegationRiskTakeover" }
        return drawerCopyActions.contains(.handoffOnly) ? "delegationRiskHandoffOnly" : nil
    }
}

extension DelegationStreamPreviewEntry {
    public var localizedSummaryKey: String? {
        guard kind == .steer else { return nil }
        switch summary {
        case "steer.delivered": return "delegationSteerDelivered"
        case "steer.not_observed": return "delegationSteerNotObserved"
        case "steer.unverifiable": return "delegationSteerUnverifiable"
        case "steer.pending": return "delegationSteerPending"
        case "steer.failed": return "delegationSteerFailed"
        default: return "delegationSteerUpdate"
        }
    }
}

public enum LiveCopyOutcome: String, Codable, Equatable, Hashable, Sendable {
    case copied
    case failed
    case taskUpdated
}

public struct LiveCopyFeedback: Equatable, Hashable, Sendable {
    public let rowKey: LiveRowKey
    public let action: LiveCopyAction
    public let outcome: LiveCopyOutcome
    public let generation: Int

    public init(rowKey: LiveRowKey, action: LiveCopyAction, outcome: LiveCopyOutcome, generation: Int) {
        (self.rowKey, self.action, self.outcome, self.generation) = (rowKey, action, outcome, generation)
    }
}

public struct LiveFilterCounts: Equatable, Sendable {
    public let all: Int
    public let running: Int
    public let waiting: Int
    public let done: Int

    public init(all: Int = 0, running: Int = 0, waiting: Int = 0, done: Int = 0) {
        (self.all, self.running, self.waiting, self.done) = (max(0, all), max(0, running), max(0, waiting), max(0, done))
    }
}

/// Strictly finite height-cache key for the Live Sessions tab (zero unbounded IDs, rounds, timestamps, hover, or copy cues).
public struct LiveLayoutSignature: Hashable, Equatable, Sendable {
    public let filter: SessionStatusFilter
    public let isEmpty: Bool
    public let hasAnyDelegation: Bool
    public let sectionBucket: Int       // 0...4
    public let parentRowBucket: Int     // 0...6
    public let childRowBucket: Int      // 0...6
    public let tallChildRowBucket: Int  // 0...6 (44pt 2-line child rows: large/accessibility text or round >= 100)
    public let moreRowBucket: Int       // 0...2
    public let hasExpandedDetail: Bool
    public let hasExpandedOrphanDetail: Bool
    public let hasExpandedMore: Bool
    public let pilaListHeightPt: Int
    public let hasPilaTopology: Bool
    public let isOverflow: Bool
    public let viewportHeightBucket: Int // 0 (<360pt), 1 (360..<520pt), 2 (>=520pt)

    public static let empty = LiveLayoutSignature(
        filter: .all, isEmpty: true, hasAnyDelegation: false,
        sectionBucket: 0, parentRowBucket: 0, childRowBucket: 0, tallChildRowBucket: 0, moreRowBucket: 0,
        hasExpandedDetail: false, hasExpandedOrphanDetail: false, hasExpandedMore: false, isOverflow: false, viewportHeightBucket: 2
    )

    public var hasTransientLayoutState: Bool {
        hasExpandedDetail || hasExpandedOrphanDetail || hasExpandedMore
    }

    public var shouldPersistSharedHeight: Bool {
        filter == .all && !hasTransientLayoutState
    }

    public static func bucketForAvailableListHeight(_ heightPt: Double?) -> Int {
        guard let h = heightPt, h.isFinite, h >= 0 else { return 2 }
        if h < 360.0 { return 0 }
        if h < 520.0 { return 1 }
        return 2
    }

    public init(
        filter: SessionStatusFilter,
        isEmpty: Bool,
        hasAnyDelegation: Bool,
        sectionBucket: Int,
        parentRowBucket: Int,
        childRowBucket: Int,
        tallChildRowBucket: Int = 0,
        moreRowBucket: Int,
        hasExpandedDetail: Bool,
        hasExpandedOrphanDetail: Bool = false,
        hasExpandedMore: Bool,
        isOverflow: Bool,
        viewportHeightBucket: Int = 2,
        pilaListHeightPt: Int = 0,
        hasPilaTopology: Bool = false
    ) {
        self.filter = filter
        self.isEmpty = isEmpty
        self.hasAnyDelegation = hasAnyDelegation
        self.hasExpandedDetail = hasExpandedDetail
        self.hasExpandedOrphanDetail = hasExpandedOrphanDetail
        self.hasExpandedMore = hasExpandedMore
        self.hasPilaTopology = hasPilaTopology
        self.pilaListHeightPt = isOverflow && !isEmpty ? 0 : min(Int(PanelHeightBudget.notchMaxWindowHeight), max(0, pilaListHeightPt))
        self.viewportHeightBucket = min(2, max(0, viewportHeightBucket))
        if isEmpty {
            self.sectionBucket = 0
            self.parentRowBucket = 0
            self.childRowBucket = 0
            self.tallChildRowBucket = 0
            self.moreRowBucket = 0
            self.isOverflow = false
        } else if isOverflow {
            self.sectionBucket = 4
            self.parentRowBucket = 6
            self.childRowBucket = 6
            self.tallChildRowBucket = 6
            self.moreRowBucket = 2
            self.isOverflow = true
        } else {
            self.sectionBucket = min(4, max(0, sectionBucket))
            self.parentRowBucket = min(6, max(0, parentRowBucket))
            let clampedChild = min(6, max(0, childRowBucket))
            self.childRowBucket = clampedChild
            self.tallChildRowBucket = min(clampedChild, max(0, tallChildRowBucket))
            self.moreRowBucket = min(2, max(0, moreRowBucket))
            self.isOverflow = false
        }
    }
}

public struct LiveRootGroupProjection: Equatable, Identifiable, Sendable {
    public var id: SessionKey { session.sessionKey }
    public let session: SessionInfo
    public let originalParentState: OriginalParentState
    public let allChildren: [DelegationItem]
    public let visibleChildren: [DelegationItem]
    public let hiddenOrdinaryCount: Int
    public let canCollapseMore: Bool
    public let isAttentionPromoted: Bool
    public let isDoneUnseen: Bool
    public let workspaceLabel: String
    /// Non-nil iff this root row represents an authorized orphan delegation (no live parent).
    public let orphanDelegation: DelegationItem?

    /// True when this parent has at least one exited `need_parent_input` child without a standalone Radar node (P1-1 Radar cue).
    public var hasExitedNeedParentInputChild: Bool {
        allChildren.contains { $0.kind == .needParentInput && $0.childSessionKey == nil }
    }

    public init(
        session: SessionInfo,
        originalParentState: OriginalParentState,
        allChildren: [DelegationItem],
        visibleChildren: [DelegationItem],
        hiddenOrdinaryCount: Int,
        canCollapseMore: Bool,
        isAttentionPromoted: Bool,
        isDoneUnseen: Bool,
        workspaceLabel: String,
        orphanDelegation: DelegationItem? = nil
    ) {
        self.session = session
        self.originalParentState = originalParentState
        self.allChildren = allChildren
        self.visibleChildren = visibleChildren
        self.hiddenOrdinaryCount = max(0, hiddenOrdinaryCount)
        self.canCollapseMore = canCollapseMore
        self.isAttentionPromoted = isAttentionPromoted
        self.isDoneUnseen = isDoneUnseen
        self.workspaceLabel = workspaceLabel
        self.orphanDelegation = orphanDelegation
    }
}

public struct LiveRelayPassthroughRow: Equatable, Identifiable, Sendable {
    public var id: DelegationKey { item.key }
    public let item: DelegationItem
    public let parentSession: SessionInfo
    public let workspaceLabel: String
    public var viaSource: AgentSource { parentSession.source }
    public var parentSessionKey: SessionKey { parentSession.sessionKey }
    public var isAttentionPromoted: Bool { item.urgency != .none }
    public var rowKey: LiveRowKey { .delegation(item.key) }
}

public struct LiveWorkspaceSection: Equatable, Identifiable, Sendable {
    public var id: String { cwd }
    public let cwd: String
    public let label: String
    public let groups: [LiveRootGroupProjection]
    public let passthroughRows: [LiveRelayPassthroughRow]
    // Slice of orderedRowKeys, including children whose root moved to ATTENTION.
    fileprivate(set) var pilaRowRange = 0..<0
    fileprivate(set) var pilaContinuationCount = 0

    public init(cwd: String, label: String, groups: [LiveRootGroupProjection], passthroughRows: [LiveRelayPassthroughRow] = []) {
        self.passthroughRows = passthroughRows
        (self.cwd, self.label, self.groups) = (cwd, label, groups)
    }
}

public struct LiveLayoutHeightMetrics: Equatable, Hashable, Sendable {
    public let filterStripPt, topDeckPt, sectionHeaderPt, parentRowPt: Double
    public let compactChildRowPt, tallChildRowPt, moreRowPt, detailDrawerPt: Double
    public var chromePt: Double { filterStripPt + topDeckPt }

    public static func forVisualMode(_ mode: TelemetryVisualMode) -> Self {
        switch mode {
        case .instrument, .classic:
            return Self(filterStripPt: 30, topDeckPt: mode == .instrument ? 190 : 0,
                        sectionHeaderPt: 34, parentRowPt: 42, compactChildRowPt: 32,
                        tallChildRowPt: 44, moreRowPt: 28, detailDrawerPt: 96)
        case .pila:
            return Self(filterStripPt: 28 + PilaLiveGeometry.spacing, topDeckPt: 136,
                        sectionHeaderPt: 21, parentRowPt: 34,
                        compactChildRowPt: 24, tallChildRowPt: 24, moreRowPt: 24, detailDrawerPt: 108)
        }
    }
}

/// Chrome ends at the bottom of Flow. The 10pt gap before the register
/// (or the reset card) belongs to the scrolling list budget.
enum PilaLiveGeometry {
    static let metrics = LiveLayoutHeightMetrics.forVisualMode(.pila)
    static let spacing = 10.0, cardInset = 20.0
    static let emptyCardHeight = metrics.chromePt, filteredCardHeight = 156.0
    static let registerChrome = 2 * cardInset + 17 + 8
    static let sectionGap = 12.0
    static let hintHeight = 6.0 + 14

    static func registerHeight(sections: Int, focused: Bool) -> Double {
        guard sections > 0 else { return 0 }
        return registerChrome + Double(sections) * metrics.sectionHeaderPt
            + Double(sections - 1) * sectionGap + (focused ? hintHeight : 0)
    }

    static func topDeckHeight(hasTopology _: Bool) -> Double {
        metrics.topDeckPt
    }

    static func chromeHeight(hasTopology: Bool) -> Double {
        metrics.filterStripPt + topDeckHeight(hasTopology: hasTopology)
    }

    static func listHeight(budget: Double, hasTopology: Bool) -> Double {
        max(0, budget - chromeHeight(hasTopology: hasTopology))
    }

    static func childHeight(_ item: DelegationItem) -> Double {
        item.round >= 100 ? metrics.tallChildRowPt : metrics.compactChildRowPt
    }
}

extension DelegationItem {
    var pilaCopyActions: [LiveCopyAction] { drawerCopyActions }

    func drawerCommand(preview: LiveCopyAction?) -> String? {
        if let preview, let value = SessionLogic.resolvedCopyCommand(for: self, action: preview) { return value }
        if protectionState.blocksMutatingCommands { return watchCommand }
        return actionCapability.copyableCommand ?? handoffOnlyCommand ?? watchCommand ?? steerCommand
    }

    var drawerCopyActions: [LiveCopyAction] {
        var actions = [LiveCopyAction]()
        if watchCommand != nil { actions.append(.watch) }
        guard !protectionState.blocksMutatingCommands else { return actions }
        if steerCommand != nil { actions.append(.steer) }
        switch actionCapability {
        case .copyTakeover: actions.append(.takeover)
        case .copyResume: actions.append(.resume)
        case .copyHandoffOnly: actions.append(.handoffOnly)
        case .awaitingThread where handoffOnlyCommand != nil: actions.append(.handoffOnly)
        default: break
        }
        return actions
    }

    var pilaModelLabel: String {
        [model, effort].compactMap(CoreKit.nonEmpty).joined(separator: " · ")
    }

    func pilaDetailHeight(codexAvailable: Bool) -> Double {
        // Reserve space for the contact specimen even on sparse manifests.
        var fields = 1
        if !pilaModelLabel.isEmpty { fields += 1 }
        if workDir != nil { fields += 1 }
        if drawerCommand(preview: nil) != nil { fields += 1 }
        if timings?.pilaBootDuration != nil { fields += 1 }
        if waitOrigin?.minutes ?? 0 > 0 { fields += 1 }
        if isWorktree || managedWorktree || backend == "app-server" { fields += 1 }
        let navigation = 1 + (codexAvailable && codexThreadURL != nil ? 1 : 0) + (parentSessionKey == nil ? 0 : 1)
        let wraps = navigation + pilaCopyActions.count > 3
        let base = PilaLiveGeometry.metrics.detailDrawerPt + Double(max(4, fields)) * 17 + (wraps ? 24 : 0)
        // Full-width register below the contact specimen, independent of the four-field minimum.
        var extra = protectionBadgeKey == nil ? 0 : 3  // badge + two note lines
        if hasCompactMetadata { extra += 1 }
        if compactLineage != nil { extra += 1 }
        if readOnlyTakeoverNoteKey != nil { extra += 3 }
        return base + (extra == 0 ? 0 : PilaLiveGeometry.spacing + Double(extra) * 17)
    }

    func detailHeight(metrics: LiveLayoutHeightMetrics) -> Double {
        // Keep the existing estimate for legacy drawers. For v2, include the
        // other sections competing for space and each new row's 5pt stack gap.
        guard hasV2HarnessContract || protectionBadgeKey != nil || hasCompactMetadata || compactLineage != nil else {
            return metrics.detailDrawerPt
        }
        let actions = drawerCopyActions
        var height = metrics.detailDrawerPt
        if protectionBadgeKey != nil { height += 29 }
        if hasCompactMetadata { height += 17 }
        if compactLineage != nil { height += 17 }
        if !actions.isEmpty { height += 60 } // chip row and two-line preview
        if supportsTakeoverCopy || actions.contains(.handoffOnly) { height += 22 }
        if workDir != nil || isWorktree || managedWorktree || backend == "app-server" { height += 18 }
        if liveActivity != nil || errorSummary != nil { height += 26 }
        if manifestDir != nil { height += 73 } // up to five tail entries
        return height
    }
}

public struct LiveProjection: Equatable, Sendable {
    public static let defaultVisibleOrdinaryChildrenPerParent = 2
    public static let overflowEstimatedHeightPt = 520

    public let sourceAuthEpoch: UInt64?
    public let filter: SessionStatusFilter
    public let attentionGroups: [LiveRootGroupProjection]
    public let pilaAttentionKeys: [LiveRowKey]
    public let attentionPassthroughRows: [LiveRelayPassthroughRow]
    public let passthroughByKey: [DelegationKey: LiveRelayPassthroughRow]
    public var filteredLiveCount: Int { filterCounts.all }
    public let workspaceSections: [LiveWorkspaceSection]
    public let orderedRowKeys: [LiveRowKey]
    public let visibleRootKeys: Set<SessionKey>
    public let visibleDelegationKeys: Set<DelegationKey>
    public let radarInteractiveKeys: Set<SessionKey>
    public let radarNodeToVisibleRow: [SessionKey: LiveRowKey]
    public let parentKeyByRowKey: [LiveRowKey: SessionKey]
    public let delegationByKey: [DelegationKey: DelegationItem]
    public let rootGroupByKey: [SessionKey: LiveRootGroupProjection]
    public let filterCounts: LiveFilterCounts
    public let hasAnyDelegation: Bool
    public let totalTopLevelCount: Int
    public let layoutSignature: LiveLayoutSignature

    func fingerprint(for item: DelegationItem, command: String? = nil) -> DelegationActionFingerprint {
        DelegationActionFingerprint(item: item, expectedCommand: command, sourceAuthEpoch: sourceAuthEpoch)
    }

    func orphanFingerprint(for key: SessionKey) -> DelegationActionFingerprint? {
        guard sourceAuthEpoch != nil, let item = rootGroupByKey[key]?.orphanDelegation else { return nil }
        return fingerprint(for: item)
    }

    func pilaDetailPage(for row: LiveRowKey) -> (index: Int, count: Int) {
        guard case .delegation = row, let owner = parentKeyByRowKey[row] else { return (1, 1) }
        var index = 0, count = 0
        for sibling in orderedRowKeys where sibling.delegationKey != nil && parentKeyByRowKey[sibling] == owner {
            count += 1
            if sibling == row { index = count }
        }
        return index > 0 ? (index, count) : (1, 1)
    }

    public static let empty = LiveProjection(
        filter: .all,
        attentionGroups: [],
        workspaceSections: [],
        orderedRowKeys: [],
        visibleRootKeys: [],
        visibleDelegationKeys: [],
        radarInteractiveKeys: [],
        radarNodeToVisibleRow: [:],
        parentKeyByRowKey: [:],
        delegationByKey: [:],
        rootGroupByKey: [:],
        filterCounts: LiveFilterCounts(),
        hasAnyDelegation: false,
        totalTopLevelCount: 0,
        layoutSignature: .empty
    )

    public init(
        filter: SessionStatusFilter,
        attentionGroups: [LiveRootGroupProjection],
        workspaceSections: [LiveWorkspaceSection],
        orderedRowKeys: [LiveRowKey],
        visibleRootKeys: Set<SessionKey>,
        visibleDelegationKeys: Set<DelegationKey>,
        radarInteractiveKeys: Set<SessionKey>,
        radarNodeToVisibleRow: [SessionKey: LiveRowKey],
        parentKeyByRowKey: [LiveRowKey: SessionKey],
        delegationByKey: [DelegationKey: DelegationItem],
        rootGroupByKey: [SessionKey: LiveRootGroupProjection],
        filterCounts: LiveFilterCounts,
        hasAnyDelegation: Bool,
        totalTopLevelCount: Int,
        layoutSignature: LiveLayoutSignature,
        attentionPassthroughRows: [LiveRelayPassthroughRow] = [],
        passthroughByKey: [DelegationKey: LiveRelayPassthroughRow] = [:],
        pilaAttentionKeys: [LiveRowKey] = [],
        sourceAuthEpoch: UInt64? = nil
    ) {
        self.sourceAuthEpoch = sourceAuthEpoch
        self.pilaAttentionKeys = pilaAttentionKeys
        self.attentionPassthroughRows = attentionPassthroughRows
        self.passthroughByKey = passthroughByKey
        self.filter = filter
        self.attentionGroups = attentionGroups
        self.workspaceSections = workspaceSections
        self.orderedRowKeys = orderedRowKeys
        self.visibleRootKeys = visibleRootKeys
        self.visibleDelegationKeys = visibleDelegationKeys
        self.radarInteractiveKeys = radarInteractiveKeys
        self.radarNodeToVisibleRow = radarNodeToVisibleRow
        self.parentKeyByRowKey = parentKeyByRowKey
        self.delegationByKey = delegationByKey
        self.rootGroupByKey = rootGroupByKey
        self.filterCounts = filterCounts
        self.hasAnyDelegation = hasAnyDelegation
        self.totalTopLevelCount = totalTopLevelCount
        self.layoutSignature = layoutSignature
    }

    public static func build(
        resolution: DelegationResolution,
        labels: [String: String],
        doneUnseenKeys: Set<SessionKey>,
        filter: SessionStatusFilter,
        expandedMoreParents: Set<SessionKey> = [],
        expandedDetailKey: DelegationKey? = nil,
        expandedOrphanKey: SessionKey? = nil,
        selectedRowKey: LiveRowKey? = nil,
        revealedDelegationKey: DelegationKey? = nil,
        maxOrdinaryChildrenPerParent: Int = LiveProjection.defaultVisibleOrdinaryChildrenPerParent,
        availableListHeightPt: Double? = nil,
        usesLargeTypeForChildren: Bool = false,
        activeSources: Set<AgentSource> = Set(AgentSource.allCases),
        visualMode: TelemetryVisualMode = .instrument,
        contextKeys _: Set<SessionKey> = [], // Kept for callers. Metadata fits within the fixed root row.
        codexAvailable: Bool = false,
        pilaContentBudget: Double? = nil,
        registerFocused: Bool = false,
        sourceAuthEpoch: UInt64? = nil
    ) -> LiveProjection {
        if visualMode == .pila {
            return buildPilaV41(resolution: resolution, labels: labels, doneUnseenKeys: doneUnseenKeys, filter: filter,
                expandedMoreParents: expandedMoreParents, expandedDetailKey: expandedDetailKey,
                expandedOrphanKey: expandedOrphanKey, selectedRowKey: selectedRowKey,
                revealedDelegationKey: revealedDelegationKey, maxOrdinaryChildrenPerParent: maxOrdinaryChildrenPerParent,
                availableListHeightPt: availableListHeightPt, activeSources: activeSources,
                codexAvailable: codexAvailable, pilaContentBudget: pilaContentBudget, registerFocused: registerFocused,
                sourceAuthEpoch: sourceAuthEpoch)
        }
        return project(resolution: resolution, labels: labels, doneUnseenKeys: doneUnseenKeys, filter: filter,
            expandedMoreParents: expandedMoreParents, expandedDetailKey: expandedDetailKey,
            expandedOrphanKey: expandedOrphanKey, selectedRowKey: selectedRowKey,
            revealedDelegationKey: revealedDelegationKey, maxOrdinaryChildrenPerParent: maxOrdinaryChildrenPerParent,
            availableListHeightPt: availableListHeightPt, usesLargeTypeForChildren: usesLargeTypeForChildren,
            activeSources: activeSources, visualMode: visualMode, sourceAuthEpoch: sourceAuthEpoch)
    }

    public static func buildPilaV41(
        resolution: DelegationResolution,
        labels: [String: String],
        doneUnseenKeys: Set<SessionKey>,
        filter: SessionStatusFilter,
        expandedMoreParents: Set<SessionKey> = [],
        expandedDetailKey: DelegationKey? = nil,
        expandedOrphanKey: SessionKey? = nil,
        selectedRowKey: LiveRowKey? = nil,
        revealedDelegationKey: DelegationKey? = nil,
        maxOrdinaryChildrenPerParent: Int = LiveProjection.defaultVisibleOrdinaryChildrenPerParent,
        availableListHeightPt: Double? = nil,
        usesLargeTypeForChildren: Bool = false,
        activeSources: Set<AgentSource> = Set(AgentSource.allCases),
        contextKeys _: Set<SessionKey> = [], // Kept for callers. Metadata fits within the fixed root row.
        codexAvailable: Bool = false,
        pilaContentBudget: Double? = nil,
        registerFocused: Bool = false,
        sourceAuthEpoch: UInt64? = nil
    ) -> LiveProjection {
        project(resolution: resolution, labels: labels, doneUnseenKeys: doneUnseenKeys, filter: filter,
            expandedMoreParents: expandedMoreParents, expandedDetailKey: expandedDetailKey,
            expandedOrphanKey: expandedOrphanKey, selectedRowKey: selectedRowKey,
            revealedDelegationKey: revealedDelegationKey, maxOrdinaryChildrenPerParent: maxOrdinaryChildrenPerParent,
            availableListHeightPt: availableListHeightPt, usesLargeTypeForChildren: usesLargeTypeForChildren,
            activeSources: activeSources, visualMode: .pila, codexAvailable: codexAvailable,
            pilaContentBudget: pilaContentBudget, registerFocused: registerFocused,
            sourceAuthEpoch: sourceAuthEpoch)
    }

    private static func project(
        resolution: DelegationResolution, labels: [String: String], doneUnseenKeys: Set<SessionKey>,
        filter: SessionStatusFilter, expandedMoreParents: Set<SessionKey>, expandedDetailKey: DelegationKey?,
        expandedOrphanKey: SessionKey?, selectedRowKey: LiveRowKey?, revealedDelegationKey: DelegationKey?,
        maxOrdinaryChildrenPerParent: Int, availableListHeightPt: Double?, usesLargeTypeForChildren: Bool,
        activeSources: Set<AgentSource>, visualMode: TelemetryVisualMode, codexAvailable: Bool = false,
        pilaContentBudget: Double? = nil, registerFocused: Bool = false,
        sourceAuthEpoch: UInt64? = nil
    ) -> LiveProjection {
        let cap = max(1, maxOrdinaryChildrenPerParent)
        let pila = visualMode == .pila
        var seenRoots = Set<SessionKey>()
        let roots = SessionLogic.topLevelSessions(resolution.sessions).filter {
            !pila || seenRoots.insert($0.sessionKey).inserted
        }
        let topLevel = roots.filter { activeSources.contains($0.source) }

        var children = resolution.delegationsByParent
        if pila {
            var seen = Set<DelegationKey>()
            for root in roots {
                let key = root.sessionKey
                children[key] = children[key]?.filter { $0.parentSessionKey == key && seen.insert($0.key).inserted }
            }
        }
        func rawChildren(for s: SessionInfo) -> [DelegationItem] { children[s.sessionKey] ?? [] }
        func rootAlert(_ s: SessionInfo) -> PilaLiveAlert? {
            PilaLiveAlert.own(resolution.rootState(for: s))
                ?? resolution.orphanBySessionKey[s.sessionKey].flatMap(PilaLiveAlert.child)
        }
        func matchesAttention(_ s: SessionInfo) -> Bool {
            if pila {
                return rootAlert(s) != nil || rawChildren(for: s).contains { PilaLiveAlert.child($0) != nil }
            }
            if let orphan = resolution.orphanBySessionKey[s.sessionKey] {
                return orphan.urgency != .none || s.needsAttention
            }
            return s.needsAttention
        }
        func matchesRunning(_ s: SessionInfo) -> Bool {
            if let orphan = resolution.orphanBySessionKey[s.sessionKey] {
                return orphan.isRunningOrStalled
            }
            let orig = resolution.rootState(for: s)
            return orig.status == .busy || rawChildren(for: s).contains(where: \.isRunningOrStalled)
        }

        // The same predicate applies under a visible parent and to standalone relay rows.
        func matchesFilter(_ item: DelegationItem) -> Bool {
            switch filter {
            case .all: return true
            case .waiting: return pila ? PilaLiveAlert.child(item) != nil : item.urgency != .none
            case .running: return item.isRunningOrStalled
            case .done: return false
            }
        }

        var relays: [LiveRelayPassthroughRow] = []
        var relayKeys = Set<DelegationKey>()
        for parent in roots where !activeSources.contains(parent.source) {
            for child in rawChildren(for: parent) where activeSources.contains(child.childSource)
                && (child.state.isActive || child.isRunningOrStalled || child.urgency != .none || (pila && PilaLiveAlert.child(child) != nil)) {
                guard relayKeys.insert(child.key).inserted else { continue }
                relays.append(.init(item: child, parentSession: parent,
                                    workspaceLabel: labels[parent.cwd] ?? SessionLogic.basename(parent.cwd)))
            }
        }
        let hasAnyDelegation = !relays.isEmpty || topLevel.contains {
            !rawChildren(for: $0).isEmpty || resolution.orphanBySessionKey[$0.sessionKey] != nil
        }
        let filterCounts = LiveFilterCounts(
            all: topLevel.count + relays.count,
            running: topLevel.filter(matchesRunning).count + relays.filter { $0.item.isRunningOrStalled }.count,
            waiting: topLevel.filter(matchesAttention).count + relays.filter { pila ? PilaLiveAlert.child($0.item) != nil : $0.isAttentionPromoted }.count,
            done: topLevel.filter { doneUnseenKeys.contains($0.sessionKey) }.count
        )

        var promotedChildren = Set<DelegationKey>()
        let selectedDelegationKey = selectedRowKey?.delegationKey
        let pinnedKeys: Set<DelegationKey> = Set([expandedDetailKey, revealedDelegationKey, selectedDelegationKey].compactMap { $0 })

        func makeRootProjection(_ s: SessionInfo, isAttentionPromoted: Bool) -> LiveRootGroupProjection {
            let sk = s.sessionKey
            let orig = resolution.rootState(for: s)
            let unfilteredKids = rawChildren(for: s)
            let matchedKids = unfilteredKids.filter { !promotedChildren.contains($0.key) && matchesFilter($0) }
            let urgentKids = matchedKids.filter { $0.urgency != .none }
            let ordinaryKids = matchedKids.filter { $0.urgency == .none }
            let isExpanded = expandedMoreParents.contains(sk)
            let visibleOrdinary: [DelegationItem]
            if isExpanded || ordinaryKids.count <= cap {
                visibleOrdinary = ordinaryKids
            } else {
                visibleOrdinary = ordinaryKids.enumerated().compactMap { idx, item in
                    (idx < cap || pinnedKeys.contains(item.key)) ? item : nil
                }
            }
            let hiddenOrdinary = max(0, ordinaryKids.count - visibleOrdinary.count)
            let canCollapseMore = isExpanded && ordinaryKids.count > cap
            let wsLabel = labels[s.cwd] ?? SessionLogic.basename(s.cwd)
            return LiveRootGroupProjection(
                session: s,
                originalParentState: orig,
                allChildren: matchedKids,
                visibleChildren: urgentKids + visibleOrdinary,
                hiddenOrdinaryCount: hiddenOrdinary,
                canCollapseMore: canCollapseMore,
                isAttentionPromoted: isAttentionPromoted,
                isDoneUnseen: doneUnseenKeys.contains(sk),
                workspaceLabel: wsLabel,
                orphanDelegation: resolution.orphanBySessionKey[sk]
            )
        }

        func attentionRank(_ s: SessionInfo) -> Int {
            let orig = resolution.rootState(for: s)
            if orig.status == .waiting && orig.waitReason == .needsConfirmation { return 5 }
            let kids = rawChildren(for: s)
            if kids.contains(where: { $0.urgency == .error })
                || resolution.orphanBySessionKey[s.sessionKey]?.urgency == .error
                || s.isFaultedDelegationRoot { return 4 }
            if kids.contains(where: { $0.urgency == .stalled }) || orig.isStalled { return 3 }
            if orig.status == .waiting { return 2 }
            if kids.contains(where: { $0.urgency == .waiting }) { return 1 }
            return 0
        }

        // P1-6: Stable root ordering independent of heartbeat `updatedAt` ticks so rows never shuffle live.
        func stableSessionTieOrder(_ a: SessionInfo, _ b: SessionInfo) -> Bool {
            let as0 = a.startedAt ?? Double.greatestFiniteMagnitude
            let bs0 = b.startedAt ?? Double.greatestFiniteMagnitude
            if as0 != bs0 { return as0 < bs0 }
            if a.source != b.source { return a.source.rawValue < b.source.rawValue }
            return a.sessionId < b.sessionId
        }
        func stableRootOrder(_ a: SessionInfo, _ b: SessionInfo) -> Bool {
            let ab = (a.status == .busy), bb = (b.status == .busy)
            if ab != bb { return ab }
            return stableSessionTieOrder(a, b)
        }

        func relayOrder(_ item: DelegationItem) -> (Double, String, String, Int) {
            (item.startedAt ?? .greatestFiniteMagnitude, item.key.childSource.rawValue, item.key.jobId, item.key.round)
        }
        let attentionGroups: [LiveRootGroupProjection]
        let attentionRelays: [LiveRelayPassthroughRow]
        let workspacePool: [SessionInfo]
        let visibleRelays: [LiveRelayPassthroughRow]
        var attentionOrder = [LiveRowKey]()
        if pila {
            // Rank authorized rows before applying the status filter. A selected
            // parent owns its tree. Other parents expose only selected relays.
            struct Alert {
                let owner: SessionInfo
                let child: DelegationItem?
                let severity: Int
                let matches: Bool
            }
            func matchesRoot(_ s: SessionInfo) -> Bool {
                switch filter {
                case .all: true
                case .waiting: rootAlert(s) != nil
                case .running: matchesRunning(s)
                case .done: doneUnseenKeys.contains(s.sessionKey)
                }
            }
            var alerts = [Alert]()
            func addChild(_ item: DelegationItem, owner: SessionInfo) {
                guard let alert = PilaLiveAlert.child(item) else { return }
                alerts.append(Alert(owner: owner, child: item, severity: alert.severity, matches: matchesFilter(item)))
            }
            for root in topLevel {
                if let alert = rootAlert(root) {
                    // Preserve primaryPreview's own-alert precedence even if
                    // a more severe child is what raised the family rank.
                    let rank = max(alert.severity, attentionRank(root))
                    alerts.append(Alert(owner: root, child: nil, severity: rank, matches: matchesRoot(root)))
                }
                for item in rawChildren(for: root) { addChild(item, owner: root) }
            }
            for row in relays { addChild(row.item, owner: row.parentSession) }
            alerts.sort { a, b in
                if a.severity != b.severity { return a.severity > b.severity }
                if a.owner.sessionKey != b.owner.sessionKey { return stableSessionTieOrder(a.owner, b.owner) }
                guard let left = a.child else { return b.child != nil }
                guard let right = b.child else { return false }
                return relayOrder(left) < relayOrder(right)
            }

            var promotedRoots = [SessionInfo]()
            var moved = [LiveRelayPassthroughRow]()
            for (i, alert) in alerts.enumerated() where i == 0 || alert.matches {
                let owner = alert.owner
                if let item = alert.child {
                    promotedChildren.insert(item.key)
                    moved.append(.init(item: item, parentSession: owner,
                                       workspaceLabel: labels[owner.cwd] ?? SessionLogic.basename(owner.cwd)))
                    attentionOrder.append(.delegation(item.key))
                } else {
                    promotedRoots.append(owner)
                    attentionOrder.append(.root(owner.sessionKey))
                }
            }
            attentionGroups = promotedRoots.map { makeRootProjection($0, isAttentionPromoted: true) }
            attentionRelays = moved
            workspacePool = topLevel.filter { rootAlert($0) == nil && matchesRoot($0) }
            visibleRelays = moved + relays.filter { !promotedChildren.contains($0.id) && matchesFilter($0.item) }
                .sorted { relayOrder($0.item) < relayOrder($1.item) }
        } else {
            let attentionSessions: [SessionInfo]
            switch filter {
            case .all:
                attentionSessions = topLevel.filter(matchesAttention)
                workspacePool = topLevel.filter { !matchesAttention($0) }
            case .waiting:
                attentionSessions = topLevel.filter(matchesAttention)
                workspacePool = []
            case .running:
                attentionSessions = []
                workspacePool = topLevel.filter(matchesRunning)
            case .done:
                attentionSessions = []
                workspacePool = topLevel.filter { doneUnseenKeys.contains($0.sessionKey) }
            }
            let sortedAttention = attentionSessions.sorted { a, b in
                let ra = attentionRank(a), rb = attentionRank(b)
                if ra != rb { return ra > rb }
                return stableSessionTieOrder(a, b)
            }
            attentionGroups = sortedAttention.map { makeRootProjection($0, isAttentionPromoted: true) }
            visibleRelays = relays.filter { matchesFilter($0.item) }.sorted { a, b in
                if a.item.urgency != b.item.urgency { return a.item.urgency > b.item.urgency }
                if a.parentSessionKey == b.parentSessionKey { return relayOrder(a.item) < relayOrder(b.item) }
                return stableSessionTieOrder(a.parentSession, b.parentSession)
            }
            attentionRelays = visibleRelays.filter(\.isAttentionPromoted)
        }
        let workspaceRelays = Dictionary(grouping: visibleRelays.filter {
            pila ? !promotedChildren.contains($0.id) : !$0.isAttentionPromoted
        }) { $0.parentSession.cwd }
        // Move only the alerted root. Its ordinary children and MORE control
        // remain together under their workspace, even if it has no other roots.
        let continuations = Dictionary(grouping: attentionGroups.filter {
            pila && !$0.visibleChildren.isEmpty
        }) { $0.session.cwd }
        var byCwd: [String: [SessionInfo]] = [:]
        for s in workspacePool {
            byCwd[s.cwd, default: []].append(s)
        }
        func isBusyWorkspace(_ cwd: String) -> Bool {
            (byCwd[cwd] ?? []).contains { $0.status == .busy }
                || (continuations[cwd] ?? []).contains { $0.visibleChildren.contains(where: \.isRunningOrStalled) }
                || (workspaceRelays[cwd] ?? []).contains { $0.item.isRunningOrStalled }
        }
        let sortedCwds = Set(byCwd.keys).union(workspaceRelays.keys).union(continuations.keys).sorted { ca, cb in
            let aBusy = isBusyWorkspace(ca), bBusy = isBusyWorkspace(cb)
            if aBusy != bBusy { return aBusy }
            let la = (byCwd[ca] ?? []) + (workspaceRelays[ca] ?? []).map(\.parentSession)
            let lb = (byCwd[cb] ?? []) + (workspaceRelays[cb] ?? []).map(\.parentSession)
            let aStart = la.compactMap(\.startedAt).min() ?? Double.greatestFiniteMagnitude
            let bStart = lb.compactMap(\.startedAt).min() ?? Double.greatestFiniteMagnitude
            if aStart != bStart { return aStart < bStart }
            return ca < cb
        }
        var workspaceSections: [LiveWorkspaceSection] = sortedCwds.map { cwd in
            let label = labels[cwd] ?? SessionLogic.basename(cwd)
            let members = (byCwd[cwd] ?? []).sorted(by: stableRootOrder)
            let rootGroups = members.map { makeRootProjection($0, isAttentionPromoted: false) }
            return LiveWorkspaceSection(cwd: cwd, label: label, groups: rootGroups,
                                        passthroughRows: workspaceRelays[cwd] ?? [])
        }

        var orderedRowKeys: [LiveRowKey] = []
        var visibleRootKeys = Set<SessionKey>()
        var visibleDelegationKeys = Set<DelegationKey>()
        var radarInteractiveKeys = Set<SessionKey>()
        var radarNodeToVisibleRow: [SessionKey: LiveRowKey] = [:]
        var parentKeyByRowKey: [LiveRowKey: SessionKey] = [:]
        var delegationByKey: [DelegationKey: DelegationItem] = [:]
        var rootGroupByKey: [SessionKey: LiveRootGroupProjection] = [:]

        var visibleParentCount = 0
        var visibleChildCount = 0
        var visibleTallChildCount = 0
        var moreRowCount = 0

        func ingestChild(_ child: DelegationItem, parentKey: SessionKey) {
            let cRow = LiveRowKey.delegation(child.key)
            orderedRowKeys.append(cRow)
            visibleDelegationKeys.insert(child.key)
            parentKeyByRowKey[cRow] = parentKey
            delegationByKey[child.key] = child
            visibleChildCount += 1
            if (visualMode != .pila && usesLargeTypeForChildren) || child.round >= 100 {
                visibleTallChildCount += 1
            }
            if let ck = child.childSessionKey {
                radarInteractiveKeys.insert(ck)
                radarNodeToVisibleRow[ck] = cRow
            }
        }

        func ingestRoot(_ g: LiveRootGroupProjection) {
            let rk = g.session.sessionKey
            let rootRow = LiveRowKey.root(rk)
            orderedRowKeys.append(rootRow)
            visibleRootKeys.insert(rk)
            rootGroupByKey[rk] = g
            radarInteractiveKeys.insert(rk)
            radarNodeToVisibleRow[rk] = rootRow
            visibleParentCount += 1
        }

        func ingestChildren(_ g: LiveRootGroupProjection) {
            let rk = g.id
            let rootRow = LiveRowKey.root(rk)
            var visChildKeys = Set<DelegationKey>()
            for child in g.visibleChildren {
                visChildKeys.insert(child.key)
                ingestChild(child, parentKey: rk)
            }
            // Collapsed (non-visible) children matching the filter remain interactive on Radar
            // and map hover to their visible parent row.
            for child in g.allChildren where !visChildKeys.contains(child.key) {
                delegationByKey[child.key] = child
                if let ck = child.childSessionKey {
                    radarInteractiveKeys.insert(ck)
                    radarNodeToVisibleRow[ck] = rootRow
                }
            }
            if g.hiddenOrdinaryCount > 0 || (pila && g.canCollapseMore) {
                let mRow = LiveRowKey.more(parentKey: rk)
                orderedRowKeys.append(mRow)
                parentKeyByRowKey[mRow] = rk
                moreRowCount += 1
            }
        }

        if pila {
            var groups = attentionGroups.makeIterator()
            var children = attentionRelays.makeIterator()
            for key in attentionOrder {
                if case .root = key, let root = groups.next() { ingestRoot(root) }
                if case .delegation = key, let row = children.next() { ingestChild(row.item, parentKey: row.parentSessionKey) }
            }
        } else {
            for g in attentionGroups {
                ingestRoot(g)
                ingestChildren(g)
            }
            for row in attentionRelays { ingestChild(row.item, parentKey: row.parentSessionKey) }
        }
        for index in workspaceSections.indices {
            let sec = workspaceSections[index]
            let start = orderedRowKeys.count
            let deferred = continuations[sec.cwd] ?? []
            for group in deferred { ingestChildren(group) }
            for group in sec.groups {
                ingestRoot(group)
                ingestChildren(group)
            }
            for row in sec.passthroughRows { ingestChild(row.item, parentKey: row.parentSessionKey) }
            if pila {
                workspaceSections[index].pilaRowRange = start..<orderedRowKeys.count
                workspaceSections[index].pilaContinuationCount = deferred.count
            }
        }

        let sectionCount = (attentionGroups.isEmpty && attentionRelays.isEmpty ? 0 : 1) + workspaceSections.count
        let activeDetailVisible = expandedDetailKey.map { visibleDelegationKeys.contains($0) } ?? false
        let activeOrphanDetailVisible = expandedOrphanKey.map {
            visibleRootKeys.contains($0) && resolution.orphanBySessionKey[$0] != nil
        } ?? false
        let activeExpandedMore = !expandedMoreParents.intersection(visibleRootKeys).isEmpty
        let visibleCompactChildCount = max(0, visibleChildCount - visibleTallChildCount)
        // availableListHeightPt already excludes the filter strip and top deck.
        let metrics = LiveLayoutHeightMetrics.forVisualMode(visualMode)
        let estHeight: Double
        if visualMode == .pila {
            let gap = PilaLiveGeometry.spacing
            if orderedRowKeys.isEmpty {
                estHeight = filterCounts.all == 0 ? 0 : gap + PilaLiveGeometry.filteredCardHeight
            } else {
                var height = gap + PilaLiveGeometry.registerHeight(sections: sectionCount, focused: registerFocused)
                height += Double(visibleParentCount) * metrics.parentRowPt
                height += Double(visibleChildCount) * metrics.compactChildRowPt
                height += Double(moreRowCount) * metrics.moreRowPt
                if let expandedDetailKey, activeDetailVisible, let item = delegationByKey[expandedDetailKey] {
                    height += item.pilaDetailHeight(codexAvailable: codexAvailable)
                }
                if let expandedOrphanKey, let item = rootGroupByKey[expandedOrphanKey]?.orphanDelegation {
                    height += item.pilaDetailHeight(codexAvailable: codexAvailable)
                }
                estHeight = height
            }
        } else {
            let detail = expandedDetailKey.flatMap { delegationByKey[$0] }
            let orphan = expandedOrphanKey.flatMap { rootGroupByKey[$0]?.orphanDelegation }
            let drawerHeight = (activeDetailVisible ? detail?.detailHeight(metrics: metrics) ?? 0 : 0)
                + (activeOrphanDetailVisible ? orphan?.detailHeight(metrics: metrics) ?? 0 : 0)
            estHeight = Double(sectionCount) * metrics.sectionHeaderPt
                + Double(visibleParentCount) * metrics.parentRowPt
                + Double(visibleCompactChildCount) * metrics.compactChildRowPt
                + Double(visibleTallChildCount) * metrics.tallChildRowPt
                + Double(moreRowCount) * metrics.moreRowPt
                + drawerHeight
        }
        // hasAnyDelegation includes filtered-out groups and omits swarm-only roots.
        let hasTopology = visualMode == .pila && (!visibleRelays.isEmpty || rootGroupByKey.values.contains {
            $0.session.swarmWorkerCount > 0 || !$0.allChildren.isEmpty || $0.orphanDelegation != nil
        })
        let listHeight = visualMode == .pila ? pilaContentBudget.map {
            PilaLiveGeometry.listHeight(budget: $0, hasTopology: hasTopology)
        } ?? availableListHeightPt : availableListHeightPt
        // A short Pila viewport may fit less than a single pass-through row.
        let available = listHeight.flatMap { height in
            height.isFinite && (visualMode == .pila ? height >= 0 : height > 0) ? height : nil
        }
        let threshold = available ?? Double(overflowEstimatedHeightPt)
        let overflowThreshold = visualMode == .pila ? threshold : max(160, threshold)
        let signature = LiveLayoutSignature(
            filter: filter,
            isEmpty: orderedRowKeys.isEmpty,
            hasAnyDelegation: hasAnyDelegation,
            sectionBucket: sectionCount,
            parentRowBucket: visibleParentCount,
            childRowBucket: visibleChildCount,
            tallChildRowBucket: visibleTallChildCount,
            moreRowBucket: moreRowCount,
            hasExpandedDetail: activeDetailVisible,
            hasExpandedOrphanDetail: activeOrphanDetailVisible,
            hasExpandedMore: activeExpandedMore,
            isOverflow: estHeight >= overflowThreshold,
            viewportHeightBucket: LiveLayoutSignature.bucketForAvailableListHeight(available),
            pilaListHeightPt: visualMode == .pila ? Int(estHeight) : 0,
            hasPilaTopology: hasTopology
        )

        return LiveProjection(
            filter: filter,
            attentionGroups: attentionGroups,
            workspaceSections: workspaceSections,
            orderedRowKeys: orderedRowKeys,
            visibleRootKeys: visibleRootKeys,
            visibleDelegationKeys: visibleDelegationKeys,
            radarInteractiveKeys: radarInteractiveKeys,
            radarNodeToVisibleRow: radarNodeToVisibleRow,
            parentKeyByRowKey: parentKeyByRowKey,
            delegationByKey: delegationByKey,
            rootGroupByKey: rootGroupByKey,
            filterCounts: filterCounts,
            hasAnyDelegation: hasAnyDelegation,
            totalTopLevelCount: topLevel.count,
            layoutSignature: signature,
            attentionPassthroughRows: attentionRelays,
            passthroughByKey: Dictionary(uniqueKeysWithValues: visibleRelays.map { ($0.id, $0) }),
            pilaAttentionKeys: attentionOrder,
            sourceAuthEpoch: sourceAuthEpoch
        )
    }
}

/// Explicit selection lifecycle distinguishing first-time keyboard activation from invalidated selections (P0-06).
public enum LiveSelectionStatus: Hashable, Equatable, Sendable {
    case initialUnselected
    case selected(LiveRowKey)
    case selectionInvalidated

    public var rowKey: LiveRowKey? {
        if case .selected(let k) = self { return k }
        return nil
    }
}

public struct SessionDeckState: Equatable, Sendable {
    public var mode: SessionDeckMode
    public var filter: SessionStatusFilter
    public var selectedSessionId, hoveredSessionId: String?
    // Stage 2 typed row navigation, inline detail drawer, `.more` expansion & reveal state
    public var selectionStatus: LiveSelectionStatus
    public var selectedRowKey: LiveRowKey? {
        get { selectionStatus.rowKey }
        set {
            if let k = newValue {
                selectionStatus = .selected(k)
            } else if case .selected = selectionStatus {
                selectionStatus = .selectionInvalidated
            }
        }
    }
    public var hoveredRowKey: LiveRowKey?
    public var expandedMoreParents: Set<SessionKey>
    public var expandedDetailKey: DelegationKey?
    public var pendingScrollTarget: LiveRowKey?
    public var scrollTargetGeneration: Int
    public var copyFeedback: LiveCopyFeedback?
    public var copyFeedbackGeneration: Int

    public init(
        mode: SessionDeckMode = .live,
        filter: SessionStatusFilter = .all,
        selectedSessionId: String? = nil,
        hoveredSessionId: String? = nil,
        selectedRowKey: LiveRowKey? = nil,
        selectionStatus: LiveSelectionStatus? = nil,
        hoveredRowKey: LiveRowKey? = nil,
        expandedMoreParents: Set<SessionKey> = [],
        expandedDetailKey: DelegationKey? = nil,
        pendingScrollTarget: LiveRowKey? = nil,
        scrollTargetGeneration: Int = 0,
        copyFeedback: LiveCopyFeedback? = nil,
        copyFeedbackGeneration: Int = 0
    ) {
        self.mode = mode
        self.filter = filter
        self.selectedSessionId = selectedSessionId
        self.hoveredSessionId = hoveredSessionId
        if let explicitStatus = selectionStatus {
            self.selectionStatus = explicitStatus
        } else if let row = selectedRowKey {
            self.selectionStatus = .selected(row)
        } else {
            self.selectionStatus = .initialUnselected
        }
        self.hoveredRowKey = hoveredRowKey
        self.expandedMoreParents = expandedMoreParents
        self.expandedDetailKey = expandedDetailKey
        self.pendingScrollTarget = pendingScrollTarget
        self.scrollTargetGeneration = max(0, scrollTargetGeneration)
        self.copyFeedback = copyFeedback
        self.copyFeedbackGeneration = max(0, copyFeedbackGeneration)
    }
}

public enum SessionDeckEvent: Equatable, Sendable {
    // Legacy Stage 1 events (preserved for backwards compatibility)
    case setMode(SessionDeckMode), openBlackBox(preferredMissionId: String? = nil)
    case selectFilter(SessionStatusFilter, visibleIds: [String]), reconcileVisibleIds([String])
    case moveKeyboardSelection(delta: Int, visibleIds: [String]), activateSelected(visibleIds: [String])
    case setHoveredSession(String?, visibleIds: [String])

    // Stage 2 typed LiveProjection events
    case syncProjection(LiveProjection)
    case selectFilterProjected(SessionStatusFilter, projection: LiveProjection)
    case moveSelectionRow(delta: Int, projection: LiveProjection)
    case expandSelectionRow(projection: LiveProjection)
    case collapseSelectionRow(projection: LiveProjection)
    case activateSelectedRow(projection: LiveProjection)
    case activateRow(LiveRowKey, projection: LiveProjection)
    case toggleDetail(DelegationKey, projection: LiveProjection)
    case expandMore(parentKey: SessionKey, projection: LiveProjection)
    case collapseMore(parentKey: SessionKey, projection: LiveProjection)
    // External navigation (Notch and radar) may intentionally surface a hidden row.
    case revealDelegation(DelegationKey, parentKey: SessionKey?, isCurrentlyVisible: Bool)
    case requestDelegationAction(DelegationKey, projection: LiveProjection)
    case requestDelegationHandoffOnly(DelegationKey, projection: LiveProjection)
    case requestDelegationReplay(DelegationKey, projection: LiveProjection)
    case requestCopyCompact(SessionKey, projection: LiveProjection)
    case recordCopyFeedback(rowKey: LiveRowKey, action: LiveCopyAction, outcome: LiveCopyOutcome)
    case expireCopyFeedback(generation: Int)
    case clearScrollTarget
    /// Generation-checked scroll consumption (P0-08): ignores stale async callbacks from an older reveal.
    case consumeScrollTarget(generation: Int)
    case setHoveredRow(LiveRowKey?, projection: LiveProjection)
}

public enum SessionDeckEffect: Equatable, Sendable {
    // Legacy Stage 1 effects
    case jumpToSession(String), openBlackBox(preferredMissionId: String?)

    // Stage 2 typed effects
    case jumpToSessionKey(SessionKey, orphan: DelegationActionFingerprint? = nil)
    case revealRow(LiveRowKey)
    /// Carries full immutable fingerprint including expected command (P0-04).
    case copyDelegationCommand(fingerprint: DelegationActionFingerprint, action: LiveCopyAction)
    /// Secondary parent focus intent (P0-04/P0-05): re-verified, no markSeen, preserves panel open.
    case focusDelegationParent(fingerprint: DelegationActionFingerprint)
    case copyCompactCommand(sessionKey: SessionKey)
    /// Re-verified targeted Replay jump (P0-04): does NOT mutate deck mode until SessionStore verifies live target!
    case openBlackBoxForDelegation(fingerprint: DelegationActionFingerprint)
    case scheduleCopyFeedbackClear(generation: Int, after: TimeInterval)
}

public enum SessionDeckMachine {
    public static let copyFeedbackDuration: TimeInterval = 1.5

    @discardableResult
    public static func reduce(_ state: inout SessionDeckState, event: SessionDeckEvent) -> [SessionDeckEffect] {
        switch event {
        case .setMode(let target):
            guard state.mode != target else { return [] }
            state.mode = target
            guard target == .blackBox else { return [] }
            state.hoveredSessionId = nil
            state.hoveredRowKey = nil
            if state.pendingScrollTarget != nil {
                state.pendingScrollTarget = nil
                state.scrollTargetGeneration += 1
            }
            return [.openBlackBox(preferredMissionId: nil)]

        case .openBlackBox(let pref):
            state.mode = .blackBox
            state.hoveredSessionId = nil
            state.hoveredRowKey = nil
            if state.pendingScrollTarget != nil {
                state.pendingScrollTarget = nil
                state.scrollTargetGeneration += 1
            }
            return [.openBlackBox(preferredMissionId: (pref?.isEmpty == false) ? pref : nil)]

        case .selectFilter(let f, let ids):
            state.filter = f
            reconcile(&state, visibleIds: ids)
            return []

        case .reconcileVisibleIds(let ids):
            reconcile(&state, visibleIds: ids)
            return []

        case .moveKeyboardSelection(let delta, let ids):
            guard state.mode == .live else { return [] }
            state.selectedSessionId = SessionNavLogic.moveSelection(currentId: state.selectedSessionId, orderedIds: ids, delta: delta)
            return []

        case .activateSelected(let ids):
            guard state.mode == .live else { return [] }
            reconcile(&state, visibleIds: ids)
            return (state.selectedSessionId ?? ids.first).map { [.jumpToSession($0)] } ?? []

        case .setHoveredSession(let sid, let ids):
            state.hoveredSessionId = (state.mode == .live && sid.map(ids.contains) == true) ? sid : nil
            return []

        // MARK: Stage 2 Typed Projection Reducers

        case .syncProjection(let projection):
            reconcileProjection(&state, projection: projection)
            return []

        case .selectFilterProjected(let nextFilter, let projection):
            state.filter = nextFilter
            reconcileProjection(&state, projection: projection)
            return []

        case .moveSelectionRow(let delta, let projection):
            guard state.mode == .live else { return [] }
            reconcileProjection(&state, projection: projection)
            guard let next = moveRowSelection(current: state.selectedRowKey, ordered: projection.orderedRowKeys, delta: delta) else {
                state.selectedRowKey = nil
                state.selectedSessionId = nil
                return []
            }
            setSelectedRow(&state, next, scroll: true)
            return [.revealRow(next)]

        case .expandSelectionRow(let projection):
            guard state.mode == .live else { return [] }
            reconcileProjection(&state, projection: projection)
            guard let sel = state.selectedRowKey else { return [] }
            switch sel {
            case .delegation(let dk):
                guard projection.visibleDelegationKeys.contains(dk) else { return [] }
                state.expandedDetailKey = dk
                return []
            case .more(let pk):
                guard projection.visibleRootKeys.contains(pk) else { return [] }
                state.expandedMoreParents.insert(pk)
                setSelectedRow(&state, .root(pk), scroll: false)
                return []
            case .root(let pk):
                if let g = projection.rootGroupByKey[pk], g.hiddenOrdinaryCount > 0 {
                    state.expandedMoreParents.insert(pk)
                }
                return []
            }

        case .collapseSelectionRow(let projection):
            guard state.mode == .live else { return [] }
            reconcileProjection(&state, projection: projection)
            guard let sel = state.selectedRowKey else { return [] }
            switch sel {
            case .delegation(let dk):
                if state.expandedDetailKey == dk {
                    state.expandedDetailKey = nil
                    return []
                }
                if let pk = projection.parentKeyByRowKey[sel], projection.visibleRootKeys.contains(pk) {
                    setSelectedRow(&state, .root(pk), scroll: true)
                    return [.revealRow(.root(pk))]
                }
                return []
            case .more(let pk):
                if projection.visibleRootKeys.contains(pk) {
                    setSelectedRow(&state, .root(pk), scroll: true)
                    return [.revealRow(.root(pk))]
                }
                return []
            case .root(let pk):
                if let openDetail = state.expandedDetailKey,
                   projection.parentKeyByRowKey[.delegation(openDetail)] == pk {
                    state.expandedDetailKey = nil
                    return []
                }
                if let g = projection.rootGroupByKey[pk], g.canCollapseMore {
                    collapseParentMore(&state, parentKey: pk, projection: projection)
                }
                return []
            }

        case .activateSelectedRow(let projection):
            guard state.mode == .live else { return [] }
            reconcileProjection(&state, projection: projection)
            // P0-06: Only `.initialUnselected` may default Return to row 0.
            // If a previously selected row vanished or was filtered out (`.selectionInvalidated`), discard cleanly!
            let target: LiveRowKey?
            switch state.selectionStatus {
            case .selected(let row):
                target = row
            case .initialUnselected:
                target = projection.orderedRowKeys.first
            case .selectionInvalidated:
                target = nil
            }
            guard let row = target else { return [] }
            return activateVisibleRow(&state, rowKey: row, projection: projection)

        case .activateRow(let rowKey, let projection):
            guard state.mode == .live, projection.orderedRowKeys.contains(rowKey) else { return [] }
            return activateVisibleRow(&state, rowKey: rowKey, projection: projection)

        case .toggleDetail(let dk, let projection):
            guard state.mode == .live, projection.visibleDelegationKeys.contains(dk) else { return [] }
            if state.expandedDetailKey == dk {
                state.expandedDetailKey = nil
            } else {
                state.expandedDetailKey = dk
                setSelectedRow(&state, .delegation(dk), scroll: false)
            }
            return []

        case .expandMore(let pk, let projection):
            guard state.mode == .live, projection.visibleRootKeys.contains(pk) else { return [] }
            state.expandedMoreParents.insert(pk)
            if state.selectedRowKey == .more(parentKey: pk) {
                setSelectedRow(&state, .root(pk), scroll: false)
            }
            return []

        case .collapseMore(let pk, let projection):
            guard state.mode == .live else { return [] }
            collapseParentMore(&state, parentKey: pk, projection: projection)
            return []

        case .revealDelegation(let dk, let parentKey, let isCurrentlyVisible):
            state.mode = .live
            if !isCurrentlyVisible && state.filter != .all {
                state.filter = .all
            }
            if let pk = parentKey {
                state.expandedMoreParents.insert(pk)
            }
            state.expandedDetailKey = dk
            let row = LiveRowKey.delegation(dk)
            setSelectedRow(&state, row, scroll: true)
            return [.revealRow(row)]

        case .requestDelegationAction(let dk, let projection):
            guard state.mode == .live,
                  projection.visibleDelegationKeys.contains(dk),
                  let item = projection.delegationByKey[dk] else { return [] }
            guard !item.protectionState.blocksMutatingCommands || item.actionCapability == .jumpParent else { return [] }
            switch item.actionCapability {
            case .copyTakeover(let cmd):
                return [.copyDelegationCommand(fingerprint: projection.fingerprint(for: item, command: cmd), action: .takeover)]
            case .copyResume(let cmd):
                return [.copyDelegationCommand(fingerprint: projection.fingerprint(for: item, command: cmd), action: .resume)]
            case .copyHandoffOnly(let cmd):
                return [.copyDelegationCommand(fingerprint: projection.fingerprint(for: item, command: cmd), action: .handoffOnly)]
            case .jumpParent:
                return item.parentSessionKey != nil ? [.focusDelegationParent(fingerprint: projection.fingerprint(for: item))] : []
            case .awaitingThread, .none:
                return []
            }

        case .requestDelegationHandoffOnly(let dk, let projection):
            guard state.mode == .live,
                  projection.visibleDelegationKeys.contains(dk),
                  let item = projection.delegationByKey[dk],
                  !item.protectionState.blocksMutatingCommands,
                  let cmd = item.handoffOnlyCommand else { return [] }
            return [.copyDelegationCommand(fingerprint: projection.fingerprint(for: item, command: cmd), action: .handoffOnly)]

        case .requestDelegationReplay(let dk, let projection):
            guard state.mode == .live,
                  projection.visibleDelegationKeys.contains(dk),
                  let item = projection.delegationByKey[dk] else { return [] }
            // P0-04: Do NOT flip `state.mode = .blackBox` before live verification succeeds!
            return [.openBlackBoxForDelegation(fingerprint: projection.fingerprint(for: item))]

        case .requestCopyCompact(let sk, let projection):
            guard state.mode == .live, projection.visibleRootKeys.contains(sk) else { return [] }
            return [.copyCompactCommand(sessionKey: sk)]

        case .recordCopyFeedback(let rowKey, let action, let outcome):
            state.copyFeedbackGeneration += 1
            let gen = state.copyFeedbackGeneration
            state.copyFeedback = LiveCopyFeedback(rowKey: rowKey, action: action, outcome: outcome, generation: gen)
            return [.scheduleCopyFeedbackClear(generation: gen, after: copyFeedbackDuration)]

        case .expireCopyFeedback(let gen):
            if state.copyFeedback?.generation == gen {
                state.copyFeedback = nil
            }
            return []

        case .clearScrollTarget:
            state.pendingScrollTarget = nil
            return []

        case .consumeScrollTarget(let gen):
            if state.scrollTargetGeneration == gen {
                state.pendingScrollTarget = nil
            }
            return []

        case .setHoveredRow(let rowKey, let projection):
            guard state.mode == .live, let rk = rowKey, projection.orderedRowKeys.contains(rk) else {
                state.hoveredRowKey = nil
                state.hoveredSessionId = nil
                return []
            }
            state.hoveredRowKey = rk
            state.hoveredSessionId = rk.rootSessionKey?.rawId
            return []
        }
    }

    private static func moveRowSelection(current: LiveRowKey?, ordered: [LiveRowKey], delta: Int) -> LiveRowKey? {
        guard !ordered.isEmpty else { return nil }
        guard let current, let idx = ordered.firstIndex(of: current) else {
            return delta >= 0 ? ordered.first : ordered.last
        }
        let n = ordered.count
        return ordered[((idx + delta) % n + n) % n]
    }

    private static func setSelectedRow(_ state: inout SessionDeckState, _ row: LiveRowKey?, scroll: Bool) {
        if let row {
            state.selectionStatus = .selected(row)
        } else if case .selected = state.selectionStatus {
            state.selectionStatus = .selectionInvalidated
        }
        state.selectedSessionId = row?.rootSessionKey?.rawId
        if scroll, let row {
            state.pendingScrollTarget = row
            state.scrollTargetGeneration += 1
        }
    }

    private static func activateVisibleRow(_ state: inout SessionDeckState, rowKey: LiveRowKey, projection: LiveProjection) -> [SessionDeckEffect] {
        switch rowKey {
        case .root(let sk):
            guard projection.visibleRootKeys.contains(sk) else { return [] }
            setSelectedRow(&state, rowKey, scroll: false)
            return [.jumpToSessionKey(sk, orphan: projection.orphanFingerprint(for: sk))]
        case .delegation(let dk):
            guard projection.visibleDelegationKeys.contains(dk) else { return [] }
            setSelectedRow(&state, rowKey, scroll: false)
            state.expandedDetailKey = (state.expandedDetailKey == dk) ? nil : dk
            return []
        case .more(let pk):
            guard projection.visibleRootKeys.contains(pk) else { return [] }
            if projection.rootGroupByKey[pk]?.canCollapseMore == true {
                collapseParentMore(&state, parentKey: pk, projection: projection)
            } else {
                state.expandedMoreParents.insert(pk)
            }
            setSelectedRow(&state, .root(pk), scroll: false)
            return []
        }
    }

    private static func collapseParentMore(_ state: inout SessionDeckState, parentKey: SessionKey, projection: LiveProjection) {
        state.expandedMoreParents.remove(parentKey)
        guard let group = projection.rootGroupByKey[parentKey] else { return }
        let ordinary = group.allChildren.filter { $0.urgency == .none }
        let hiddenAfterCollapse = Set(ordinary.dropFirst(LiveProjection.defaultVisibleOrdinaryChildrenPerParent).map(\.key))
        if let open = state.expandedDetailKey, hiddenAfterCollapse.contains(open) {
            state.expandedDetailKey = nil
        }
        // R2 P1-3: Clear stale pending scroll target on collapse & bump generation so revealed 3rd child
        // is never pinned visible and any in-flight async scroll callback is discarded.
        if let pending = state.pendingScrollTarget {
            switch pending {
            case .delegation(let dk) where hiddenAfterCollapse.contains(dk):
                state.pendingScrollTarget = nil
                state.scrollTargetGeneration += 1
            case .more(let pk) where pk == parentKey:
                state.pendingScrollTarget = nil
                state.scrollTargetGeneration += 1
            default:
                break
            }
        }
        switch state.selectedRowKey {
        case .delegation(let dk) where hiddenAfterCollapse.contains(dk):
            setSelectedRow(&state, .root(parentKey), scroll: false)
        case .more(let pk) where pk == parentKey:
            setSelectedRow(&state, .root(parentKey), scroll: false)
        default:
            break
        }
    }

    private static func reconcileProjection(_ state: inout SessionDeckState, projection: LiveProjection) {
        let validRows = Set(projection.orderedRowKeys)
        if case .selected(let sel) = state.selectionStatus, !validRows.contains(sel) {
            state.selectionStatus = .selectionInvalidated
            state.selectedSessionId = nil
        }
        if let hov = state.hoveredRowKey, !validRows.contains(hov) {
            state.hoveredRowKey = nil
            state.hoveredSessionId = nil
        }
        if let detail = state.expandedDetailKey, !projection.visibleDelegationKeys.contains(detail) {
            state.expandedDetailKey = nil
        }
        if let pending = state.pendingScrollTarget, !validRows.contains(pending) {
            state.pendingScrollTarget = nil
        }
        if let fb = state.copyFeedback, !validRows.contains(fb.rowKey) {
            state.copyFeedback = nil
        }
        if projection.filter == .all {
            state.expandedMoreParents.formIntersection(projection.visibleRootKeys)
        }
    }

    private static func reconcile(_ state: inout SessionDeckState, visibleIds: [String]) {
        if let sel = state.selectedSessionId, !visibleIds.contains(sel) { state.selectedSessionId = nil }
        if let hov = state.hoveredSessionId, !visibleIds.contains(hov) { state.hoveredSessionId = nil }
    }
}

public enum CursorStackTransition: Equatable, Sendable { case none, pushPointingHand, popPointingHand }

public struct CursorStackState: Equatable, Sendable {
    public private(set) var activeTokens: Set<String> = []
    public init() {}
    public var isPointingHandPushed: Bool { !activeTokens.isEmpty }
    public mutating func setActive(_ active: Bool, token: String) -> CursorStackTransition {
        let wasEmpty = activeTokens.isEmpty
        if active {
            activeTokens.insert(token)
            return wasEmpty ? .pushPointingHand : .none
        }
        activeTokens.remove(token)
        return (!wasEmpty && activeTokens.isEmpty) ? .popPointingHand : .none
    }
    public mutating func releaseAll() -> CursorStackTransition {
        guard !activeTokens.isEmpty else { return .none }
        activeTokens.removeAll()
        return .popPointingHand
    }
}

public struct ModelFocusState: Equatable, Sendable {
    public var columnHoveredId, rowHoveredId: String?
    public var effectiveFocusedId: String? { columnHoveredId ?? rowHoveredId }
    public init(columnHoveredId: String? = nil, rowHoveredId: String? = nil) { (self.columnHoveredId, self.rowHoveredId) = (columnHoveredId, rowHoveredId) }
    public mutating func setColumnHover(_ id: String?) { columnHoveredId = id }
    public mutating func setRowHover(_ id: String?, inside: Bool) {
        if inside { rowHoveredId = id } else if rowHoveredId == id { rowHoveredId = nil }
    }
    public mutating func reconcile(validIds: Set<String>) {
        if let c = columnHoveredId, !validIds.contains(c) { columnHoveredId = nil }
        if let r = rowHoveredId, !validIds.contains(r) { rowHoveredId = nil }
    }
    public mutating func reset() { (columnHoveredId, rowHoveredId) = (nil, nil) }
}

public struct TransientBannerState: Equatable, Sendable {
    public private(set) var messageKey: String? = nil
    public private(set) var generation = 0
    public init() {}
    public mutating func show(_ key: String?) -> Int? {
        generation += 1
        messageKey = key
        return key != nil ? generation : nil
    }
    @discardableResult
    public mutating func expire(generation token: Int) -> Bool {
        guard token == generation, messageKey != nil else { return false }
        messageKey = nil
        return true
    }
}

public struct SessionKeyModifiers: OptionSet, Equatable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let command = SessionKeyModifiers(rawValue: 1 << 0)
    public static let option = SessionKeyModifiers(rawValue: 1 << 1)
    public static let control = SessionKeyModifiers(rawValue: 1 << 2)
    public static let shift = SessionKeyModifiers(rawValue: 1 << 3)
    public static let numericPad = SessionKeyModifiers(rawValue: 1 << 4)
    public static let function = SessionKeyModifiers(rawValue: 1 << 5)
    public static let arrowKeyBenign: SessionKeyModifiers = [.numericPad, .function]
}

enum TimeStepperRoute: Equatable, Sendable {
    case pila, month, year

    static func resolve(mode: TelemetryVisualMode, isYear: Bool) -> Self {
        mode == .pila ? .pila : isYear ? .year : .month
    }
}

extension PilaTimeSelection {
    static func fullDay(_ key: String, today: String) -> Self? {
        guard key >= "1970-01-01", key <= today, AppDate.parseDayKeyComponents(key) != nil else { return nil }
        return Self(dayKey: key)
    }
}

enum PilaWeekdayInk: Equatable, Sendable {
    case ink, inkQuiet, inkMuted

    static func resolve(day: PilaTimeSelection?, isToday: Bool, selection: PilaTimeSelection?) -> Self {
        guard let day else { return .inkMuted }
        return isToday || selection?.dayKey == day.dayKey ? .ink : .inkQuiet
    }
}

enum PopoverEscapeRoute: Equatable, Sendable {
    enum Responder: Equatable, Sendable { case editableText, button, nativeControl, view, none }
    enum Focus: Equatable, Sendable { case canvas, action, barcode, matrix }

    case passToResponder, clearFocus, unwind

    static func resolve(mode: TelemetryVisualMode, isUsageTab: Bool, responder: Responder, focus: Focus) -> Self {
        guard mode == .pila else { return responder == .editableText ? .passToResponder : .unwind }
        switch responder {
        case .editableText, .nativeControl: return .passToResponder
        case .button: return .clearFocus
        case .none: return .unwind
        case .view:
            // TIME reuses the barcode but owns its own focus-exit command.
            return isUsageTab && focus != .action ? .unwind : .passToResponder
        }
    }
}

struct PilaBarcodeInspection: Equatable, Sendable {
    private(set) var pointer: String?
    private(set) var keyboard: String?
    var target: String? { keyboard ?? pointer }

    mutating func hover(_ day: String?) {
        pointer = day
        if day != nil { keyboard = nil }
    }

    mutating func inspect(_ day: String?) { keyboard = day }
}

public enum SessionKeyFocus: Equatable, Sendable {
    case canvas, nativeControl, action, selector, scrubber
}

public enum SessionKeyAction: Equatable, Sendable {
    case moveSelection(delta: Int), activateSelected, expandSelection, collapseSelection
    case replayTogglePlay, replayStepPrev, replayStepNext, replayScrub(ReplayScrubCommand), ignore
}

public enum SessionKeyRouter {
    public static let keyCodeReturn: UInt16 = 36
    public static let keyCodeSpace: UInt16 = 49
    public static let keyCodeEnter: UInt16 = 76
    public static let keyCodeLeftArrow: UInt16 = 123
    public static let keyCodeRightArrow: UInt16 = 124
    public static let keyCodeDownArrow: UInt16 = 125
    public static let keyCodeUpArrow: UInt16 = 126

    public static func route(keyCode: UInt16, modifiers: SessionKeyModifiers, isPanelVisible: Bool,
                             isSessionTabActive: Bool, mode: SessionDeckMode = .live,
                             focus: SessionKeyFocus = .canvas) -> SessionKeyAction {
        guard isPanelVisible, isSessionTabActive, focus != .nativeControl else { return .ignore }
        let mods = modifiers.subtracting(.arrowKeyBenign)
        if focus == .scrubber, mode == .blackBox {
            guard mods.isEmpty || mods == .shift else { return .ignore }
            switch keyCode {
            case 115: return .replayScrub(.start)
            case 119: return .replayScrub(.end)
            case keyCodeLeftArrow, keyCodeRightArrow:
                return .replayScrub(.step(forward: keyCode == keyCodeRightArrow, coarse: mods == .shift))
            default: return .ignore
            }
        }
        guard mods.isEmpty else { return .ignore }
        if focus != .canvas && [keyCodeSpace, keyCodeReturn, keyCodeEnter].contains(keyCode) { return .ignore }
        if focus == .selector && [keyCodeLeftArrow, keyCodeRightArrow].contains(keyCode) { return .ignore }
        switch (mode, keyCode) {
        case (.live, keyCodeDownArrow): return .moveSelection(delta: 1)
        case (.live, keyCodeUpArrow): return .moveSelection(delta: -1)
        case (.live, keyCodeRightArrow): return .expandSelection
        case (.live, keyCodeLeftArrow): return .collapseSelection
        case (.live, keyCodeReturn), (.live, keyCodeEnter): return .activateSelected
        case (.blackBox, keyCodeSpace): return modifiers.isEmpty ? .replayTogglePlay : .ignore
        case (.blackBox, keyCodeLeftArrow): return .replayStepPrev
        case (.blackBox, keyCodeRightArrow): return .replayStepNext
        default: return .ignore
        }
    }
}

public enum TokenFlowFocus<Channel: Hashable & Sendable>: Equatable, Sendable {
    case none, model(String), channel(Channel)
    public var modelId: String? {
        if case .model(let id) = self { return id }
        return nil
    }
    public var channel: Channel? {
        if case .channel(let ch) = self { return ch }
        return nil
    }
    public mutating func setModel(_ id: String?) {
        if let id { self = .model(id) } else if case .model = self { self = .none }
    }
    public mutating func setChannel(_ ch: Channel?) {
        if let ch { self = .channel(ch) } else if case .channel = self { self = .none }
    }
    public mutating func reconcile(validModelIds: Set<String>) {
        if case .model(let id) = self, !validModelIds.contains(id) { self = .none }
    }
    public mutating func reset() { self = .none }
}

public struct ChartInspectionState<Scope: Equatable & Sendable, Target: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var scope: Scope
    public private(set) var target: Target?
    public init(scope: Scope, target: Target? = nil) { (self.scope, self.target) = (scope, target) }
    @discardableResult
    public mutating func syncScope(_ nextScope: Scope) -> Bool {
        guard nextScope != scope else { return false }
        (scope, target) = (nextScope, nil)
        return true
    }
    public mutating func setTarget(_ next: Target?) { target = next }
    public mutating func reset() { target = nil }
}

public struct BoundedLRUState<Key: Hashable, Value> {
    public let maxEntries: Int
    private var entries: [Key: Value] = [:]
    private var order: [Key] = []
    public init(maxEntries: Int) { self.maxEntries = max(1, maxEntries) }
    public var count: Int { entries.count }
    public var keysInLRUOrder: [Key] { order }

    public mutating func get(_ key: Key) -> Value? {
        guard let hit = entries[key] else { return nil }
        if let idx = order.firstIndex(of: key), idx != order.count - 1 {
            order.remove(at: idx)
            order.append(key)
        }
        return hit
    }
    public mutating func set(_ value: Value, for key: Key) {
        entries[key] = value
        if let idx = order.firstIndex(of: key) { order.remove(at: idx) }
        order.append(key)
        while order.count > maxEntries { entries.removeValue(forKey: order.removeFirst()) }
    }
    public mutating func trim(to maxCount: Int) {
        trim(to: maxCount, keeping: [])
    }
    public mutating func trim(to maxCount: Int, keeping protectedKeys: Set<Key>) {
        let target = max(0, maxCount)
        if protectedKeys.isEmpty {
            guard target > 0 else {
                removeAll()
                return
            }
            guard order.count > target else { return }
            let n = order.count - target
            for key in order.prefix(n) { entries.removeValue(forKey: key) }
            order.removeFirst(n)
            return
        }
        guard order.count > target else { return }
        var remaining = order.count
        var kept: [Key] = []
        kept.reserveCapacity(max(target, min(order.count, protectedKeys.count)))
        for key in order {
            if remaining > target && !protectedKeys.contains(key) {
                entries.removeValue(forKey: key)
                remaining -= 1
            } else {
                kept.append(key)
            }
        }
        order = kept
    }
    public mutating func removeAll() {
        entries.removeAll()
        order.removeAll()
    }
}

extension BoundedLRUState: Equatable where Value: Equatable {}
extension BoundedLRUState: Sendable where Key: Sendable, Value: Sendable {}

public enum PolarHoverTarget: Equatable, Sendable {
    case arc(PolarArc), day(String)
    public var dayKey: String {
        switch self {
        case .arc(let a): a.dayKey
        case .day(let k): k
        }
    }
    public var arc: PolarArc? {
        if case .arc(let a) = self { return a }
        return nil
    }
    public var ledgerDayKey: String? {
        if case .day(let k) = self { return k }
        return nil
    }
}

public struct PolarChronometerInspectionState: Equatable, Sendable {
    public private(set) var scopeDayKeys: [String]
    public private(set) var hover: PolarHoverTarget?
    public private(set) var pinnedDayKey: String?
    public var hoveredArc: PolarArc? { hover?.arc }
    public var hoveredDayKey: String? { hover?.ledgerDayKey }
    public var effectiveDayKey: String? { hover?.dayKey ?? pinnedDayKey }
    public var isPinnedOnly: Bool { hover == nil && pinnedDayKey != nil }
    public var hasAnyFocus: Bool { hover != nil || pinnedDayKey != nil }

    public init(scopeDayKeys: [String] = [], hover: PolarHoverTarget? = nil, pinnedDayKey: String? = nil) {
        (self.scopeDayKeys, self.hover, self.pinnedDayKey) = (scopeDayKeys, hover, pinnedDayKey)
    }
    private func inScope(_ dayKey: String) -> Bool { scopeDayKeys.isEmpty || scopeDayKeys.contains(dayKey) }
    public mutating func setHoveredArc(_ arc: PolarArc?) {
        if let arc {
            if inScope(arc.dayKey) { hover = .arc(arc) } else if case .arc = hover { hover = nil }
        } else if case .arc = hover { hover = nil }
    }
    public mutating func setHoveredDay(_ dayKey: String, inside: Bool) {
        if inside { if inScope(dayKey) { hover = .day(dayKey) } } else if hover == .day(dayKey) { hover = nil }
    }
    @discardableResult
    public mutating func togglePin(dayKey: String) -> Bool {
        if pinnedDayKey == dayKey {
            pinnedDayKey = nil
            return false
        }
        guard inScope(dayKey) else { return false }
        pinnedDayKey = dayKey
        return true
    }
    @discardableResult
    public mutating func clearPin() -> Bool {
        guard pinnedDayKey != nil else { return false }
        pinnedDayKey = nil
        return true
    }
    @discardableResult
    public mutating func tapDial() -> Bool? {
        if let arc = hoveredArc { return togglePin(dayKey: arc.dayKey) }
        return clearPin() ? false : nil
    }
    @discardableResult
    public mutating func reconcile(dayKeys: [String], validArcs: [PolarArc]? = nil) -> Bool {
        if dayKeys != scopeDayKeys {
            (scopeDayKeys, hover, pinnedDayKey) = (dayKeys, nil, nil)
            return true
        }
        if let pin = pinnedDayKey, !dayKeys.contains(pin) { pinnedDayKey = nil }
        switch hover {
        case .arc(let a) where !dayKeys.contains(a.dayKey) || validArcs.map({ !$0.contains(a) }) == true: hover = nil
        case .day(let k) where !dayKeys.contains(k): hover = nil
        default: break
        }
        return false
    }
    public mutating func reset() { (hover, pinnedDayKey) = (nil, nil) }
}

public enum MonthElevationFocus: Equatable, Sendable {
    case day(Int), diurnalBin(Int)
    public var dayIndex: Int? {
        if case .day(let i) = self { return i }
        return nil
    }
    public var diurnalBinIndex: Int? {
        if case .diurnalBin(let i) = self { return i }
        return nil
    }
}

public struct YearContourHoverTarget: Equatable, Sendable {
    public let dayKey: String
    public let normX, normY: Double
    public var normPos: Point2D { Point2D(x: normX, y: normY) }
    public init(dayKey: String, normX: Double, normY: Double) { (self.dayKey, self.normX, self.normY) = (dayKey, normX, normY) }
}

// MARK: - Pila inspection

/// A gap changes the inspected span, never the explicitly inspected track.
enum PilaReplayInspection {
    static func trackID(hover: String?, focus: String?, fallback: String?) -> String? {
        hover ?? focus ?? fallback
    }
}

/// Preview clicks are valid only for the rendered route. External navigation
/// has different semantics and may explicitly clear a filter to reveal a row.
struct PilaPreviewReveal: Equatable, Sendable {
    let fingerprint: DelegationActionFingerprint
    let parent: SessionKey?
    let visibility: LiveSourceVisibility
    let filter: SessionStatusFilter

    func event(in projection: LiveProjection, resolution: DelegationResolution,
               enabled: Set<AgentSource>, epoch: UInt64, current: LiveSourceVisibility) -> SessionDeckEvent? {
        let key = fingerprint.key
        let row = LiveRowKey.delegation(key)
        guard visibility.sameSelection(as: current), current.active.isSubset(of: enabled),
              projection.filter == filter, fingerprint.sourceAuthEpoch == epoch,
              let owner = fingerprint.parentSessionKey, enabled.contains(owner.source),
              let item = resolution.itemByKey[key], item.childSource == key.childSource,
              fingerprint.matches(item), PilaLiveAlert.child(item) != nil,
              projection.visibleDelegationKeys.contains(key), projection.delegationByKey[key] == item,
              projection.parentKeyByRowKey[row] == owner else { return nil }
        let moved = projection.passthroughByKey[key]?.parentSessionKey == owner
        if let parent {
            guard parent == owner, current.active.contains(parent.source),
                  projection.visibleRootKeys.contains(parent),
                  moved || projection.rootGroupByKey[parent]?.visibleChildren.contains(item) == true else { return nil }
        } else {
            // A status filter can hide a selected parent too. Its authorized
            // child remains actionable even when the parent has no visible row.
            guard moved, !projection.visibleRootKeys.contains(owner),
                  current.active.contains(item.childSource) || current.active.contains(owner.source) else { return nil }
        }
        // A parent can expose its own manifest without access to the external ledger.
        guard enabled.contains(item.childSource) || item.kind != .matchedLive else { return nil }
        return .revealDelegation(key, parentKey: moved ? nil : parent, isCurrentlyVisible: true)
    }
}

/// Capture the rendered identity before a mouse, keyboard or VoiceOver
/// callback can outlive its scan. Verify against the latest authorized rows.
struct PilaRowActivation: Equatable, Sendable {
    let row: LiveRowKey
    let epoch: UInt64
    let filter: SessionStatusFilter
    let visibility: LiveSourceVisibility
    let fingerprint: DelegationActionFingerprint?
    let wasPrimary: Bool

    init(row: LiveRowKey, projection: LiveProjection, epoch: UInt64, visibility: LiveSourceVisibility) {
        self.row = row
        self.epoch = epoch
        self.filter = projection.filter
        self.visibility = visibility
        self.wasPrimary = projection.pilaAttentionKeys.first == row
        self.fingerprint = projection.pilaItem(for: row).map {
            DelegationActionFingerprint(item: $0, sourceAuthEpoch: epoch)
        }
    }

    func event(in projection: LiveProjection, resolution: DelegationResolution, enabled: Set<AgentSource>,
               epoch: UInt64, current: LiveSourceVisibility, expanded: DelegationKey?) -> SessionDeckEvent? {
        guard self.epoch == epoch, visibility.sameSelection(as: current), current.active.isSubset(of: enabled),
              filter == projection.filter, projection.orderedRowKeys.contains(row),
              !wasPrimary || projection.pilaAttentionKeys.first == row else { return nil }
        let item = projection.pilaItem(for: row)
        if let fingerprint {
            guard let item, item.childSource == fingerprint.key.childSource, fingerprint.matches(item),
                  resolution.itemByKey[item.key] == item,
                  enabled.contains(item.childSource) || item.kind != .matchedLive else { return nil }
        } else if item != nil { return nil }

        switch row {
        case .root(let key):
            guard current.active.contains(key.source), projection.visibleRootKeys.contains(key),
                  resolution.orphanBySessionKey[key] == item else { return nil }
        case .delegation(let key):
            guard let item, let fingerprint, let owner = item.parentSessionKey,
                  projection.visibleDelegationKeys.contains(key), projection.parentKeyByRowKey[row] == owner,
                  enabled.contains(owner.source), current.active.contains(owner.source) ||
                  (current.active.contains(item.childSource) && projection.passthroughByKey[key] != nil) else { return nil }
            if wasPrimary && expanded != key {
                let request = PilaPreviewReveal(fingerprint: fingerprint,
                    parent: projection.visibleRootKeys.contains(owner) ? owner : nil, visibility: visibility, filter: filter)
                return request.event(in: projection, resolution: resolution, enabled: enabled, epoch: epoch, current: current)
            }
        case .more(let parent):
            guard current.active.contains(parent.source) else { return nil }
        }
        return .activateRow(row, projection: projection)
    }
}

private extension LiveSourceVisibility {
    // Publishing a poll retires wait-age baselines without changing selection.
    func sameSelection(as other: Self) -> Bool {
        generation == other.generation && active == other.active
    }
}

private extension LiveProjection {
    func pilaItem(for row: LiveRowKey) -> DelegationItem? {
        switch row {
        case .root(let key): rootGroupByKey[key]?.orphanDelegation
        case .delegation(let key): delegationByKey[key]
        case .more: nil
        }
    }
}
