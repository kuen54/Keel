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

    var compactKeys: Set<SessionKey> = []
    var replayableDelegations: Set<DelegationKey> = []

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
    @Published private(set) var snapshot: LiveTPSSnapshot = .idle

    // The scanner owns the GLOBAL sample window. Never restore a previous
    // curve on idle, or reset the window on a list-only filter change.
    func update(_ next: LiveTPSSnapshot) {
        let display = next.pilaPresentation
        if snapshot != display { snapshot = display }
    }
}
