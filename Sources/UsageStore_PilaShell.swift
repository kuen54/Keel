import Foundation

extension UsageStore {
    /// After the focused responder has declined Esc, unwind exactly one layer.
    func handlePilaEscape() -> Bool {
        if pilaEscape.dismissTop() { return true }
        // The detail can be selected before SwiftUI mounts its escape entry.
        if PilaPlanDetail.expandedSource(pilaPlanPrimarySource, mode: visualMode, onPlan: selectedTab == .subscription) != nil {
            return PilaPlanDetail.dismiss(&pilaPlanPrimarySource)
        }
        return dismissActiveDrillDownIfNeeded()
    }

    func handlePilaPanelClosed() {
        if pilaPlanPrimarySource != nil { PilaPlanDetail.dismiss(&pilaPlanPrimarySource) }
    }
}
