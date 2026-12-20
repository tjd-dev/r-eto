//
//  ClearNavigationHeader.swift
//  Fork - a navigation bar with no plate and no liquid-glass blur, for the
//  screens whose header is the floating glass pill (the chat, EtoHeaderPage,
//  DreamingSheet). Upstream's NavBarStyleModifier applies it on iOS 26 on
//  one tagged line ([fork-eto-header]); a Mac keeps upstream's opaque bar.
//

import SwiftUI

/// The bar behind the floating header stays clear. No solid plate, and no
/// liquid-glass blur.
struct ClearNavigationHeader: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        } else {
            content
                .toolbarBackground(.hidden, for: .navigationBar)
        }
    }
}
