import AppKit
import QuartzCore
import SwiftUI

/// A uniform-width band inside a rounded rect with continuous corners.
///
/// A `CALayer`'s border is drawn inside its own frame, and reducing `cornerRadius` by the inset gives a parallel offset
/// for a circular arc but not for macOS' continuous corner: around 45 degrees the line comes out thinner than on the
/// straight edges. This walks the very `Path(roundedRect:style: .continuous)` curve the outer clip uses and offsets
/// each point by its analytic normal, so both edges of the band stay `inset` and `inset + width` from the outer shape.
enum ContinuousRim {
    /// Extra width given to the band's inner edge through a continuous corner, most at 45 degrees and fading to zero
    /// where the curve meets the straight edges, so the line looks even all the way around (#3254).
    private static let cornerBulge: CGFloat = 0.2

    private static func bezier(_ p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ p1: CGPoint, _ t: CGFloat) -> (CGPoint, CGPoint) {
        let u = 1 - t
        let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
        let pt = CGPoint(x: w0 * p0.x + w1 * c1.x + w2 * c2.x + w3 * p1.x,
                         y: w0 * p0.y + w1 * c1.y + w2 * c2.y + w3 * p1.y)
        let d0 = 3 * u * u, d1 = 6 * u * t, d2 = 3 * t * t
        let d = CGPoint(x: d0 * (c1.x - p0.x) + d1 * (c2.x - c1.x) + d2 * (p1.x - c2.x),
                        y: d0 * (c1.y - p0.y) + d1 * (c2.y - c1.y) + d2 * (p1.y - c2.y))
        return (pt, d)
    }

    /// The two closed boundaries of a band `inset` to `inset + width` inside `rect`, as an even-odd path. `bulge`
    /// widens only the inner edge through the corner, peaking at 45 degrees and fading to zero on the straight edges.
    static func band(in rect: CGRect, radius: CGFloat, inset: CGFloat, width: CGFloat,
                     bulge: CGFloat = cornerBulge) -> CGPath {
        var ring: [(CGPoint, CGPoint)] = []
        var current = CGPoint.zero
        Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath.applyWithBlock { el in
            let e = el.pointee, p = e.points
            switch e.type {
            case .moveToPoint:
                current = p.pointee
            case .addLineToPoint:
                let end = (p + 1).pointee
                let d = CGPoint(x: end.x - current.x, y: end.y - current.y)
                ring.append((current, d))
                ring.append((end, d))
                current = end
            case .addCurveToPoint:
                let c1 = p.pointee, c2 = (p + 1).pointee, end = (p + 2).pointee
                let steps = 32
                for i in 1...steps {
                    let (pt, d) = bezier(current, c1, c2, end, CGFloat(i) / CGFloat(steps))
                    // The system's corner curve starts some segments with a zero-length handle (reparameterisation).
                    if hypot(d.x, d.y) > 1e-3 { ring.append((pt, d)) }
                }
                current = end
            default: break
            }
        }
        // SwiftUI's rounded rect walks clockwise in y-down coordinates, so (-dy, dx) is always the inward normal.
        // `angle = atan2(|dy|, |dx|)` is 0 on a horizontal edge and pi/2 on a vertical one, so sin(2 * angle) peaks
        // at 45 degrees through the corner and is zero on both straight edges.
        func offset(inner: Bool) -> CGPath {
            let path = CGMutablePath()
            for (i, entry) in ring.enumerated() {
                let len = hypot(entry.1.x, entry.1.y)
                let extra = inner ? bulge * sin(2 * atan2(abs(entry.1.y), abs(entry.1.x))) : 0
                let d = inset + (inner ? width : 0) + extra
                let at = CGPoint(x: entry.0.x - entry.1.y / len * d, y: entry.0.y + entry.1.x / len * d)
                if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
            }
            path.closeSubpath()
            return path
        }
        let p = CGMutablePath()
        p.addPath(offset(inner: false))
        p.addPath(offset(inner: true))
        return p
    }
}
