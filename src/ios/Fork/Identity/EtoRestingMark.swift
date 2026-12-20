//
//  EtoRestingMark.swift
//  Fork - Eto's resting face, drawn from EtoRestingMarkGeometry: four flat
//  cut-paper shapes, filled in the palette's colours for the current scheme.
//

import SwiftUI

struct EtoRestingMark: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            func place(_ p: CGPoint) -> CGPoint {
                CGPoint(x: origin.x + p.x * side, y: origin.y + p.y * side)
            }
            for shape in EtoRestingMarkGeometry.shapes {
                guard let first = shape.points.first else { continue }
                var path = Path()
                path.move(to: place(first))
                for curve in shape.cubics() {
                    path.addCurve(to: place(curve.to), control1: place(curve.c1), control2: place(curve.c2))
                }
                path.closeSubpath()
                context.fill(path, with: .color(EtoPalette.color(shape.paint, scheme)))
            }
        }
        .accessibilityHidden(true)
    }
}
