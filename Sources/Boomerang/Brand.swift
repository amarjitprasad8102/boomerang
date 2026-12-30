import AppKit
import SwiftUI

enum Brand {
    static let violet = Color(red: 0.08, green: 0.18, blue: 0.48)
    static let blue = Color(red: 1, green: 0.43, blue: 0.10)
    static let cyan = Color(red: 1, green: 0.76, blue: 0.25)
    static let gradient = LinearGradient(colors: [cyan, blue, violet], startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The same two-wing boomerang silhouette in the menu, assistant cursor and controls.
struct PointerShape: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x:r.minX+x*r.width,y:r.minY+y*r.height) }
        var s = Path()
        s.move(to:p(0.04,0.85))
        s.addCurve(to:p(0.42,0.15),control1:p(-0.04,0.74),control2:p(0.29,0.24))
        s.addQuadCurve(to:p(0.58,0.15),control:p(0.50,0.05))
        s.addCurve(to:p(0.96,0.85),control1:p(0.71,0.24),control2:p(1.04,0.74))
        s.addCurve(to:p(0.50,0.46),control1:p(0.87,1),control2:p(0.64,0.47))
        s.addCurve(to:p(0.04,0.85),control1:p(0.36,0.47),control2:p(0.13,1))
        s.closeSubpath()
        return s
    }
}
