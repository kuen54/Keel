import SwiftUI

struct PilaTokensView: View {
    let input: PilaTokensInput
    @Environment(\.localizer) private var loc

    var body: some View {
        PilaSkeletonCard(title: loc("tokens"))
    }
}
