import SwiftUI

struct PilaLiveDeckActions {
    let onSelectFilter: (SessionStatusFilter) -> Void
    let onSelectDeckMode: (SessionDeckMode) -> Void
    let onSelectRow: (LiveRowKey) -> Void
    let onActivateRoot: (SessionKey) -> Void
    let onActivateDelegation: (DelegationActionFingerprint) -> Void
    let onRevealDelegation: (DelegationKey, SessionKey?) -> Void
    let onToggleDetail: (DelegationKey) -> Void
    let onToggleOrphanDetail: (SessionKey) -> Void
    let onExpandMore: (SessionKey) -> Void
    let onCollapseMore: (SessionKey) -> Void
    let onCopyCompact: (SessionKey) -> Void
    // Preserve the rendered target for verification by the shell, including orphan replay.
    let onOpenReplay: (LiveRowKey, DelegationActionFingerprint?) -> Void
    let onOpenDelegationAction: (DelegationActionFingerprint, DelegationRowAction) -> Void
    let onHoverRow: (LiveRowKey?) -> Void
}

struct PilaLiveRenderSnapshot: Equatable {
    let context: PilaRenderContext
    let projection: LiveProjection
    let topology: PilaTopologyStripLayout
    let titlesByKey, instructionsByKey: [SessionKey: String]
    let contextSnapshotsByKey: [SessionKey: SessionContextSnapshot]
    let sourceAuthEpoch: UInt64
    let selectedRowKey: LiveRowKey?
    let expandedParentKeys: Set<SessionKey>
    let filter: SessionStatusFilter
    let deckMode: SessionDeckMode
    let expandedDetailKey: DelegationKey?
    let expandedOrphanKey: SessionKey?
    let showSourceBadges, codexAvailable: Bool

    func fingerprint(for item: DelegationItem, copyAction: LiveCopyAction? = nil) -> DelegationActionFingerprint {
        let command = copyAction.flatMap { SessionLogic.resolvedCopyCommand(for: item, action: $0) }
        return .init(item: item, expectedCommand: command, sourceAuthEpoch: sourceAuthEpoch)
    }
}

@MainActor final class PilaLiveRouter {
    var actions: PilaLiveDeckActions
    init(actions: PilaLiveDeckActions) { self.actions = actions }
}

@MainActor final class PilaLiveTPSChannel: ObservableObject {
    struct ScopeKey: Hashable, Sendable {
        var sources: Set<AgentSource> = []
        var filter: SessionStatusFilter = .all
        var sourceAuthEpoch: UInt64 = 0
        var isFilteredScope = false
    }

    @Published private(set) var snapshot: LiveTPSSnapshot
    private(set) var isFilteredScope: Bool
    private var history = PilaSparklineHistory<ScopeKey>()

    init(snapshot: LiveTPSSnapshot = .idle, isFilteredScope: Bool = false) {
        let snapshot = snapshot.pilaPresentation
        self.snapshot = snapshot
        self.isFilteredScope = isFilteredScope
        _ = history.update(snapshot.sparkline, isWorking: snapshot.isWorking,
                           scopeKey: ScopeKey(isFilteredScope: isFilteredScope))
    }

    func update(_ next: LiveTPSSnapshot, isFilteredScope: Bool) {
        update(next, scopeKey: ScopeKey(isFilteredScope: isFilteredScope))
    }

    func update(_ next: LiveTPSSnapshot, scopeKey: ScopeKey) {
        let next = next.pilaPresentation
        let curve = history.update(next.sparkline, isWorking: next.isWorking, scopeKey: scopeKey)
        let display = next == .idle && !curve.isEmpty
            ? LiveTPSSnapshot(currentTPS: 0, peakTPS: 0, perSessionTPS: [:], sparkline: curve, isWorking: false)
            : next
        guard snapshot != display || isFilteredScope != scopeKey.isFilteredScope else { return }
        // A scope-only change still needs to refresh the strip. Publish once.
        isFilteredScope = scopeKey.isFilteredScope
        snapshot = display
    }
}
