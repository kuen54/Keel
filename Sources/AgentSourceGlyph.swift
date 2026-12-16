import AppKit
import CoreGraphics
import SwiftUI

/// Pure-vector brand glyph geometry for all supported coding-agent harnesses.
///
/// Design invariants:
/// - `.antigravity` delegates directly to `AGYLogo.cgPath(in:flippedForCoreAnimation:)`
///   (`normalizedBox`, not the full 113pt viewBox) with subtle optical inset parity so its
///   solid arch matches the visual ink weight of its open-geometry siblings.
/// - Codex and Claude Code use the Simple Icons OpenAI and Claude outlines.
/// - All glyphs emit clean solid compound paths whose winding is consistent across both
///   non-zero (`.winding`) and `.evenOdd` fill rules, in both top-down (`SwiftUI`, flipped
///   `NSView`) and bottom-up (`CGContext`, CoreAnimation) coordinate spaces.
enum AgentSourceGlyph {
    /// Optical inset fraction applied to `AGYLogo.normalizedBox` so the dense solid arch
    /// balances visually next to open-aperture `.codex` and radial `.claudeCode` glyphs
    /// (`AGYLogo.normalizedBox` already includes ~8% built-in vertical margin).
    private static let antigravityOpticalInsetRatio: CGFloat = 0.015

    /// Explicit fill rule for every glyph (non-zero winding; outer and hole subpaths carry
    /// opposite orientation so `.winding` and `.evenOdd` agree identically).
    static func fillRule(for source: AgentSource) -> CGPathFillRule {
        switch source {
        case .antigravity, .codex, .claudeCode:
            return .winding
        }
    }

