import AppKit
import CoreGraphics
import SwiftUI

/// Concept 2A. Preserve the entire SVG canvas, including the optical margins.
enum KeelLogo {
    static let viewBoxSize: CGFloat = 100
    static let fulcrumYRatio: CGFloat = 0.47
    static let armsBottomYRatio: CGFloat = 0.82
    static let spinePoints: [(CGFloat, CGFloat)] = [
        (13,12), (28,12), (28,30), (35.5,40), (35.5,54),
        (28,64), (28,93), (18,93), (10,73), (10,16)
    ]
    static let armsPoints: [(CGFloat, CGFloat)] = [
        (45,40), (66,12), (91,12), (70,40), (70,54), (91,82), (66,82), (45,54)
    ]

    private static func polygon(_ points: [(CGFloat, CGFloat)], in rect: CGRect, flipY: Bool) -> [CGPoint] {
        guard !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.width > 0, rect.size.height > 0,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.maxX > rect.minX, rect.maxY > rect.minY else { return [] }
        let side = min(rect.width, rect.height)
        let x = rect.midX - side / 2, y = rect.midY - side / 2
        guard x.isFinite, y.isFinite, (x + side).isFinite, (y + side).isFinite,
              x + side > x, y + side > y, side / 2 > 0 else { return [] }
        let scale = side / viewBoxSize
        return points.map { u, v in
            CGPoint(x: x + scale * u,
                    y: y + scale * (flipY ? viewBoxSize - v : v))
        }
    }

    private static func path(_ polygons: [[(CGFloat, CGFloat)]], in rect: CGRect, flipY: Bool) -> CGPath {
        let result = CGMutablePath()
        for points in polygons {
            let vertices = polygon(points, in: rect, flipY: flipY)
            guard !vertices.isEmpty else { continue }
            result.addLines(between: vertices)
            result.closeSubpath()
        }
        return result
    }

    static func cgPath(in rect: CGRect, flippedForCoreAnimation: Bool = false) -> CGPath {
        path([spinePoints, armsPoints], in: rect, flipY: flippedForCoreAnimation)
    }

    static func spineCGPath(in rect: CGRect, flippedForCoreAnimation: Bool = false) -> CGPath {
        path([spinePoints], in: rect, flipY: flippedForCoreAnimation)
    }

    static func armsCGPath(in rect: CGRect, flippedForCoreAnimation: Bool = false) -> CGPath {
        path([armsPoints], in: rect, flipY: flippedForCoreAnimation)
    }

    static func nsBezierPath(in rect: NSRect) -> NSBezierPath {
        let result = NSBezierPath()
        for points in [spinePoints, armsPoints] {
            let vertices = polygon(points, in: rect, flipY: true)
            guard let first = vertices.first else { continue }
            result.move(to: first)
            for vertex in vertices.dropFirst() { result.line(to: vertex) }
            result.close()
        }
        return result
    }

    static func swiftUIPath(in rect: CGRect) -> SwiftUI.Path { SwiftUI.Path(cgPath(in: rect)) }

    static func draw(in context: CGContext, rect: CGRect, color: CGColor, flippedForCoreAnimation: Bool = false) {
        let previous = context.path
        context.saveGState()
        context.beginPath()
        context.addPath(cgPath(in: rect, flippedForCoreAnimation: flippedForCoreAnimation))
        context.setFillColor(color)
        context.fillPath()
        context.restoreGState()
        if let previous { context.addPath(previous) }
    }

    static func draw(in context: inout GraphicsContext, rect: CGRect, color: Color) {
        context.fill(swiftUIPath(in: rect), with: .color(color))
    }
}

struct KeelLogoShape: Shape {
    func path(in rect: CGRect) -> SwiftUI.Path { KeelLogo.swiftUIPath(in: rect) }
}

struct KeelLogoMark: View {
    var size: CGFloat = 14
    var color: Color = .primary

    var body: some View { KeelLogoShape().fill(color).frame(width: size, height: size) }
}
