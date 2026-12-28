import SwiftUI

struct PilaWaitPaperChip: View {
    let text: String
    @Environment(\.agyTheme) private var theme

    var body: some View {
        monoText(text, 8.5, weight: .semibold, color: theme.pila.waitChipFg, tabular: true)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(theme.pila.waitChipBg, in: Capsule())
            .overlay(Capsule().strokeBorder(theme.pila.waitChipBorder, lineWidth: 0.55))
    }
}