    /// Validates `rect` (finite origin, positive finite size, finite non-collapsed center & bounds)
    /// and returns the largest centered square inside it, or `nil` for invalid/degenerate rects.
    private static func validatedSquare(in rect: CGRect) -> CGRect? {
        guard !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.width > 0, rect.size.height > 0,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.maxX > rect.minX, rect.maxY > rect.minY else {
            return nil
        }
        let side = min(rect.size.width, rect.size.height)
        let midX = rect.midX
        let midY = rect.midY
        let half = side * 0.5
        let x = midX - half
        let y = midY - half
        let maxX = x + side
        let maxY = y + side
        guard side.isFinite, side > 0,
              midX.isFinite, midY.isFinite,
              half.isFinite, half > 0,
              x.isFinite, y.isFinite,
              maxX.isFinite, maxY.isFinite,
              maxX > x, maxY > y else {
            return nil
        }
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// Unified `CGPath` fitted inside `rect` (centered square optical box).
    /// Pass `flippedForCoreAnimation: false` for SwiftUI / flipped `NSView` (`+y` down),
    /// and `flippedForCoreAnimation: true` for standard bottom-up `CGContext` / `CALayer` (`+y` up).
    /// Returns an empty path if `rect` has non-finite coordinates/dimensions or non-positive size.
    static func cgPath(
        for source: AgentSource,
        in rect: CGRect,
        flippedForCoreAnimation: Bool = false
    ) -> CGPath {
        guard let square = validatedSquare(in: rect) else { return CGMutablePath() }
        let side = square.width

        switch source {
        case .antigravity:
            let inset = side * antigravityOpticalInsetRatio
            let insetRect = square.insetBy(dx: inset, dy: inset)
            guard insetRect.origin.x.isFinite, insetRect.origin.y.isFinite,
                  insetRect.size.width.isFinite, insetRect.size.height.isFinite,
                  insetRect.size.width > 0, insetRect.size.height > 0 else {
                return CGMutablePath()
            }
            return AGYLogo.cgPath(
                in: insetRect,
                flippedForCoreAnimation: flippedForCoreAnimation
            )

        case .codex:
            return transformUnitPath(codexUnitPath, into: square, flippedForCoreAnimation: flippedForCoreAnimation)

        case .claudeCode:
            return transformUnitPath(claudeCodeUnitPath, into: square, flippedForCoreAnimation: flippedForCoreAnimation)
        }
    }

    /// Unified `SwiftUI.Path` fitted inside `rect` (`+y` down).
    static func swiftUIPath(for source: AgentSource, in rect: CGRect) -> SwiftUI.Path {
        SwiftUI.Path(cgPath(for: source, in: rect, flippedForCoreAnimation: false))
    }

    /// Draws the glyph directly into a CoreGraphics context (`CGContext`) while isolating
    /// and preserving any pre-existing caller path on `context`.
    static func draw(
        source: AgentSource,
        in context: CGContext,
        rect: CGRect,
        color: CGColor,
        flippedForCoreAnimation: Bool = false
    ) {
        let path = cgPath(for: source, in: rect, flippedForCoreAnimation: flippedForCoreAnimation)
        guard !path.isEmpty else { return }
        let savedPath = context.path
        context.saveGState()
        context.beginPath()
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath(using: fillRule(for: source))
        context.restoreGState()
        if let savedPath {
            context.addPath(savedPath)
        }
    }

    /// Draws the glyph directly into a SwiftUI `Canvas` `GraphicsContext`.
    static func draw(
        source: AgentSource,
        in context: inout GraphicsContext,
        rect: CGRect,
        color: Color
    ) {
        let path = swiftUIPath(for: source, in: rect)
        guard !path.isEmpty else { return }
        let eoFill = (fillRule(for: source) == .evenOdd)
        context.fill(path, with: .color(color), style: FillStyle(eoFill: eoFill, antialiased: true))
    }

    // MARK: - Unit-Space Transform Helper

    /// Maps unit-space `[-1, 1] × [-1, 1]` (`+y` up in math space) into `square`.
    /// When `flippedForCoreAnimation == false` (`+y` down for SwiftUI), y is negated so
    /// math `+y` (up) maps to screen top (`minY`); when `true` (bottom-up `CGContext`),
    /// math `+y` maps directly to `maxY`.
    private static func transformUnitPath(
        _ unitPath: CGPath,
        into square: CGRect,
        flippedForCoreAnimation: Bool
    ) -> CGPath {
        let half = square.width * 0.5
        guard half.isFinite, half > 0, square.midX.isFinite, square.midY.isFinite else {
            return CGMutablePath()
        }
        var transform = CGAffineTransform(translationX: square.midX, y: square.midY)
            .scaledBy(x: half, y: flippedForCoreAnimation ? half : -half)
        guard let transformed = unitPath.copy(using: &transform) else {
            return CGMutablePath()
        }
        return transformed
    }

    // MARK: - Cached Unit-Space Vector Geometry (`[-1, 1] × [-1, 1]`, `+y` up)

    // Simple Icons 24×24 SVG coordinates. Convert once, with 5% optical inset
    // and a vertical reflection for Core Animation's bottom-up coordinates.
    private static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: (x - 12) * (0.95 / 12), y: (12 - y) * (0.95 / 12))
    }

    /// OpenAI Blossom. Circular SVG arcs are preconverted to cubic segments
    /// spanning ≤60° with tangent handles of length 4r/3 · tan(Δθ/4).
    /// The outline winds opposite to the six petals and center aperture.
    private static let codexUnitPath: CGPath = {
        let path = CGMutablePath()
        func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: point(x, y)) }
        func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: point(x, y)) }
        func curve(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            path.addCurve(to: point(x, y), control1: point(x1, y1), control2: point(x2, y2))
        }

        move(22.282, 9.821)
        curve(22.822521, 8.186115, 22.634584, 6.3978, 21.766, 4.911)
        curve(21.127518, 3.800803, 20.153198, 2.921859, 18.983323, 2.400716)
        curve(17.813448, 1.879574, 16.508373, 1.743119, 15.256, 2.011)
        curve(13.808278, 0.400455, 11.611663, -0.315976, 9.492775, 0.13131)
        curve(7.373887, 0.578597, 5.654253, 2.121728, 4.981, 4.18)
        curve(3.293813, 4.527903, 1.837557, 5.584217, 0.983, 7.08)
        curve(0.338561, 8.188969, 0.06324, 9.474055, 0.19679, 10.749703)
        curve(0.330341, 12.025351, 0.865851, 13.225549, 1.726, 14.177)
        curve(1.180723, 15.811046, 1.366593, 17.600866, 2.236, 19.088)
        curve(2.874762, 20.19915, 3.849896, 21.078738, 5.020802, 21.59994)
        curve(6.191708, 22.121141, 7.497885, 22.257026, 8.751, 21.988)
        curve(9.895613, 23.274672, 11.537906, 24.007494, 13.26, 24)
        curve(14.543533, 24.000545, 15.794093, 23.593536, 16.831433, 22.837637)
        curve(17.868773, 22.081737, 18.639315, 21.015989, 19.032, 19.794)
        curve(20.718816, 19.445835, 22.174664, 18.389553, 23.029, 16.894)
        curve(23.665779, 15.786755, 23.936416, 14.506616, 23.802263, 13.236387)
        curve(23.668111, 11.966158, 23.136029, 10.770796, 22.282, 9.821)
        path.closeSubpath()

        move(13.26, 22.43)
        curve(12.209022, 22.431411, 11.191001, 22.063281, 10.384, 21.39)
        line(10.525, 21.309)
        line(15.304, 18.551)
        curve(15.544825, 18.408229, 15.693495, 18.149954, 15.696, 17.87)
        line(15.696, 11.133)
        line(17.716, 12.301)
        curve(17.736362, 12.311131, 17.750533, 12.330523, 17.754, 12.353)
        line(17.754, 17.936)
        curve(17.751358, 19.127071, 17.277037, 20.268603, 16.43482, 21.11082)
        curve(15.592603, 21.953037, 14.451071, 22.427358, 13.26, 22.43)
        path.closeSubpath()

        move(3.6, 18.304)
        curve(3.072499, 17.39361, 2.88305, 16.326321, 3.065, 15.29)
        line(3.207, 15.375)
        line(7.99, 18.134)
        curve(8.108236, 18.203453, 8.242874, 18.240072, 8.38, 18.240072)
        curve(8.517126, 18.240072, 8.651764, 18.203453, 8.77, 18.134)
        line(14.613, 14.765)
        line(14.613, 17.097)
        curve(14.612145, 17.121649, 14.599969, 17.144525, 14.58, 17.159)
        line(9.74, 19.95)
        curve(8.707199, 20.544575, 7.480721, 20.705192, 6.329644, 20.396614)
        curve(5.178567, 20.088035, 4.196896, 19.335462, 3.6, 18.304)
        path.closeSubpath()

        move(2.34, 7.896)
        curve(2.871973, 6.980448, 3.709766, 6.281815, 4.706, 5.923)
        line(4.706, 11.6)
        curve(4.704501, 11.737177, 4.739679, 11.872264, 4.807893, 11.991288)
        curve(4.876108, 12.110312, 4.974882, 12.20895, 5.094, 12.277)
        line(10.909, 15.631)
        line(8.889, 16.799)
        curve(8.86663, 16.810077, 8.84037, 16.810077, 8.818, 16.799)
        line(3.988, 14.013)
        curve(2.956737, 13.415681, 2.204245, 12.433988, 1.895353, 11.282954)
        curve(1.586462, 10.13192, 1.746351, 8.905381, 2.34, 7.872)
        path.closeSubpath()

        move(18.937, 11.751)
        line(13.104, 8.364)
        line(15.119, 7.2)
        curve(15.14137, 7.188923, 15.16763, 7.188923, 15.19, 7.2)
        line(20.02, 9.991)
        curve(21.010433, 10.561891, 21.746071, 11.488778, 22.077157, 12.58297)
        curve(22.408243, 13.677161, 22.309888, 14.856402, 21.802115, 15.880628)
        curve(21.294341, 16.904854, 20.415321, 17.69707, 19.344, 18.096)
        line(19.344, 12.418)
        curve(19.335479, 12.139442, 19.180819, 11.885981, 18.937, 11.751)
        path.closeSubpath()

        move(20.947, 8.728)
        line(20.806, 8.643)
        line(16.032, 5.861)
        curve(15.912832, 5.791609, 15.777399, 5.75505, 15.6395, 5.75505)
        curve(15.501601, 5.75505, 15.366168, 5.791609, 15.247, 5.861)
        line(9.409, 9.23)
        line(9.409, 6.897)
        curve(9.407341, 6.873226, 9.417891, 6.850241, 9.437, 6.836)
        line(14.267, 4.049)
        curve(15.259332, 3.477907, 16.432035, 3.306538, 17.546291, 3.569793)
        curve(18.660547, 3.833048, 19.632558, 4.511128, 20.264378, 5.465944)
        curve(20.896197, 6.42076, 21.140309, 7.580505, 20.947, 8.709)
        path.closeSubpath()

        move(8.307, 12.863)
        line(6.287, 11.699)
        curve(6.266428, 11.686659, 6.252479, 11.665737, 6.249, 11.642)
        line(6.249, 6.075)
        curve(6.251248, 4.930472, 6.689523, 3.829806, 7.474629, 2.997004)
        curve(8.259735, 2.164202, 9.332671, 1.661849, 10.475079, 1.592183)
        curve(11.617488, 1.522516, 12.743515, 1.89077, 13.624, 2.622)
        line(13.482, 2.702)
        line(8.704, 5.46)
        curve(8.462791, 5.602523, 8.313715, 5.860844, 8.311, 6.141)
        path.closeSubpath()

        move(9.404, 10.498)
        line(12.006, 8.998)
        line(14.613, 10.498)
        line(14.613, 13.497)
        line(12.016, 14.997)
        line(9.409, 13.497)
        path.closeSubpath()
        return path
    }()

    /// Claude's asymmetric starburst is a single contour with one curved shoulder.
    private static let claudeCodeUnitPath: CGPath = {
        let path = CGMutablePath()
        path.move(to: point(4.714, 15.956))
        for vertex in [
            point(9.432, 13.308), point(9.511, 13.078), point(9.431, 12.95), point(9.201, 12.95),
            point(8.411, 12.902), point(5.716, 12.829), point(3.379, 12.732), point(1.114, 12.61),
            point(0.544, 12.489), point(0.009, 11.785), point(0.064, 11.432), point(0.544, 11.111),
            point(1.229, 11.171), point(2.747, 11.275), point(5.024, 11.432), point(6.675, 11.53),
            point(9.122, 11.785), point(9.511, 11.785), point(9.565, 11.627), point(9.432, 11.53),
            point(9.329, 11.432), point(6.973, 9.836), point(4.423, 8.148), point(3.087, 7.176),
            point(2.365, 6.685), point(2, 6.223), point(1.842, 5.215), point(2.498, 4.493),
            point(3.378, 4.553), point(3.602, 4.614), point(4.495, 5.3), point(6.401, 6.776),
            point(8.891, 8.609), point(9.255, 8.913), point(9.401, 8.809), point(9.419, 8.737),
            point(9.255, 8.463), point(7.901, 6.017), point(6.456, 3.527), point(5.812, 2.495),
            point(5.642, 1.876),
        ] { path.addLine(to: vertex) }
        path.addCurve(to: point(5.539, 1.147), control1: point(5.577866, 1.638151), control2: point(5.543272, 1.393307))
        for vertex in [
            point(6.287, 0.133), point(6.7, 0), point(7.695, 0.134), point(8.115, 0.498),
            point(8.734, 1.913), point(9.735, 4.14), point(11.29, 7.17), point(11.745, 8.068),
            point(11.988, 8.9), point(12.078, 9.155), point(12.237, 9.155), point(12.237, 9.01),
            point(12.364, 7.304), point(12.601, 5.209), point(12.831, 2.514), point(12.911, 1.754),
            point(13.287, 0.844), point(14.034, 0.352), point(14.617, 0.632), point(15.097, 1.317),
            point(15.03, 1.761), point(14.744, 3.612), point(14.186, 6.515), point(13.821, 8.457),
            point(14.034, 8.457), point(14.277, 8.215), point(15.26, 6.909), point(16.912, 4.845),
            point(17.64, 4.025), point(18.49, 3.121), point(19.037, 2.69), point(20.069, 2.69),
            point(20.828, 3.819), point(20.488, 4.985), point(19.425, 6.332), point(18.545, 7.474),
            point(17.282, 9.174), point(16.492, 10.534), point(16.566, 10.644), point(16.754, 10.624),
            point(19.607, 10.018), point(21.149, 9.738), point(22.989, 9.423), point(23.821, 9.811),
            point(23.911, 10.206), point(23.584, 11.013), point(21.617, 11.499), point(19.31, 11.961),
            point(15.874, 12.774), point(15.831, 12.804), point(15.88, 12.865), point(17.428, 13.011),
            point(18.09, 13.047), point(19.71, 13.047), point(22.728, 13.272), point(23.518, 13.794),
            point(23.991, 14.432), point(23.911, 14.917), point(22.698, 15.537), point(21.058, 15.148),
            point(17.233, 14.238), point(15.923, 13.909), point(15.74, 13.909), point(15.74, 14.019),
            point(16.833, 15.087), point(18.836, 16.897), point(21.344, 19.227), point(21.471, 19.805),
            point(21.15, 20.26), point(20.81, 20.211), point(18.606, 18.554), point(17.756, 17.807),
            point(15.831, 16.187), point(15.704, 16.187), point(15.704, 16.357), point(16.147, 17.006),
            point(18.49, 20.527), point(18.612, 21.607), point(18.442, 21.96), point(17.835, 22.173),
            point(17.167, 22.051), point(15.795, 20.127), point(14.38, 17.959), point(13.239, 16.016),
            point(13.099, 16.096), point(12.425, 23.35), point(12.109, 23.72), point(11.381, 24),
            point(10.774, 23.539), point(10.452, 22.792), point(10.774, 21.316), point(11.162, 19.392),
            point(11.478, 17.862), point(11.763, 15.962), point(11.933, 15.33), point(11.921, 15.288),
            point(11.781, 15.306), point(10.349, 17.273), point(8.169, 20.218), point(6.445, 22.063),
            point(6.032, 22.227), point(5.316, 21.857), point(5.382, 21.195), point(5.783, 20.606),
            point(8.169, 17.57), point(9.608, 15.688), point(10.537, 14.602), point(10.531, 14.444),
            point(10.476, 14.444), point(4.138, 18.56), point(3.008, 18.706), point(2.523, 18.25),
            point(2.583, 17.504), point(2.814, 17.261),
        ] { path.addLine(to: vertex) }
        path.closeSubpath()
        return path
    }()
}

/// Reusable SwiftUI `Shape` backed by `AgentSourceGlyph`.
struct AgentSourceGlyphShape: Shape {
    let source: AgentSource

    func path(in rect: CGRect) -> SwiftUI.Path {
        AgentSourceGlyph.swiftUIPath(for: source, in: rect)
    }
}
