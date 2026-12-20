//
//  EtoRestingMarkGeometry.swift
//  Fork - Eto's resting face: the owner's cut-paper arrangement (2026-11-09)
//  of the sprite's four bodies, a Lagoon blob, the Flight Orange sun, a
//  Butter blob and the Ultramarine dot. It sits in the chat header's glass
//  circle while Eto is idle; while he works the Loading Sprite runs there.
//
//  Traced from the owner's image (kept under build/eto-resting/): each colour
//  masked, outlined by marching squares and simplified. Points are in a unit
//  square centred on the four shapes; the view joins them with a closed
//  Catmull-Rom curve, so the edges stay smooth at any size.
//

import CoreGraphics
import Foundation

struct EtoRestingShape: Equatable, Sendable {
    var paint: EtoPaint
    /// The outline's points in the unit square, clockwise on screen.
    var points: [CGPoint]

    init(paint: EtoPaint, points: [(Double, Double)]) {
        self.paint = paint
        self.points = points.map { CGPoint(x: $0.0, y: $0.1) }
    }

    /// One cubic per point: from points[i] to points[i + 1] (wrapping), with
    /// Catmull-Rom control points.
    func cubics() -> [(to: CGPoint, c1: CGPoint, c2: CGPoint)] {
        let n = points.count
        guard n > 2 else { return [] }
        return (0..<n).map { i in
            let p0 = points[(i - 1 + n) % n], p1 = points[i]
            let p2 = points[(i + 1) % n], p3 = points[(i + 2) % n]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            return (p2, c1, c2)
        }
    }
}

enum EtoRestingMarkGeometry {
    /// Paint order; the shapes do not overlap.
    static let shapes: [EtoRestingShape] = [
        EtoRestingShape(paint: .lagoon, points: [
            (0.0964, 0.3604), (0.0763, 0.3599), (0.0492, 0.3514), (0.0271, 0.3356), (0.0151, 0.3215),
            (0.0029, 0.2955), (0.0000, 0.2814), (0.0002, 0.2625), (0.0092, 0.2272), (0.0398, 0.1706),
            (0.0674, 0.1105), (0.0771, 0.0940), (0.0988, 0.0692), (0.1317, 0.0464), (0.1647, 0.0341),
            (0.1966, 0.0309), (0.2201, 0.0337), (0.2307, 0.0375), (0.2425, 0.0400), (0.2602, 0.0485),
            (0.2814, 0.0630), (0.2963, 0.0763), (0.3161, 0.1046), (0.3292, 0.1352), (0.3327, 0.1576),
            (0.3315, 0.1953), (0.3230, 0.2236), (0.3029, 0.2578), (0.2807, 0.2802), (0.2602, 0.2951),
            (0.1742, 0.3315), (0.1270, 0.3545)
        ]),
        EtoRestingShape(paint: .flightOrange, points: [
            (0.2749, 0.4806), (0.3249, 0.4358), (0.3394, 0.4170), (0.3512, 0.3934), (0.3636, 0.3439),
            (0.3756, 0.3097), (0.3848, 0.2932), (0.4005, 0.2744), (0.4158, 0.2629), (0.4394, 0.2510),
            (0.4665, 0.2453), (0.4854, 0.2448), (0.5254, 0.2507), (0.6362, 0.2835), (0.6799, 0.3036),
            (0.7211, 0.3331), (0.7459, 0.3580), (0.7610, 0.3781), (0.7814, 0.4181), (0.7907, 0.4606),
            (0.7901, 0.5065), (0.7818, 0.5490), (0.7663, 0.5879), (0.7399, 0.6291), (0.7175, 0.6527),
            (0.6857, 0.6768), (0.6504, 0.6948), (0.6080, 0.7064), (0.5643, 0.7095), (0.5360, 0.7068),
            (0.4995, 0.6982), (0.4076, 0.6632), (0.3168, 0.6484), (0.2932, 0.6389), (0.2779, 0.6298),
            (0.2647, 0.6173), (0.2516, 0.5997), (0.2432, 0.5784), (0.2403, 0.5584), (0.2459, 0.5230),
            (0.2547, 0.5054)
        ]),
        EtoRestingShape(paint: .butter, points: [
            (0.1007, 0.9356), (0.0924, 0.9097), (0.0891, 0.8649), (0.0804, 0.8166), (0.0774, 0.7682),
            (0.0717, 0.7305), (0.0717, 0.7058), (0.0751, 0.6916), (0.0811, 0.6798), (0.0936, 0.6657),
            (0.1176, 0.6545), (0.1412, 0.6545), (0.1518, 0.6576), (0.1706, 0.6662), (0.2095, 0.6921),
            (0.2272, 0.7011), (0.2508, 0.7105), (0.2531, 0.7133), (0.3026, 0.7284), (0.3239, 0.7372),
            (0.3451, 0.7516), (0.3571, 0.7647), (0.3692, 0.7859), (0.3733, 0.8142), (0.3720, 0.8319),
            (0.3657, 0.8496), (0.3498, 0.8713), (0.3357, 0.8828), (0.3168, 0.8927), (0.2496, 0.9078),
            (0.2286, 0.9203), (0.1977, 0.9507), (0.1848, 0.9605), (0.1612, 0.9691), (0.1423, 0.9690),
            (0.1258, 0.9631), (0.1140, 0.9545)
        ]),
        EtoRestingShape(paint: .ultramarine, points: [
            (0.9038, 0.5765), (0.8802, 0.5657), (0.8586, 0.5431), (0.8501, 0.5230), (0.8473, 0.5077),
            (0.8499, 0.4818), (0.8626, 0.4559), (0.8708, 0.4463), (0.8885, 0.4340), (0.9050, 0.4272),
            (0.9215, 0.4248), (0.9427, 0.4270), (0.9688, 0.4394), (0.9793, 0.4482), (0.9914, 0.4641),
            (1.0000, 0.4853), (0.9999, 0.5195), (0.9852, 0.5494), (0.9746, 0.5605), (0.9592, 0.5713),
            (0.9427, 0.5772), (0.9298, 0.5789)
        ]),
    ]
}
