import SwiftUI

struct PilaTimeView: View {
    let input: PilaTimeInput
    @Environment(\.localizer) private var loc

    var body: some View {
        if input.loadFailed {
            PilaStateCard(glyph: .flag, title: loc("pilaLoadFailed"), onRetry: input.actions.onRetry)
        } else {
            PilaSkeletonCard(title: input.timeRange.label(loc))
        }
    }
}
