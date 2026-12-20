//
//  EtoMark.swift
//  Fork - the Eto mark, live: the blob compositions drawn as metaballs.
//
//  `EtoMark(.welcome, motion: .drifting(speed: 2.75))` is the welcome hero;
//  `.still` is the same picture at rest. The mark reads Reduce Motion (still
//  frame, no settle) and the colour scheme (ink turns graphite #626270 in
//  dark) itself, lays out by the frame it is given at its art's aspect, and
//  is decorative to VoiceOver. It is never drawn at 64 pt or below: small
//  places show EtoSprite instead.
//
//  Each field is drawn the way the canvas's SVG filter does it: the circles
//  into a layer, a Gaussian blur, then a threshold at the blurred alpha
//  where the SVG's alpha row crosses one half, tinted. GraphicsContext
//  applies the most recently added filter first, so the threshold is added
//  before the blur; EtoIdentityAppTests proves the order with pixels in the
//  notches between circles.
//
//  Fields paint plain source-over, bottom to top in EtoMarkGeometry's order
//  (ink, Butter, Lagoon, Ultramarine, Flight Orange), as Welcome A and the
//  Icon board do: each field covers the ones below it. Only the Loading
//  Sprite (and the B-E welcome boards, which the app does not draw)
//  multiplies its layers.
//

import SwiftUI

/// The goo, as GraphicsContext draws it. Shared by EtoMark and EtoSprite.
enum EtoGoo {
    /// SwiftUI's `Filter.blur(radius:)` for one point of SVG Gaussian sigma
    /// (`feGaussianBlur stdDeviation`). Measured by EtoIdentityAppTests
    /// (testBlurRadiusMatchesSVGSigma) from the edge profile of a blurred
    /// half-plane: from about 5 device pixels up a radius r blurs with sigma
    /// 0.925 r (1.08 radius per sigma, the same at 1x, 2x and 3x and for
    /// radii up to 20, iOS 27.2), its kernel cut off near 2.3 sigma. With it
    /// the live mark and sprite match EtoMarkRaster to under 1% of their
    /// area (testTheLiveMarkMatchesTheRaster, testTheLiveSpriteMatchesTheRaster).
    static let blurRadiusPerSigma: CGFloat = 1.08

    /// Below about 5 device pixels of radius the kernel is quantised: sigma
    /// moves in steps as the pixel radius grows, so radius per sigma wanders
    /// between about 1.01 and 1.11 (iOS 27.2, 1x to 3x) and no constant gets
    /// closer than the steps, about 6%. The sprite's tether is that small in
    /// the pill, the rows and the busy button (sigma 0.7 to 1.12 pt); 1.04,
    /// the middle of the band, keeps it within 7% (1.08 missed by up to 7%
    /// too, always wide), and the live sprite's silhouette at 20 and 32 pt
    /// @3x matches the raster's to under 0.5% of its area.
    static let smallBlurRadiusPerSigma: CGFloat = 1.04
    /// Sigmas under this many points use `smallBlurRadiusPerSigma`.
    static let smallSigma: CGFloat = 1.6

    /// The `Filter.blur(radius:)` that blurs with SVG sigma `sigma` points.
    static func blurRadius(forSigma sigma: CGFloat) -> CGFloat {
        sigma * (sigma < smallSigma ? smallBlurRadiusPerSigma : blurRadiusPerSigma)
    }

    /// Draws one field. `rects` are circle frames and `sigma` the blur, both
    /// in the context's points. A crisp field (`gooey == false`) is filled
    /// as it is. `blend` is how the field meets the ones below: `.normal`
    /// (source-over) for the mark, `.multiply` for the sprite.
    static func draw(_ rects: [CGRect], sigma: CGFloat, edgeAlpha: Double, gooey: Bool,
                     color: Color, blend: GraphicsContext.BlendMode, in context: GraphicsContext) {
        var field = context
        field.blendMode = blend
        let path = Path { p in
            for rect in rects { p.addEllipse(in: rect) }
        }
        guard gooey, sigma > 0 else {
            field.fill(path, with: .color(color))
            return
        }
        // Applied last-added first: blur, then the threshold.
        field.addFilter(.alphaThreshold(min: edgeAlpha, color: color))
        field.addFilter(.blur(radius: blurRadius(forSigma: sigma)))
        field.drawLayer { layer in
            layer.fill(path, with: .color(.black))
        }
    }
}

struct EtoMark: View {
    enum Motion: Equatable, Sendable {
        case still
        /// `speed` multiplies the canvas's drift durations (bigger is
        /// slower); the welcome runs at 2.75.
        case drifting(speed: Double = 2.75)
    }

    let composition: EtoMarkComposition
    let motion: Motion

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var clock = EtoMarkClock()
    /// Bumped when a settle ends, so the timeline pauses.
    @State private var wake = 0

    init(_ composition: EtoMarkComposition, motion: Motion = .still) {
        self.composition = composition
        self.motion = motion
    }

    private var wantsMotion: Bool {
        if case .drifting = motion { return !reduceMotion }
        return false
    }

    private var speed: Double {
        if case let .drifting(speed) = motion { return speed }
        return 2.75
    }

    var body: some View {
        let _ = wake
        let shown = reduceMotion ? EtoMarkClock() : clock
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shown.isAnimating(at: Date()))) { timeline in
            EtoMarkCanvas(composition: composition, clock: shown, date: timeline.date,
                          speed: speed, scheme: colorScheme)
        }
        .aspectRatio(composition.paddedArtRect.size, contentMode: .fit)
        .accessibilityHidden(true)
        .onAppear { sync() }
        .onChange(of: motion) { _, _ in sync() }
        .onChange(of: reduceMotion) { _, _ in sync() }
        .task(id: clock.deactivatedAt) {
            guard let off = clock.deactivatedAt else { return }
            let left = off.addingTimeInterval(clock.settle).timeIntervalSinceNow
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            guard !Task.isCancelled else { return }
            wake &+= 1
        }
    }

    private func sync() {
        let now = Date()
        if reduceMotion {
            clock = EtoMarkClock()
        } else if wantsMotion {
            clock.activate(at: now)
        } else {
            clock.deactivate(at: now)
        }
    }
}

/// One frame of the mark.
struct EtoMarkCanvas: View {
    let composition: EtoMarkComposition
    var clock = EtoMarkClock()
    var date = Date(timeIntervalSinceReferenceDate: 0)
    var speed: Double = 2.75
    let scheme: ColorScheme

    var body: some View {
        Canvas { context, size in
            let box = CGRect(origin: .zero, size: size)
            let transform = EtoMarkComposition.fitTransform(from: composition.paddedArtRect, into: box)
            let frames = composition.circleFrames(at: date, clock: clock, speed: speed, gain: 1,
                                                  transform: transform)
            let edge = composition.edgeAlpha
            // Source-over in paint order, as the board paints its SVGs.
            for (group, rects) in zip(composition.groups, frames) {
                EtoGoo.draw(rects, sigma: group.sigma * transform.a, edgeAlpha: edge, gooey: group.gooey,
                            color: EtoPalette.color(group.paint, scheme), blend: .normal, in: context)
            }
        }
    }
}
