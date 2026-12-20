import SwiftUI

struct PilaSessionView: View {
    let input: PilaLiveDeckInput
    @Environment(\.localizer) private var loc

    var body: some View {
        if input.pathInput.projection.orderedRowKeys.isEmpty {
            PilaStateCard(title: loc("pilaNoSessions"))
        } else {
            PilaSkeletonCard(title: loc("sessionTab"))
        }
    }
}
