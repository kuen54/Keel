import SwiftUI

/// Both decks size their faces independently, including the card insets.
/// The shared ticket measures the split at the center of the perforation.
struct PilaTimePlanDuplex<Primary: View, Secondary: View>: View {
    @Environment(\.agyTheme) private var theme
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
                       primary: { face(primary(), tone: .warm) },
                       secondary: { face(secondary(), tone: secondaryTone) })
            .frame(height: height)
    }

    // Anchor the paper to each clipped face. The shared ticket centers its
    // two background layers together when the stacked faces differ in height.
    @ViewBuilder private func face(_ content: some View, tone: PilaCardTone) -> some View {
        if secondaryTone == .warm {
            content
        } else {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    tone.fill(theme.pila).padding(.horizontal, -22).padding(.vertical, -20)
                }
        }
    }
}
