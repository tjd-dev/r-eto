//
//  EtoLoadingViews.swift
//  Fork - where the Loading Sprite stands in for upstream's three dots and
//  the old eyes.
//
//  - EtoGettingReadyCover: the cold-start cover (AIChatView+Banners.swift,
//    `[fork-firstrun]`): the 56 pt sprite above "Getting ready…".
//  - EtoLoadingCard: entering a chat whose messages have not loaded yet
//    (AIChatView.swift, `[fork-loading]`): the 24 pt sprite in the old 24 pt
//    frame, read as "Loading…"; the call site keeps upstream's fade.
//  - EtoSpriteTile: the Eto page's bot card: the 56 pt sprite on the
//    icon's plate, a 64 pt tile with the icon's continuous corner.
//

import SwiftUI

/// The kernel boot cover. Fades in and out like upstream's.
struct EtoGettingReadyCover: View {
    var body: some View {
        ZStack {
            ChatColors.background
                .ignoresSafeArea()
            VStack(spacing: 16) {
                EtoSprite(.sheet, active: true)
                Text(AppLocalized("Getting ready…"))
                    .font(.subheadline)
                    .foregroundStyle(ChatColors.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
        }
        .transition(.opacity)
    }
}

/// Shown while entering a chat whose messages have not loaded yet.
/// VoiceOver reads upstream's "Loading…" (the sprite itself is hidden).
struct EtoLoadingCard: View {
    var body: some View {
        EtoSprite(.inline, active: true)
            .frame(height: 24)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AppLocalized("Loading…"))
    }
}

/// The sprite on the icon's plate, like an app tile in Settings.
struct EtoSpriteTile: View {
    var active: Bool
    @ScaledMetric(relativeTo: .title) private var side: CGFloat = 64
    @Environment(\.colorScheme) private var colorScheme

    /// The icon's corner: 230 of its 1024 units.
    static let cornerFraction: CGFloat = 230.0 / 1024.0
    /// The sprite fills 56 of the tile's 64 points.
    static let spriteFraction: CGFloat = 56.0 / 64.0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side * Self.cornerFraction, style: .continuous)
        shape
            .fill(EtoPalette.plateGradient(colorScheme))
            // A hairline, as Settings draws round its app tiles, so the light
            // plate still reads on a white card.
            .overlay { shape.strokeBorder(Color(uiColor: .separator).opacity(0.6), lineWidth: 0.5) }
            .overlay {
                EtoSprite(side: side * Self.spriteFraction, active: active)
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}
