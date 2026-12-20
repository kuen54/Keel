import SwiftUI

struct PilaCostView: View {
    let input: PilaCostInput
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaSkeletonCard(title: loc("cost"))
    }
}

struct PilaDrillDownCard: View {
    let input: PilaDrillDownInput
    @Environment(\.localizer) private var loc

    var body: some View {
        if input.phase.activeTarget != nil {
            PilaSkeletonCard(title: loc("drillDownTopSessionsTag"))
        }
    }
}
