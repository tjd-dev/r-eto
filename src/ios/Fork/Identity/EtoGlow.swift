import SwiftUI

/// The two colours Eto glows in, which follow the time of day. Shared by the
/// thread greeting and the full-screen backdrop so they always agree.
enum EtoGlow {
    static func paints(at date: Date) -> (leading: EtoPaint, trailing: EtoPaint) {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: (.butter, .flightOrange)
        case 12..<18: (.lagoon, .ultramarine)
        default: (.ultramarine, .flightOrange)
        }
    }

    /// The marks' blue spreads out to lavender, so light uses the accent's.
    static func color(_ paint: EtoPaint) -> Color {
        paint == .ultramarine ? EtoPalette.accentWashColor : EtoPalette.color(paint)
    }
}

/// The greeting's light, filling a screen over plain white, or true black in
/// dark mode.
struct EtoGlowBackdrop: View {
    enum Place {
        /// Lights near the top and bottom edges, clear of the text between.
        case page
        /// Fainter, and only from the top: the composer fades to the solid
        /// page colour, which would cut off a light at the bottom.
        case chat
    }

    var place = Place.page
    /// False holds the light still, behind text someone is reading.
    var drifts = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let moving = drifts && !reduceMotion
        ZStack {
            Color(uiColor: .systemBackground)
            if !opaque {
                // Fade between the two so the light never jumps when it stops.
                light(moving: moving).id(moving).transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 1.2), value: moving)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func light(moving: Bool) -> some View {
        GeometryReader { proxy in
            let reach = max(proxy.size.width, proxy.size.height) * 0.52
            TimelineView(.animation(minimumInterval: 1 / 24, paused: !moving || scene != .active)) { tick in
                let phase = moving ? tick.date.timeIntervalSinceReferenceDate * 0.45 : 0
                let paints = EtoGlow.paints(at: tick.date)
                // Tints read stronger on white than on black.
                let strength = place == .page ? 1 : (scheme == .dark ? 0.5 : 0.3)
                let trailingY = place == .page ? 0.98 : 0.34
                ZStack {
                    RadialGradient(colors: [EtoGlow.color(paints.leading).opacity(0.38 * strength), .clear],
                                   center: UnitPoint(x: 0.22 + 0.20 * sin(phase), y: 0.02 + 0.06 * cos(phase)),
                                   startRadius: 0, endRadius: reach * (1 + 0.10 * cos(phase)))
                    RadialGradient(colors: [EtoGlow.color(paints.trailing).opacity(0.28 * strength), .clear],
                                   center: UnitPoint(x: 0.80 + 0.18 * cos(phase), y: trailingY - 0.06 * sin(phase)),
                                   startRadius: 0, endRadius: reach * (1 + 0.10 * sin(phase)))
                }
            }
            .mask {
                if place == .page {
                    Color.black
                } else {
                    LinearGradient(stops: [.init(color: .black, location: 0.35), .init(color: .clear, location: 0.85)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }
}

/// Fades scrolling text out before it reaches the clock. It repaints the top of
/// the chat's own backdrop over the text, so no edge or plate shows.
struct EtoClockFade: View {
    /// Banners pinned below the header, which the safe area also counts.
    var bannersHeight: CGFloat = 0

    var body: some View {
        GeometryReader { safe in
            let top = safe.safeAreaInsets.top - bannersHeight
            // Clear by the bottom of the header buttons, whether or not a
            // navigation bar already counts them in the safe area.
            let height = max(top, min(top, 62) + 44)
            if top > 0 {
                GeometryReader { full in
                    EtoGlowBackdrop(place: .chat, drifts: false)
                        .frame(width: full.size.width, height: full.size.height)
                        .frame(height: height, alignment: .top)
                        .clipped()
                        .mask {
                            LinearGradient(stops: [.init(color: .black, location: 0.40),
                                                   .init(color: .black.opacity(0.75), location: 0.58),
                                                   .init(color: .black.opacity(0.25), location: 0.80),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                }
                .ignoresSafeArea()
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
