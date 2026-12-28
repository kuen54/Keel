import SwiftUI

struct PilaProportionalDotScale: View, Equatable {
    let fraction: Double
    var dotCount = 20
    var activeDiameter: CGFloat = 3.2
    var emptyDiameter: CGFloat = 1.6
    var width: CGFloat = 90
    var height: CGFloat = 8
    @Environment(\.agyTheme) private var theme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fraction == rhs.fraction && lhs.dotCount == rhs.dotCount &&
        lhs.activeDiameter == rhs.activeDiameter && lhs.emptyDiameter == rhs.emptyDiameter &&
        lhs.width == rhs.width && lhs.height == rhs.height
    }

    var body: some View {
        let colors = theme.pila
        Canvas { context, size in
            guard dotCount > 0 else { return }
            let step = size.width / CGFloat(dotCount)
            let amount = min(1, max(0, fraction)) * Double(dotCount)
            for j in 0..<dotCount {
                let weight = min(1, max(0, amount - Double(j)))
                let x = step * (CGFloat(j) + 0.5)
                let d = weight > 0 ? activeDiameter * sqrt(weight) : emptyDiameter
                context.fill(Path(ellipseIn: pilaCircle(x, size.height / 2, d)),
                             with: .color(weight > 0 ? colors.dotScaleActive : colors.dotScaleEmpty))
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Token matrix

enum PilaTokenMatrixHoverTarget: Equatable {
    case row(Int)
    case column(Int)
    case cell(row: Int, col: Int)
}

private struct PilaMatrixMetrics {
    let width: CGFloat
    let count: Int
    let rowHeight: CGFloat = 28
    let header: CGFloat = 20
    let footer: CGFloat = 32
    var labelWidth: CGFloat { width * 0.25 }
    var totalWidth: CGFloat { width * 0.14 }
    var pitch: CGFloat { (width - labelWidth - totalWidth) / 4 }
    var height: CGFloat { rowHeight * CGFloat(count) }
    var maxRadius: CGFloat { min(rowHeight, pitch) * 0.41 }

    func hit(_ point: CGPoint) -> PilaTokenMatrixHoverTarget? {
        guard width > 0, CGRect(x: 0, y: 0, width: width, height: header + height + footer).contains(point) else { return nil }
        let inRows = point.y >= header && point.y < header + height
        let row = Int((point.y - header) / rowHeight)
        guard point.x >= labelWidth, point.x < width - totalWidth else { return inRows ? .row(row) : nil }
        let col = min(3, Int((point.x - labelWidth) / pitch))
        return inRows ? .cell(row: row, col: col) : .column(col)
    }

    func highlight(_ target: PilaTokenMatrixHoverTarget) -> CGRect {
        switch target {
        case .row(let row):
            return CGRect(x: 0, y: header + CGFloat(row) * rowHeight, width: width, height: rowHeight)
        case .column(let col):
            return CGRect(x: labelWidth + CGFloat(col) * pitch, y: 0, width: pitch, height: header + height + footer)
        case .cell(let row, let col):
            return CGRect(x: labelWidth + CGFloat(col) * pitch, y: header + CGFloat(row) * rowHeight,
                          width: pitch, height: rowHeight)
        }
    }
}
