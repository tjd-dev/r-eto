//
//  EtoMark+Render.swift
//  Fork - the live marks rendered off screen with ImageRenderer.
//
//  For the app tests (the live Canvas against EtoMarkRaster, and the filter
//  order) and for anything that wants a still image of the mark or the
//  sprite drawn by the same code the screen uses.
//

import SwiftUI

extension EtoMark {
    /// The still mark, `width` points wide at its art's aspect, rendered at
    /// `scale` pixels per point in `scheme`.
    @MainActor
    static func image(_ composition: EtoMarkComposition, width: CGFloat, height: CGFloat? = nil,
                      scale: CGFloat = 1, scheme: ColorScheme = .light) -> CGImage? {
        let art = composition.paddedArtRect
        let height = height ?? width * art.height / art.width
        let renderer = ImageRenderer(content:
            EtoMarkCanvas(composition: composition, scheme: scheme)
                .frame(width: width, height: height)
                .environment(\.colorScheme, scheme)
        )
        renderer.scale = scale
        return renderer.cgImage
    }
}

extension EtoSprite {
    /// The sprite at `pose` (the still frame by default), `side` points
    /// square, rendered at `scale` pixels per point.
    @MainActor
    static func image(_ pose: EtoSpritePose = EtoSpriteGeometry.stillPose, side: CGFloat,
                      scale: CGFloat = 1) -> CGImage? {
        let renderer = ImageRenderer(content: EtoSpriteCanvas(pose: pose).frame(width: side, height: side))
        renderer.scale = scale
        return renderer.cgImage
    }
}
