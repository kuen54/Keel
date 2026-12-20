import SwiftUI

struct PilaPlanSourceCard: View {
    let input: PilaPlanSourceInput
    @Environment(\.localizer) private var loc

    var body: some View {
        if input.summary.status == .unobserved {
            PilaStateCard(title: input.source.displayName, description: loc("pilaUnobserved"))
        } else {
            PilaSkeletonCard(title: input.source.displayName)
        }
    }
}
