import SwiftUI

/// Keep both controls on the same baseline without measuring a growing draft.
enum EtoBottomBar {
    static let height: CGFloat = 48
    static let horizontalInset: CGFloat = 12
    static let verticalInset: CGFloat = 8
}

/// Report the actual rail adjustment, including voice and transcript editing,
/// to the other column in this window. An absent composer has no adjustment.
struct EtoComposerOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

extension EnvironmentValues {
    @Entry var etoSidebarSearchFocused = false
}

/// Reserve enough space for the browser controls and for a usable composer.
/// A narrow regular window can still show the browser on its own.
struct EtoBrowserLayout {
    let width: CGFloat
    let wide: Bool
    let hasChat: Bool
    let collapsed: Bool
    var division: CGRect? = nil
    var preferredChatWidth: CGFloat? = nil

    static func verticalDivision(in geometry: GeometryProxy) -> CGRect? {
        if #available(iOS 27.1, macOS 27.1, *) {
            // The frame is local and already mirrored for layout direction.
            // A flat Duo still has a physical seam and asymmetric safe areas.
            return geometry.reservedRegions(kind: .division, options: .includeInactive)
                .first { $0.frame.height > $0.frame.width }?.frame
        }
        return nil
    }

    private var initialWidth: CGFloat {
        guard wide, hasChat else { return 0 }
        if let division, division.height > division.width {
            guard division.minX >= 320, width - division.maxX >= 320 else { return 0 }
            return division.minX
        }
        guard width >= 680 else { return 0 }
        // A 390 pt web viewport fits alongside a 320 pt chat from 710 pt up.
        return min(440, max(320, min(width - 390, (width / 2).rounded())))
    }

    var chatWidth: CGFloat {
        guard initialWidth > 0, let preferredChatWidth else { return initialWidth }
        return min(width - 320, max(320, preferredChatWidth))
    }

    enum ResizeResult: Equatable {
        case resize(CGFloat), hideChat, closeBrowser
    }

    func resize(by delta: CGFloat) -> ResizeResult {
        let proposed = chatWidth + delta
        if proposed < 280 { return .hideChat }
        if proposed > width - 280 { return .closeBrowser }
        return .resize(min(width - 320, max(320, proposed)))
    }

    var coversChat: Bool { collapsed || chatWidth == 0 }
    var canvasWidth: CGFloat {
        if coversChat { return width }
        if let division, division.height > division.width, chatWidth == division.minX { return width - division.maxX }
        return width - chatWidth
    }
    var pageRadius: CGFloat { coversChat ? 0 : 24 }
    var pullTowardTrailing: Bool { coversChat }
}

extension EnvironmentValues {
    @Entry var etoBrowserPageRadius: CGFloat = 0
    @Entry var etoShowChatList: (() -> Void)? = nil
    @Entry var etoBrowserBesideChat = false
}

/// Keep the existing navigation hierarchy in one slot, including its toolbar.
/// The page sits alongside it, outside the split view's navigation bar. When
/// chat is tucked away the page grows over it without squeezing it to zero.
struct EtoBrowserCanvas<Page: View>: ViewModifier {
    @ObservedObject var browser: EtoBrowser
    let width: CGFloat
    let wide: Bool
    var division: CGRect? = nil
    let showChatList: () -> Void
    @ViewBuilder let page: () -> Page
    @State private var collapsed = false
    @State private var chatFraction: CGFloat?
    @GestureState private var dragOffset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction

    @ViewBuilder private func viewport(_ layout: EtoBrowserLayout) -> some View {
        if layout.chatWidth > 0 {
            // Reflow WebKit once, then reveal the new viewport from the divider.
            page()
                .frame(width: layout.canvasWidth)
                .animation(nil, value: layout.canvasWidth)
                // Only the document is clipped. The system toolbar sits
                // outside this width in the Duo's trailing safe area.
                .frame(width: layout.canvasWidth, alignment: .trailing)
        } else {
            // A single pane has no divider to mask. Leave its wallpaper and
            // system toolbar free to extend outside the content safe area.
            page()
        }
    }

    private var restingLayout: EtoBrowserLayout {
        EtoBrowserLayout(width: width, wide: wide, hasChat: browser.owner != nil,
                         collapsed: collapsed, division: division,
                         preferredChatWidth: chatFraction.map { $0 * width })
    }

    private func finishResize(_ result: EtoBrowserLayout.ResizeResult) {
        switch result {
        case .resize(let points): chatFraction = points / width
        case .hideChat: collapsed = true
        case .closeBrowser: browser.close()
        }
    }

    @ViewBuilder private var divider: some View {
        let layout = restingLayout
        if layout.coversChat {
            EtoPullTab(leading: true, towardTrailing: true, label: AppLocalized("Show Chat")) {
                if layout.chatWidth == 0 { browser.close() } else { collapsed = false }
            }
        } else {
            let sign: CGFloat = direction == .rightToLeft ? -1 : 1
            EtoPullGrip(leading: true, overContent: true)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($dragOffset) { value, offset, transaction in
                        transaction.animation = nil
                        let travel = value.translation
                        guard abs(travel.width) >= 5, abs(travel.width) > abs(travel.height) else { return }
                        offset = sign * travel.width
                    }
                    .onEnded { value in
                        let travel = value.translation
                        if abs(travel.width) < 5 && abs(travel.height) < 5 {
                            collapsed = true
                        } else if abs(travel.width) >= 5 && abs(travel.width) > abs(travel.height) {
                            finishResize(layout.resize(by: sign * travel.width))
                        }
                    })
                .accessibilityElement()
                .accessibilityLabel("Resize chat and browser")
                .accessibilityValue(Text("Chat \(Int(100 * layout.chatWidth / width))%"))
                .accessibilityAdjustableAction { adjustment in
                    finishResize(layout.resize(by: adjustment == .increment ? 32 : -32))
                }
                .accessibilityAction(named: Text("Hide Chat")) { collapsed = true }
                .accessibilityAction(named: Text("Close Browser")) { browser.close() }
        }
    }

    func body(content: Content) -> some View {
        var layout = restingLayout
        if dragOffset != 0 { layout.preferredChatWidth = layout.chatWidth + dragOffset }
        let covered = browser.isPresented && layout.coversChat
        let transcriptWidth = layout.chatWidth > 0 ? layout.chatWidth : width
        let animation: Animation? = reduceMotion ? nil : .timingCurve(0.22, 0.8, 0.28, 1, duration: 0.32)

        // Reflow the transcript once. Animate its position, never the width
        // proposed to the text views or the composer's row breakpoint.
        return content
            .environment(\.etoBrowserBesideChat, layout.chatWidth > 0)
            .frame(width: transcriptWidth)
            .animation(nil, value: transcriptWidth)
            .frame(width: width)
            .offset(x: (direction == .rightToLeft ? 1 : -1) * (width - transcriptWidth) / 2)
            .disabled(covered)
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
            .overlay(alignment: .trailing) {
                if browser.isPresented {
                    viewport(layout)
                        .environment(\.etoShowChatList, showChatList)
                        .environment(\.etoBrowserPageRadius, layout.pageRadius)
                        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                        .overlay(alignment: .leading) {
                            if layout.hasChat { divider }
                        }
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                }
            }
            .animation(animation, value: browser.isPresented)
            .animation(animation, value: collapsed)
            .onChange(of: browser.isPresented) { _, presented in
                if !presented { collapsed = false }
            }
    }
}
