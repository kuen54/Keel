import SwiftUI

/// Both decks size their faces independently, including the card insets.
/// The shared ticket measures the split at the center of the perforation.
struct PilaTimePlanDuplex<Primary: View, Secondary: View>: View {
    let primaryId, secondaryId: String
    let primaryKind, secondaryKind: PilaFaceKind
    var secondaryTone: PilaCardTone = .warm
    let primaryHeight, secondaryHeight: CGFloat
    @ViewBuilder let primary: () -> Primary
    @ViewBuilder let secondary: () -> Secondary

    var body: some View {
        let seam = PilaBridgeTicketMetrics().seamGap
        let height = primaryHeight + seam + secondaryHeight
        PilaDuplexCard(axis: .stacked, splitFraction: (primaryHeight + seam / 2) / height,
                       tone: .warm, secondaryTone: secondaryTone,
                       primaryId: primaryId, secondaryId: secondaryId,
                       primaryKind: primaryKind, secondaryKind: secondaryKind,
                       primary: primary, secondary: secondary)
            .frame(height: height)
    }
}
