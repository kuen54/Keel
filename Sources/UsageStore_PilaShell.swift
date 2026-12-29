import Foundation

extension UsageStore {
    /// After the focused responder has declined Esc, unwind exactly one layer.
    func handlePilaEscape() -> Bool {
        if pilaEscape.dismissTop() { return true }
        return dismissActiveDrillDownIfNeeded()
    }

    func handlePilaPanelClosed() {
        updatePlanExpansion(.close)
    }
}
