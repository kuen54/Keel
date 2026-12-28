import Foundation

extension UsageStore {
    /// After the focused responder has declined Esc, unwind exactly one layer.
    func handlePilaEscape() -> Bool {
        pilaEscape.dismissTop() || dismissActiveDrillDownIfNeeded()
    }
}
