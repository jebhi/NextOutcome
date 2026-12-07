#if canImport(UIKit)
import CoreGraphics

/// Core Animation needs matching path commands. Normalize only the temporary
/// animation paths, preserving curves, corners and each discontinuity.
enum ChartStrokeTransition {
    private struct Cubic {
        let first: CGPoint
        let second: CGPoint
        let end: CGPoint
    }

    private struct Stroke {
        var start: CGPoint
        var curves: [Cubic] = []

        func append(to path: CGMutablePath, count: Int) {
            path.move(to: start)
            var cursor = start
            var consumed = 0
            for index in 1...count {
                let next = index * curves.count / count
                if next > consumed {
                    let curve = curves[consumed]
                    path.addCurve(to: curve.end, control1: curve.first, control2: curve.second)
                    cursor = curve.end
                    consumed = next
                } else {
                    path.addCurve(to: cursor, control1: cursor, control2: cursor)
                }
            }
        }
    }

    static func compatiblePaths(from: CGPath, to: CGPath) -> (CGPath, CGPath)? {
        let old = strokes(in: from), new = strokes(in: to)
        guard !old.isEmpty, old.count == new.count else { return nil }
        let first = CGMutablePath(), second = CGMutablePath()
        for (left, right) in zip(old, new) {
            let count = max(left.curves.count, right.curves.count)
            left.append(to: first, count: count)
            right.append(to: second, count: count)
        }
        return (first, second)
    }

    private static func strokes(in path: CGPath) -> [Stroke] {
        var result: [Stroke] = []
        var current = Stroke(start: .zero)
        var cursor = CGPoint.zero
        path.applyWithBlock { pointer in
            let element = pointer.pointee
            let p = element.points
            switch element.type {
            case .moveToPoint:
                // A cached body and its live head can meet at the same vertex.
                if !current.curves.isEmpty, hypot(cursor.x - p[0].x, cursor.y - p[0].y) < 0.01 { return }
                if !current.curves.isEmpty { result.append(current) }
                current = Stroke(start: p[0])
                cursor = p[0]
            case .addLineToPoint:
                current.curves.append(.init(first: cursor, second: p[0], end: p[0]))
                cursor = p[0]
            case .addQuadCurveToPoint:
                let end = p[1], control = p[0]
                func towardControl(_ point: CGPoint) -> CGPoint {
                    .init(x: point.x + (control.x - point.x) * 2 / 3,
                          y: point.y + (control.y - point.y) * 2 / 3)
                }
                current.curves.append(.init(first: towardControl(cursor), second: towardControl(end), end: end))
                cursor = end
            case .addCurveToPoint:
                current.curves.append(.init(first: p[0], second: p[1], end: p[2]))
                cursor = p[2]
            default:
                break
            }
        }
        if !current.curves.isEmpty { result.append(current) }
        return result
    }
}
#endif
