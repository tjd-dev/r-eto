//
//  EtoSprite.swift
//  Fork - the Loading Sprite, live: the one mark that says Eto is working.
//
//  An orange sun with three satellites on tilted orbits, tethered to the sun
//  by its gooey layer (EtoSpriteGeometry). `active` runs it; when it goes
//  false each body cruises on at running speed and brakes onto the still
//  frame (EtoSpriteClock), never snapping. Only Reduce Motion stills it
//  outright. The sprite has no ink, so it looks the same light and dark;
//  its layers multiply onto each other inside the sprite's own layer, never
//  onto the background, so it needs no style for a dark button.
//
//  Decorative to VoiceOver: whoever shows it says "Working" in words.
//

import SwiftUI

struct EtoSprite: View {
    let side: CGFloat
    let active: Bool
    /// Multiplies every duration (bigger is slower).
    let speed: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock: EtoSpriteClock
    /// Bumped when a stop lands, so the timeline pauses.
    @State private var wake = 0

    init(_ size: EtoSpriteSize, active: Bool, speed: Double = 1) {
        self.init(side: size.points, active: active, speed: speed)
    }

    init(side: CGFloat, active: Bool, speed: Double = 1) {
        self.side = side
        self.active = active
        self.speed = speed
        _clock = State(initialValue: EtoSpriteClock(speed: speed))
    }

    @Environment(\.etoSpriteFrameProbe) private var probe

    var body: some View {
        let _ = wake
        let moving = !reduceMotion && clock.isAnimating(at: Date())
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !moving)) { timeline in
            let pose = reduceMotion ? EtoSpriteGeometry.stillPose : clock.pose(at: timeline.date)
            let _ = probe?(timeline.date, pose)
            EtoSpriteCanvas(pose: pose)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
        .onAppear { sync() }
        .onChange(of: active) { _, _ in sync() }
        .onChange(of: reduceMotion) { _, _ in sync() }
        .onChange(of: speed) { _, newSpeed in clock.setSpeed(newSpeed, at: Date()) }
        .task(id: clock.restsAt) {
            guard clock.restsAt != nil else { return }
            // Sleep until the last body lands, as many times as that takes:
            // a wake a hair early must not leave the timeline at 30 fps.
            while let rest = clock.restsAt {
                let left = rest.timeIntervalSinceNow
                if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000) + 1_000_000) }
                guard !Task.isCancelled else { return }
                clock.advance(to: Date())
            }
            wake &+= 1
        }
    }

    private func sync() {
        let now = Date()
        if reduceMotion {
            clock = EtoSpriteClock(speed: speed)
        } else if active {
            clock.activate(at: now)
        } else {
            clock.deactivate(at: now)
        }
    }
}

extension EnvironmentValues {
    /// Called with every frame the sprite's timeline draws, and its pose.
    /// Nil in the app; EtoIdentityAppTests counts frames with it to prove
    /// the timeline pauses once the sprite rests.
    @Entry var etoSpriteFrameProbe: (@Sendable (Date, EtoSpritePose) -> Void)? = nil
}

/// One frame of the sprite, fitted into a square.
struct EtoSpriteCanvas: View {
    var pose: EtoSpritePose = EtoSpriteGeometry.stillPose

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let box = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let transform = EtoMarkComposition.fitTransform(from: EtoSpriteGeometry.box, into: box)
            let edge = EtoSpriteGeometry.edgeAlpha
            context.drawLayer { sprite in
                for layer in EtoSpriteGeometry.layers(pose) {
                    let rects = layer.circles.map { $0.frame.applying(transform) }
                    EtoGoo.draw(rects, sigma: layer.sigma * transform.a, edgeAlpha: edge, gooey: layer.gooey,
                                color: EtoPalette.rgb(layer.paint, .light).color, blend: .multiply, in: sprite)
                }
            }
        }
    }
}
