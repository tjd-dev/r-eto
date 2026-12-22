import Combine
import SwiftUI
import WebKit

/// The same live page appears in a standalone sheet and beside a chat.
struct BrowserSheetView: View {
    @ObservedObject var pool: BrowserTabPool
    /// The user asked to take over from the agent driving this pool.
    var isTakeoverActive: Bool = false
    /// Asks the agent to pause after its current action. nil = no takeover
    /// from this presentation (the card then only shows the activity).
    var onTakeover: (() -> Void)? = nil
    /// Gives control back to the agent. nil = Hand Back is not offered.
    var onHandBack: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil
    var switchThread: ((String, Int) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.etoShowChatList) private var showChatList
    @State private var isFullscreen = false
    @State private var returnToList = false

    var body: some View {
        Group {
            // The cover borrows the live WKWebView. Never mount it twice.
            if isFullscreen {
                Color(uiColor: .systemBackground)
            } else {
                BrowserSurface(pool: pool, isTakeoverActive: isTakeoverActive,
                               onTakeover: onTakeover, onHandBack: onHandBack,
                               switchThread: switchThread, expand: { isFullscreen = true },
                               closeTitle: onClose == nil ? "Done" : "Close Browser") {
                    if let onClose { onClose() } else { dismiss() }
                }
            }
        }
        .fullScreenCover(isPresented: $isFullscreen, onDismiss: {
            guard returnToList else { return }
            returnToList = false
            showChatList?()
        }) {
            BrowserFullscreenPage(pool: pool, switchThread: switchThread,
                                  isTakeoverActive: isTakeoverActive,
                                  onTakeover: onTakeover,
                                  onHandBack: onHandBack.map { handBack -> () -> Void in
                                      {
                                          isFullscreen = false
                                          DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { handBack() }
                                      }
                                  },
                                  onExit: { isFullscreen = false })
                // Let the cover release its live web view before removing the canvas.
                .environment(\.etoShowChatList, showChatList == nil ? nil : {
                    returnToList = true
                    isFullscreen = false
                })
        }
        .onAppear {
            if pool.tabs.isEmpty { pool.ensureTabForUI() }
        }
        .onDisappear {
            // Restore the configured agent viewport, except for a tab still in the cover.
            for tab in pool.tabs where !(isFullscreen && WebViewPlacement.shared.isShownInSlot(tab.manager.webView)) {
                tab.manager.restoreViewportFrame()
            }
        }
    }
}

/// Keep the same tab controls and ownership rules in the sheet, Duo pane and cover.
private struct BrowserSurface: View {
    @ObservedObject var pool: BrowserTabPool
    @Environment(\.etoBrowserPageRadius) private var pageRadius
    @Environment(\.etoShowChatList) private var showChatList
    let isTakeoverActive: Bool
    let onTakeover: (() -> Void)?
    let onHandBack: (() -> Void)?
    let switchThread: ((String, Int) -> Void)?
    var expand: (() -> Void)? = nil
    let closeTitle: LocalizedStringKey
    let close: () -> Void
    @State private var showTabs = false
    @State private var showHistory = false
    @State private var verticalBar = VerticalBarProbe.sceneUsesVerticalBar()

    private var usesRail: Bool {
        verticalBar
    }

    private var agentDriving: Bool {
        !pool.agentActivities.isEmpty || (!isTakeoverActive && pool.isAgentBrowsing)
    }

    var body: some View {
        Group {
            if usesRail {
                // The canvas is outside the chat's navigation hierarchy.
                // Give the browser its own system-managed vertical toolbar.
                NavigationStack {
                    content
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(.hidden, for: .navigationBar)
                }
            } else {
                content
            }
        }
        .background(VerticalBarProbe(usesVerticalBar: $verticalBar))
        .sheet(isPresented: $showHistory) {
            BrowserHistoryView(historyStore: .shared) { url in
                guard !agentDriving else { return }
                if pool.tabs.isEmpty { pool.ensureTabForUI() }
                pool.touchActivity()
                pool.activeManager?.loadURL(url)
            }
        }
        .sheet(isPresented: $showTabs) {
            BrowserTabOverview(pool: pool, canEdit: !agentDriving, onNewTab: newTab, switchThread: switchThread)
        }
    }

    @ViewBuilder private var content: some View {
        if let manager = pool.activeManager {
            let radius = expand == nil ? 0 : pageRadius
            let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
            VStack(spacing: 0) {
                BrowserNavigation(manager: manager, pool: pool, enabled: !agentDriving,
                                  showTabs: $showTabs, showHistory: $showHistory, newTab: newTab,
                                  showChatList: showChatList, expand: expand,
                                  closeTitle: closeTitle, close: close, split: radius > 0, usesRail: usesRail) { start in
                    BrowserPageStage(pool: pool, agentDriving: agentDriving,
                                     takeoverPending: isTakeoverActive, onTakeover: onTakeover)
                        .opacity(start ? 0 : 1)
                        .accessibilityHidden(start)
                        .overlay {
                            if start {
                                EtoBrowserStart { url in
                                    pool.touchActivity()
                                    manager.loadURL(url.absoluteString)
                                }
                                .background { if radius > 0 { EtoBrowserWallpaper() } }
                            }
                        }
                        // Clip the document separately from the bottom controls.
                        .clipShape(outline)
                        .modifier(BrowserPageBackground(extend: usesRail && radius == 0 && !start))
                        .overlay {
                            if radius > 0 {
                                outline.strokeBorder(.separator, lineWidth: 0.5).allowsHitTesting(false)
                            }
                        }
                }
                .id(ObjectIdentifier(manager))
                BrowserDownloadBanner(manager: manager)
                if isTakeoverActive && !agentDriving, let onHandBack {
                    BrowserTakeoverControl(onHandBack: onHandBack)
                }
            }
        } else {
            VStack {
                Spacer()
                Button(action: newTab) { Label("New Tab", systemImage: "plus") }.disabled(agentDriving)
                Spacer()
                if pageRadius == 0 || expand == nil, let showChatList {
                    Button("Chat List", action: showChatList).frame(minHeight: 44)
                }
                Button(closeTitle, action: close).frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func newTab() {
        guard !agentDriving, pool.tabs.count < BrowserTabPool.maxTabs else { return }
        _ = pool.newTabForUI()
    }
}

/// Extend page colors under the system rail without placing web links there.
/// Keep the live web view mounted when switching away from Favorites.
private struct BrowserPageBackground: ViewModifier {
    let extend: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.backgroundExtensionEffect(isEnabled: extend)
        } else {
            content
        }
    }
}

// Track direction changes without rendering SwiftUI on every pixel of scrolling.
final class BrowserBarScroll {
    private var anchor: CGFloat = 0

    func minimized(at y: CGFloat, current: Bool, interacting: Bool) -> Bool {
        guard interacting, y > 8 else {
            anchor = max(0, y)
            return y <= 8 ? false : current
        }
        anchor = current ? max(anchor, y) : min(anchor, y)
        if current ? anchor - y >= 14 : y - anchor >= 32 {
            anchor = y
            return !current
        }
        return current
    }
}

private struct BrowserNavigation<Page: View>: View {
    @Environment(\.etoBrowser) private var browser
    @State private var barScroll = BrowserBarScroll()
    @State private var minimized = false
    private var compactBar: Bool { minimized && !editing && !start && enabled }
    @ObservedObject var manager: BrowserUseManager
    @ObservedObject var pool: BrowserTabPool
    let enabled: Bool
    @Binding var showTabs: Bool
    @Binding var showHistory: Bool
    let newTab: () -> Void
    let showChatList: (() -> Void)?
    let expand: (() -> Void)?
    let closeTitle: LocalizedStringKey
    let close: () -> Void
    let split: Bool
    let usesRail: Bool
    @ViewBuilder let page: (Bool) -> Page
    private var favorites = EtoBrowserFavorites()
    @State private var editing = false
    @State private var text = ""
    @State private var invalidAddress = false
    @State private var liveURL: URL?
    @State private var loading = false
    @State private var canGoBack = false
    @State private var canGoForward = false
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var start: Bool {
        enabled && !loading && !manager.isLoading && manager.loadError == nil &&
            (address.isEmpty || address == "about:blank")
    }
    private var address: String {
        manager.loadError?.failedURL?.absoluteString ?? liveURL?.absoluteString ?? manager.currentURL
    }

    var body: some View {
        page(start)
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    if compactBar {
                        Button { minimized = false } label: {
                            Text(verbatim: BrowserSiteIcon.host(address))
                                .font(.caption.weight(.semibold))
                                .lineLimit(1).truncationMode(.middle)
                                .padding(.horizontal, 16).frame(height: 30)
                                .floatingGlass(Capsule(), interactive: true)
                                .background(.regularMaterial, in: Capsule())
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Show Browser Controls")
                        .accessibilityValue(address)
                        .buttonStyle(.plain)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
                    } else {
                        controls
                            .padding(.vertical, EtoBottomBar.verticalInset)
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, EtoBottomBar.horizontalInset)
                .frame(maxWidth: compactBar ? 300 : 760)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: compactBar)
            }
        // Leave the full-screen pull handle clear of the document.
        .padding(.top, expand == nil ? 24 : (split ? EtoBottomBar.verticalInset : 0))
        .background { if start && !split { EtoBrowserWallpaper().ignoresSafeArea() } }
        .toolbar {
            if usesRail {
                ToolbarItemGroup(placement: .bottomBar) {
                    if let browser {
                        if EtoSpeaking.enabled && split { EtoRailWalkie(browser: browser) }
                        EtoRailDestinations(browser: browser)
                    }
                    if !split, let showChatList {
                        Button(action: showChatList) { Label("Chat List", systemImage: "sidebar.leading") }
                    }
                    if split, let browser {
                        EtoRailBack(rail: browser.rail, browser: browser, title: backTitle, back: goBack)
                    } else {
                        Button(action: goBack) { Label(backTitle, systemImage: "chevron.backward") }
                    }
                    if canGoForward {
                        Button {
                            pool.touchActivity()
                            manager.goForward()
                        } label: { Label("Forward", systemImage: "chevron.forward") }
                        .disabled(!enabled)
                    }
                    Button { showTabs = true } label: {
                        Label("Tabs", systemImage: "square.on.square")
                    }
                    .badge(pool.tabs.count)
                    .accessibilityLabel("Tabs (\(pool.tabs.count))")
                }
                .minisVisibilityPriority(.highest)
            }
        }
        // Swipe navigation and in-page history changes can happen without
        // a manager action. Follow WebKit without replacing an in-progress edit.
        .onReceive(manager.webView.scrollView.publisher(for: \.contentOffset)) { offset in
            let scroll = manager.webView.scrollView
            let top = scroll.adjustedContentInset.top
            let limit = max(0, scroll.contentSize.height + top + scroll.adjustedContentInset.bottom - scroll.bounds.height)
            let y = min(limit, max(0, offset.y + top))
            let next = barScroll.minimized(at: y, current: minimized,
                interacting: enabled && !editing && !start && (scroll.isDragging || scroll.isDecelerating))
            if next != minimized { minimized = next }
        }
        .onReceive(manager.webView.publisher(for: \.url)) { url in
            if url != liveURL { minimized = false }
            liveURL = url
        }
        .onReceive(manager.webView.publisher(for: \.isLoading)) { loading = $0 }
        .onReceive(manager.webView.publisher(for: \.canGoBack)) { canGoBack = $0 }
        .onReceive(manager.webView.publisher(for: \.canGoForward)) { canGoForward = $0 }
        .onChange(of: enabled) { _, enabled in if !enabled { editing = false } }
        .alert("Check the web address", isPresented: $invalidAddress) {
            Button("OK", role: .cancel) {}
        } message: { Text("Enter an HTTP or HTTPS address, or a search term.") }
    }

    private var tabsButton: some View {
        Button { showTabs = true } label: {
            Text(verbatim: String(pool.tabs.count))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .frame(width: 20, height: 20)
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(lineWidth: 1.8) }
                .frame(width: EtoBottomBar.height, height: EtoBottomBar.height).contentShape(Rectangle())
        }
        .background {
            Color.clear.floatingGlass(Circle()).allowsHitTesting(false)
        }
        .accessibilityLabel("Tabs (\(pool.tabs.count))")
        .buttonStyle(.plain)
    }

    private var backTitle: LocalizedStringKey { enabled && canGoBack ? "Back" : closeTitle }

    private func goBack() {
        if enabled && canGoBack {
            pool.touchActivity()
            manager.goBack()
        } else {
            close()
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if !editing && !usesRail {
                HStack(spacing: 0) {
                    if !split, let showChatList {
                        Button(action: showChatList) { glyph("bubble.left.and.bubble.right") }
                            .accessibilityLabel("Chat List")
                            .accessibilityIdentifier("browser.chatList")
                    }
                    Button(action: goBack) { glyph("chevron.backward") }
                        .accessibilityLabel(Text(backTitle))
                }
                .floatingGlass(Capsule())
                .transition(.opacity)
            }
            addressField
            if editing {
                Button { editing = false } label: { glyph("checkmark") }
                    .floatingGlass(Circle(), interactive: true)
                    .accessibilityLabel("Done")
            } else if !usesRail {
                tabsButton
            }
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: editing)
        // Leave page swipes to WebKit and text selection to the address editor.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            guard split, !editing,
                  EtoPullTab.activates(drag.translation, towardTrailing: true,
                                       rightToLeft: direction == .rightToLeft) else { return }
            close()
        }, including: split && !editing ? .all : .subviews)
    }

    private func glyph(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
            .frame(width: EtoBottomBar.height, height: EtoBottomBar.height).contentShape(Rectangle())
    }

    private var addressField: some View {
        HStack(spacing: 0) {
            if editing {
                BrowserAddressEditor(text: $text, editing: $editing, submit: submit)
                    .padding(.leading, 16)
                if !text.isEmpty {
                    Button { text = "" } label: { glyph("xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("Clear")
                }
            } else {
                Button {
                    text = start ? "" : address
                    editing = true
                } label: {
                    HStack(spacing: 6) {
                        if start {
                            Image(systemName: "magnifyingglass")
                            ViewThatFits(in: .horizontal) {
                                Text("Search or enter URL").fixedSize()
                                Text("Search")
                            }
                        } else if address.isEmpty {
                            Text("Loading…")
                        } else {
                            let host = BrowserSiteIcon.host(address)
                            Text(verbatim: host.isEmpty ? address : host).truncationMode(.middle)
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(start ? .secondary : .primary)
                    .lineLimit(1)
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity, minHeight: EtoBottomBar.height)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Web address")
                .accessibilityValue(start ? AppLocalized("Search or enter URL") : address)
                .disabled(!enabled)
                options
            }
        }
        .frame(maxWidth: .infinity, minHeight: EtoBottomBar.height)
        .floatingGlass(Capsule())
        .background {
            if !start { Capsule().fill(.regularMaterial) }
        }
        .overlay(alignment: .bottom) {
            BrowserLoadProgressLine(webView: manager.webView, isLoading: loading)
                .padding(.horizontal, 20)
        }
    }

    private func reloadOrStop() {
        pool.touchActivity()
        if loading { manager.stopLoading() }
        else if manager.loadError != nil { manager.retryFailedLoad() }
        else { manager.reload() }
    }

    private func submit() {
        guard enabled else { return }
        guard let url = EtoBrowserAddress.destination(text) else { invalidAddress = true; return }
        editing = false
        pool.touchActivity()
        manager.loadURL(url.absoluteString)
    }

    private var options: some View {
        Menu {
            Section {
                if let expand {
                    Button(action: expand) { Label("Full Screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                }
                Button(action: close) { Label(closeTitle, systemImage: "xmark") }
                Button(action: newTab) { Label("New Tab", systemImage: "plus") }
                    .disabled(!enabled || pool.tabs.count >= BrowserTabPool.maxTabs)
                Button { showHistory = true } label: { Label("History", systemImage: "clock.arrow.circlepath") }
                    .disabled(!enabled)
                if !start {
                    Button(action: reloadOrStop) {
                        Label(loading ? "Stop" : "Reload", systemImage: loading ? "xmark" : "arrow.clockwise")
                    }.disabled(!enabled)
                }
                if canGoForward {
                    Button { pool.touchActivity(); manager.goForward() } label: {
                        Label("Forward", systemImage: "chevron.forward")
                    }.disabled(!enabled)
                }
            }
            if !start, let url = URL(string: address), EtoBrowserAddress.isWebURL(url) {
                Section {
                    ShareLink(item: url)
                    let saved = favorites.items.contains { $0.url == url }
                    Button { favorites.toggle(url, title: manager.pageTitle) } label: {
                        Label(saved ? "Remove from Favorites" : "Add to Favorites",
                              systemImage: saved ? "star.slash" : "star")
                    }
                } header: {
                    Label(manager.pageTitle.isEmpty ? AppLocalized("Browser") : manager.pageTitle,
                          systemImage: UserAgentProfile.panelProfile(
                            activeTab: pool.activeManager?.currentProfile,
                            globalDefault: pool.userAgentProfile).icon)
                }
            }
        } label: { glyph("ellipsis") }
        .accessibilityLabel("Browser Options")
    }
}

private struct BrowserPageStage: View {
    @ObservedObject var pool: BrowserTabPool
    let agentDriving: Bool
    let takeoverPending: Bool
    let onTakeover: (() -> Void)?

    var body: some View {
        ZStack {
            if let manager = pool.activeManager {
                BrowserWebView(manager: manager)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(ObjectIdentifier(manager))
                // [T-ios-webview-error-ui] Safari-style error overlay for
                // agent/manual navigation failures (blank page otherwise).
                BrowserLoadErrorOverlay(manager: manager)
            } else {
                Color(UIColor.systemBackground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if agentDriving {
                ZStack(alignment: .bottom) {
                    // Blocks touches on the page without dimming it, so
                    // the user can watch what the agent does.
                    Color.clear
                        .contentShape(Rectangle())
                    BrowserAgentGlow()
                    BrowserAgentActivityCard(activity: pool.currentAgentActivity,
                                             takeoverPending: takeoverPending,
                                             onTakeover: onTakeover)
                        .padding(12)
                        .padding(.bottom, EtoBottomBar.height + EtoBottomBar.verticalInset)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: agentDriving)
    }
}

// MARK: - Fullscreen

/// [FIX-261104-05] The browser page covering the whole screen, like a page
/// opened from a minis:// link. Pull the handle at the top down, or tap the
/// Back at the root to go back to the sheet. Same tabs, same page: the
/// WKWebView moves here and back, nothing reloads.
private struct BrowserFullscreenPage: View {
    @ObservedObject var pool: BrowserTabPool
    let switchThread: ((String, Int) -> Void)?
    let isTakeoverActive: Bool
    let onTakeover: (() -> Void)?
    let onHandBack: (() -> Void)?
    let onExit: () -> Void

    @State private var pullOffset: CGFloat = 0
    @State private var leaving = false

    /// How far the handle has to travel, or be flung, to close.
    private static let exitDistance: CGFloat = 120
    private static let exitFling: CGFloat = 320

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()
                BrowserSurface(pool: pool, isTakeoverActive: isTakeoverActive,
                               onTakeover: onTakeover, onHandBack: onHandBack, switchThread: switchThread,
                               closeTitle: "Exit Fullscreen", close: onExit)
                    .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                    .overlay(alignment: .top) {
                        pullHandle(screenHeight: proxy.size.height)
                            .padding(.top, max(0, proxy.safeAreaInsets.top - Self.handleIntoBand))
                            .ignoresSafeArea(.container, edges: .top)
                    }
                    .offset(y: pullOffset)
            }
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onDisappear {
            for tab in pool.tabs where !WebViewPlacement.shared.isShownInSlot(tab.manager.webView) {
                tab.manager.restoreViewportFrame()
            }
        }
    }

    private static let handleHeight: CGFloat = 30
    /// How far the handle reaches up into the top safe-area band.
    private static let handleIntoBand: CGFloat = 10

    /// A small strip at the top centre: dragging it down carries the page
    /// with it and closes past the threshold. Only this strip listens, so
    /// every other drag stays the page's, scrolls and inner scrollers too.
    private func pullHandle(screenHeight: CGFloat) -> some View {
        Capsule()
            .fill(Color.white.opacity(0.85))
            .frame(width: 40, height: 5)
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .frame(width: 160, height: Self.handleHeight)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        guard !leaving else { return }
                        pullOffset = max(0, value.translation.height)
                    }
                    .onEnded { value in
                        guard !leaving else { return }
                        if value.translation.height > Self.exitDistance
                            || value.predictedEndTranslation.height > Self.exitFling {
                            leave(screenHeight: screenHeight)
                        } else {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { pullOffset = 0 }
                        }
                    }
            )
            .onTapGesture(perform: onExit)
            .accessibilityElement()
            .accessibilityLabel(Text("Exit Fullscreen"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onExit() }
    }

    /// Finish the pull: the page slides off the bottom, then the cover goes
    /// without its own slide, which would start again from the top.
    private func leave(screenHeight: CGFloat) {
        leaving = true
        withAnimation(.easeOut(duration: 0.2)) { pullOffset = screenHeight }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { onExit() }
        }
    }
}

// MARK: - Action labels

extension BrowserAction {
    /// User-facing verb for the action card.
    var activityLabel: LocalizedStringKey {
        switch self {
        case .navigate: return "Opening page"
        case .screenshot: return "Taking a screenshot"
        case .click: return "Clicking"
        case .type: return "Typing"
        case .getText: return "Reading text"
        case .scroll: return "Scrolling"
        case .getPageInfo: return "Reading page info"
        case .executeJS: return "Running a script"
        case .findElements: return "Finding elements"
        case .hover: return "Hovering"
        case .getReadable: return "Reading the page"
        case .setUserAgent: return "Switching user agent"
        case .setViewport: return "Resizing the page"
        case .getBackbone: return "Reading page structure"
        case .fetch: return "Fetching"
        case .newTab: return "Opening a tab"
        case .closeTab: return "Closing a tab"
        case .listTabs: return "Listing tabs"
        case .getCookies: return "Reading cookies"
        case .setCookies: return "Setting cookies"
        case .scrollAndCollect: return "Scrolling and collecting"
        case .waitForDomStable: return "Waiting for the page"
        }
    }

    var activitySymbol: String {
        switch self {
        case .navigate, .newTab: return "safari"
        case .screenshot: return "camera.viewfinder"
        case .click: return "cursorarrow.click"
        case .type: return "keyboard"
        case .scroll, .scrollAndCollect: return "arrow.up.and.down"
        case .hover: return "cursorarrow"
        case .executeJS: return "chevron.left.forwardslash.chevron.right"
        case .findElements: return "viewfinder"
        case .fetch: return "arrow.down.doc"
        case .closeTab: return "xmark.square"
        case .listTabs: return "square.on.square"
        case .getCookies, .setCookies: return "key"
        case .setUserAgent, .setViewport: return "rectangle.and.pencil.and.ellipsis"
        case .waitForDomStable: return "hourglass"
        case .getText, .getPageInfo, .getReadable, .getBackbone: return "doc.text.magnifyingglass"
        }
    }
}

// MARK: - Agent glow

/// Animated gradient glow along the edges of the web content while an agent
/// operates it. Driven by a TimelineView, so it only animates while on
/// screen; static under Reduce Motion.
struct BrowserAgentGlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let colors: [Color] = [
        Color(red: 0.55, green: 0.36, blue: 1.0),
        Color(red: 0.20, green: 0.55, blue: 1.0),
        Color(red: 0.18, green: 0.85, blue: 0.95),
        Color(red: 1.0, green: 0.45, blue: 0.70),
        Color(red: 1.0, green: 0.62, blue: 0.28),
        Color(red: 0.55, green: 0.36, blue: 1.0),
    ]

    var body: some View {
        if reduceMotion {
            glow(angle: .degrees(0), breath: 0.5)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                glow(angle: .degrees((t * 90).truncatingRemainder(dividingBy: 360)),
                     breath: 0.5 + 0.5 * sin(t * 2.2))
            }
        }
    }

    private func glow(angle: Angle, breath: Double) -> some View {
        let gradient = AngularGradient(colors: Self.colors, center: .center, angle: angle)
        return ZStack {
            Rectangle()
                .strokeBorder(gradient, lineWidth: 14)
                .blur(radius: 16)
                .opacity(0.55 + 0.35 * breath)
            Rectangle()
                .strokeBorder(gradient, lineWidth: 2.5)
                .opacity(0.9)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Agent activity card

/// Keep takeover near the edge so it leaves the page readable.
struct BrowserAgentActivityCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(EtoDetails.key) private var showDetails = false
    let activity: BrowserTabPool.AgentActivity?
    /// Takeover requested; the agent stops after the action in flight.
    let takeoverPending: Bool
    let onTakeover: (() -> Void)?

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(spacing: 6) {
                Image(systemName: activity?.action.activitySymbol ?? "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 30, height: 30)
                    .modifier(PulseIfAvailable())
                VStack(alignment: .leading, spacing: 2) {
                    if let activity {
                        Text(activity.action.activityLabel)
                            .font(.system(size: 15, weight: .semibold))
                        if showDetails {
                            Text(verbatim: activity.detail.map { "\(activity.action.rawValue) · \($0)" }
                                 ?? activity.action.rawValue)
                                .font(.caption.monospaced()).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                    } else {
                        Text("Browsing…")
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
            }
            .lineLimit(1)
            .id(activity?.action.rawValue)
            .transition(.opacity)

            if takeoverPending {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Taking over after this step…")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            } else if let onTakeover {
                Button(action: onTakeover) {
                    Label("Take Over", systemImage: "hand.raised.fill")
                        .fixedSize(horizontal: true, vertical: false)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .frame(minHeight: 48)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: activity?.action.rawValue)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: takeoverPending)
    }
}

private struct PulseIfAvailable: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.symbolEffect(.pulse, options: .repeating)
        } else {
            content
        }
    }
}

/// Shown beside the address field while the user has taken over, so the page
/// stays uncovered. "You're in control" opens for a few seconds, then the
/// control folds to its two icons: the hand opens the hint again, the arrow
/// hands back.
struct BrowserTakeoverControl: View {
    let onHandBack: () -> Void
    /// Sits on the page (fullscreen) rather than in the address row. It stays
    /// folded on arrival there, because the hint would cover the page.
    let overPage: Bool

    @State private var showsHint: Bool
    /// Bumped per hint opening, so a reopened hint gets its full time.
    @State private var hintOpenings = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let hintSeconds: UInt64 = 3

    init(onHandBack: @escaping () -> Void, overPage: Bool = false) {
        self.onHandBack = onHandBack
        self.overPage = overPage
        _showsHint = State(initialValue: !overPage)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggleHint) {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.orange)
                    if showsHint {
                        Text("You're in control")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(overPage ? Color.white : Color.primary)
                            .lineLimit(1)
                            .fixedSize()
                            .transition(.opacity)
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("You're in control"))
            .accessibilityValue(Text("Eto is paused"))

            Button(action: onHandBack) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Hand Back"))
        }
        .background(overPage ? AnyShapeStyle(Color.black.opacity(0.5))
                             : AnyShapeStyle(Color(UIColor.tertiarySystemFill)),
                    in: Capsule())
        .layoutPriority(1)
        .onAppear {
            AccessibilityAnnouncer.announce(NSLocalizedString("You're in control", comment: ""))
        }
        .task(id: hintOpenings) {
            guard showsHint else { return }
            try? await Task.sleep(nanoseconds: Self.hintSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            setHint(false)
        }
    }

    private func toggleHint() {
        setHint(!showsHint)
        hintOpenings += 1
    }

    private func setHint(_ shown: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { showsHint = shown }
    }
}

// MARK: - Site icon

/// Letter tile standing in for a favicon: first letter of the host on a
/// colour derived from it, so each site keeps the same tile.
struct BrowserSiteIcon: View {
    let urlString: String
    var size: CGFloat = 16

    var body: some View {
        let host = Self.host(urlString)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(host.isEmpty ? Color.secondary.opacity(0.25) : Self.color(for: host))
            if host.isEmpty {
                Image(systemName: "globe")
                    .font(.system(size: size * 0.6, weight: .semibold))
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: String(host.prefix(1)).uppercased())
                    .font(.system(size: size * 0.6, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }

    static func host(_ urlString: String) -> String {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static func color(for host: String) -> Color {
        let hue = Double(host.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 360) / 360
        return Color(hue: hue, saturation: 0.55, brightness: 0.78)
    }
}

// MARK: - Address field

private struct BrowserAddressEditor: View {
    @Binding var text: String
    @Binding var editing: Bool
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if #available(iOS 18, *) {
                SelectableAddress(text: $text)
            } else {
                TextField("Search or enter URL", text: $text)
            }
        }
        .font(.body)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .accessibilityLabel("Web address")
        .keyboardType(.webSearch)
        .submitLabel(.go)
        .focused($focused)
        .onSubmit(submit)
        .onAppear { focused = true }
        .onChange(of: focused) { _, value in if !value { editing = false } }
    }

    @available(iOS 18, *)
    private struct SelectableAddress: View {
        @Binding var text: String
        @State private var selection: TextSelection?
        var body: some View {
            TextField("Search or enter URL", text: $text, selection: $selection)
                .task {
                    await Task.yield()
                    if !text.isEmpty { selection = TextSelection(range: text.startIndex..<text.endIndex) }
                }
        }
    }
}

/// Thin progress line from WKWebView.estimatedProgress (KVO).
private struct BrowserLoadProgressLine: View {
    let webView: WKWebView
    let isLoading: Bool
    @StateObject private var model = Model()

    final class Model: ObservableObject {
        @Published var progress: Double = 0
        private var observation: NSKeyValueObservation?
        private weak var observed: WKWebView?

        func observe(_ webView: WKWebView) {
            guard observed !== webView else { return }
            observed = webView
            progress = webView.estimatedProgress
            observation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                DispatchQueue.main.async { self?.progress = wv.estimatedProgress }
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            Capsule()
                .fill(Color.accentColor)
                .frame(width: geo.size.width * max(0.05, model.progress), height: 2)
                .opacity(isLoading ? 1 : 0)
                .animation(.easeOut(duration: 0.25), value: model.progress)
                .animation(.easeOut(duration: 0.3), value: isLoading)
        }
        .frame(height: 2)
        .onAppear { model.observe(webView) }
        .onChange(of: ObjectIdentifier(webView)) { _, _ in model.observe(webView) }
        .allowsHitTesting(false)
    }
}

// MARK: - Tab overview

/// Grid of open tabs (Safari's tab view): snapshot or site tile, title,
/// close; tap to switch.
struct BrowserTabOverview: View {
    @ObservedObject var pool: BrowserTabPool
    let canEdit: Bool
    let onNewTab: () -> Void
    var switchThread: ((String, Int) -> Void)? = nil
    @ObservedObject private var main = EtoMainChat.shared
    @ObservedObject private var locks = SessionLockStore.shared
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 134, maximum: 248), spacing: 14)]

    private var otherThreads: [ChatSession] {
        ([main.session].compactMap { $0 } + main.threads).filter { thread in
            guard !thread.isRemote, !thread.isChild, !locks.isLocked(thread.id),
                  let chat = ViewModelCache.shared.peek(thread.id),
                  chat.browserTabPool !== pool else { return false }
            return !chat.browserTabPool.tabs.isEmpty
        }
    }

    private func title(_ thread: ChatSession) -> String {
        if main.isMain(thread.id) { return AppLocalized("Main Chat") }
        if let title = thread.title, !title.isEmpty { return title }
        return AppLocalized("Untitled Thread")
    }

    private var currentTitle: String {
        if let id = pool.sessionId, main.isMain(id) { return AppLocalized("Main Chat") }
        return main.threads.first(where: { $0.id == pool.sessionId }).map(title) ?? AppLocalized("This Chat")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if switchThread != nil && !otherThreads.isEmpty {
                        Label(currentTitle, systemImage: "bubble.left").font(.headline).lineLimit(1)
                    }
                    if pool.tabs.isEmpty {
                        ContentUnavailableView("No Open Tabs", systemImage: "square.on.square")
                    }
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(pool.tabs) { tab in
                            BrowserTabCard(manager: tab.manager, isSelected: tab.id == pool.selectedTabId,
                                           canClose: canEdit && !tab.inUse,
                                           onSelect: {
                                               if canEdit {
                                                   pool.selectedTabId = tab.id
                                                   pool.touchActivity()
                                               }
                                               dismiss()
                                           }, onClose: { _ = pool.closeTab(id: tab.id) })
                                .disabled(!canEdit && tab.id != pool.selectedTabId)
                        }
                    }
                    if let switchThread {
                        ForEach(otherThreads) { thread in
                            if let chat = ViewModelCache.shared.peek(thread.id) {
                                ThreadTabGroup(pool: chat.browserTabPool, title: title(thread)) { tabID in
                                    dismiss()
                                    switchThread(thread.id, tabID)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(UIColor.systemGroupedBackground))
            .navigationTitle(Text("Tabs"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onNewTab()
                        dismiss()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(!canEdit || pool.tabs.count >= BrowserTabPool.maxTabs)
                    .accessibilityLabel(Text("New Tab"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Other threads own their live web views. Open one by returning to its
/// chat, without transferring tab IDs, cookies or agent control.
private struct ThreadTabGroup: View {
    @ObservedObject var pool: BrowserTabPool
    let title: String
    let select: (Int) -> Void

    var body: some View {
        if !pool.tabs.isEmpty {
            Label(title, systemImage: "bubble.left").font(.headline).lineLimit(1)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 134, maximum: 248), spacing: 14)], spacing: 16) {
                ForEach(pool.tabs) { tab in
                    BrowserTabCard(manager: tab.manager, isSelected: false, canClose: false,
                                   onSelect: { select(tab.id) }, onClose: {})
                        .disabled((pool.isAgentBrowsing || !pool.agentActivities.isEmpty) && pool.selectedTabId != tab.id)
                }
            }
        }
    }
}

private struct BrowserTabCard: View {
    @ObservedObject var manager: BrowserUseManager
    let isSelected: Bool
    let canClose: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var thumbnail: UIImage?

    private var isStart: Bool {
        manager.loadError == nil && (manager.currentURL.isEmpty || manager.currentURL == "about:blank")
    }

    private var title: String {
        if let error = manager.loadError { return error.failedURL?.host ?? error.title }
        if isStart { return AppLocalized("Start Page") }
        return manager.pageTitle.isEmpty ? BrowserSiteIcon.host(manager.currentURL) : manager.pageTitle
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button(action: onSelect) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if isStart {
                        Image(systemName: "safari").foregroundStyle(.secondary)
                    } else {
                        BrowserSiteIcon(urlString: manager.currentURL)
                    }
                    Text(verbatim: title).font(.caption.weight(.semibold)).lineLimit(1)
                }
                .padding(.leading, 12)
                .padding(.trailing, canClose ? 44 : 12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                Color.clear.aspectRatio(1.05, contentMode: .fit)
                    .overlay {
                        if isStart {
                            EtoBrowserWallpaper()
                        } else if let thumbnail {
                            GeometryReader { proxy in
                                Image(uiImage: thumbnail)
                                    .resizable().scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                            }
                        } else {
                            BrowserSiteIcon(urlString: manager.currentURL, size: 42)
                        }
                    }
                    .clipped()
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(shape)
            .overlay { shape.strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                                          lineWidth: isSelected ? 3 : 0.5) }
            .shadow(color: .black.opacity(0.08), radius: 6, y: 3)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .topTrailing) {
            if canClose {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Tab")
                .accessibilityHint(Text(verbatim: title))
            }
        }
        .task(id: manager.currentURL) {
            // Small, transient previews only. Never resize the live page or
            // overwrite the full-resolution screenshot used by the agent.
            thumbnail = nil
            guard !isStart, manager.loadError == nil, !manager.webView.bounds.isEmpty else { return }
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = 200
            let image = try? await manager.webView.takeSnapshot(configuration: config)
            if !Task.isCancelled { thumbnail = image }
        }
    }
}

// MARK: - Download Progress Banner

/// Slim banner listing this session's downloads inside the browser sheet.
/// [T-browser-download-ux] Now driven by the session-scoped
/// BrowserDownloadCenter (covers all tabs) and reuses the same card rows as
/// the chat's floating overlay, so the sheet shows live percent/bytes too.
struct BrowserDownloadBanner: View {
    @ObservedObject var manager: BrowserUseManager
    @ObservedObject private var center = BrowserDownloadCenter.shared

    var body: some View {
        let items = center.downloads(for: manager.sessionIdProvider?() ?? "")
        if !items.isEmpty {
            VStack(spacing: 6) {
                ForEach(items) { entry in
                    BrowserDownloadCardRow(entry: entry,
                                           onTap: nil,
                                           onDismiss: { center.dismiss(id: entry.id) })
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(UIColor.secondarySystemBackground))
        }
    }
}

// MARK: - Floating download button (chat overlay)

/// Round 36×36 floating button shown near the scroll-jump buttons while the
/// session has active/unviewed native browser downloads. Shares the scroll
/// buttons' surface (`FloatingCircleButtonSurface`: glass on iOS 26+,
/// system-background circle + stroke + shadow below). Badge = in-flight + unviewed terminal entries;
/// hidden entirely at badge 0. Tapping opens BrowserDownloadPanelSheet.
/// [T-browser-download-ux-v2]
struct BrowserDownloadFloatingButton: View {
    @ObservedObject private var center = BrowserDownloadCenter.shared
    let sessionId: String
    let action: () -> Void

    @State private var legacyPulse = false

    var body: some View {
        let items = center.downloads(for: sessionId)
        // Visible while ANY entries exist (user hasn't cleared them yet) —
        // the button disappears the moment the last record is cleared. The
        // badge itself only renders when there is something "active" to
        // count (in-flight + unviewed terminal entries).
        if !items.isEmpty {
            let badge = center.badgeCount(for: sessionId)
            let downloading = items.contains { $0.state == .downloading }
            Button(action: action) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FloatingCircleButtonSurface.glyphStyle)
                    .modifier(DownloadPulseModifier(active: downloading, legacyPulse: $legacyPulse))
                    .frame(width: 36, height: 36)
                    .modifier(FloatingCircleButtonSurface(
                        legacyLightOpacity: 0.5,
                        legacyStrokeOpacity: 0.25,
                        legacyShadowOpacity: 0.12,
                        legacyShadowRadius: 4
                    ))
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text("\(badge)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, badge > 9 ? 4 : 0)
                                .frame(minWidth: 16, minHeight: 16)
                                .background(Color.red, in: Capsule())
                                .offset(x: 5, y: -5)
                        }
                    }
            }
            .buttonStyle(.plain)
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
    }
}

/// Pulse on iOS 17+ via symbolEffect; below that, a gentle repeating opacity
/// breath driven by an explicit animation.
private struct DownloadPulseModifier: ViewModifier {
    let active: Bool
    @Binding var legacyPulse: Bool

    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.symbolEffect(.pulse, options: .repeating, isActive: active)
        } else {
            content
                .opacity(active && legacyPulse ? 0.35 : 1.0)
                .animation(active
                           ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                           : .default,
                           value: legacyPulse)
                .onAppear { if active { legacyPulse = true } }
                .onChange(of: active) { nowActive in
                    legacyPulse = nowActive
                }
        }
    }
}

// MARK: - Downloads panel sheet

/// Download manager panel opened from the floating button: all of the
/// session's downloads newest-first — cancel for in-flight rows, jump to the
/// file browser (located at the file) for completed rows, reason + clear for
/// failed rows. [T-browser-download-ux-v2]
struct BrowserDownloadPanelSheet: View {
    @ObservedObject private var center = BrowserDownloadCenter.shared
    @Environment(\.dismiss) private var dismiss
    let sessionId: String
    /// Called with the workspace filename when the user opens a completed row.
    let onLocate: (String) -> Void

    var body: some View {
        NavigationStack {
            Group {
                let items = center.downloads(for: sessionId)
                    .sorted { $0.startedAt > $1.startedAt }
                if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 42))
                            .foregroundStyle(.secondary)
                        Text("No downloads", comment: "Empty downloads panel")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(items) { entry in
                            BrowserDownloadPanelRow(
                                entry: entry,
                                onCancel: { center.cancel(id: entry.id) },
                                onLocate: { onLocate(entry.filename) },
                                onClear: { center.dismiss(id: entry.id) }
                            )
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle(Text("Downloads", comment: "Downloads panel title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    // [T-browser-download-ux-v3] "Clear" wipes every finished
                    // record (completed + failed); in-flight rows stay.
                    let hasFinished = center.downloads(for: sessionId).contains {
                        $0.state != .downloading
                    }
                    if hasFinished {
                        Button {
                            center.clearFinished(for: sessionId)
                        } label: {
                            Text("Clear", comment: "Downloads panel action")
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(AppLocalized("Close")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Viewing the panel clears the badge; records themselves persist
        // until the user clears them (rows / Clear Completed) — the floating
        // button hides only when the list is actually empty.
        .onAppear { center.markAllSeen(for: sessionId) }
    }
}

/// One panel row: state icon + filename + progress/summary, with a
/// state-appropriate trailing action (cancel / locate chevron / clear).
private struct BrowserDownloadPanelRow: View {
    let entry: BrowserDownloadCenter.Entry
    let onCancel: () -> Void
    let onLocate: () -> Void
    let onClear: () -> Void
    @StateObject private var progress: DownloadProgressObserver

    init(entry: BrowserDownloadCenter.Entry,
         onCancel: @escaping () -> Void,
         onLocate: @escaping () -> Void,
         onClear: @escaping () -> Void) {
        self.entry = entry
        self.onCancel = onCancel
        self.onLocate = onLocate
        self.onClear = onClear
        _progress = StateObject(wrappedValue: DownloadProgressObserver(progress: entry.progress))
    }

    var body: some View {
        HStack(spacing: 12) {
            stateIcon
                .font(.system(size: 24))
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.filename)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                switch entry.state {
                case .downloading:
                    let done = ByteCountFormatter.string(fromByteCount: progress.completed, countStyle: .file)
                    let pctText = progress.total > 0 ? "\(Int(progress.fraction * 100))% · " : ""
                    let totalText = progress.total > 0
                        ? " / \(ByteCountFormatter.string(fromByteCount: progress.total, countStyle: .file))" : ""
                    Text("\(pctText)\(done)\(totalText)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(Color.accentColor)
                case .completed(let sizeText):
                    Text("\(sizeText) · \(AppLocalized("Show in Files", comment: "Completed download row hint"))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                case .failed(let reason):
                    Text(reason)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .lineLimit(3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            switch entry.state {
            case .downloading:
                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            case .completed:
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            case .failed:
                Button(action: onClear) {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            if case .completed = entry.state { onLocate() }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if entry.state != .downloading {
                Button(role: .destructive, action: onClear) {
                    Label(AppLocalized("Clear"), systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder private var stateIcon: some View {
        switch entry.state {
        case .downloading:
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Color.accentColor)
                .symbolEffectPulseIfAvailable()
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }
}

/// One download card: state icon + filename + live progress (percent and
/// downloaded/total bytes) or completion/failure summary. Completed cards
/// are tappable (open the file preview).
struct BrowserDownloadCardRow: View {
    let entry: BrowserDownloadCenter.Entry
    let onTap: (() -> Void)?
    let onDismiss: (() -> Void)?
    @StateObject private var progress: DownloadProgressObserver

    init(entry: BrowserDownloadCenter.Entry,
         onTap: (() -> Void)?,
         onDismiss: (() -> Void)?) {
        self.entry = entry
        self.onTap = onTap
        self.onDismiss = onDismiss
        _progress = StateObject(wrappedValue: DownloadProgressObserver(progress: entry.progress))
    }

    var body: some View {
        HStack(spacing: 10) {
            stateIcon
                .font(.system(size: 22))
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.filename)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                subtitle
                if case .downloading = entry.state {
                    ProgressView(value: progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(Color.accentColor)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
    }

    @ViewBuilder private var stateIcon: some View {
        switch entry.state {
        case .downloading:
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Color.accentColor)
                .symbolEffectPulseIfAvailable()
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    @ViewBuilder private var subtitle: some View {
        switch entry.state {
        case .downloading:
            let done = ByteCountFormatter.string(fromByteCount: progress.completed, countStyle: .file)
            let pctText = progress.total > 0 ? "\(Int(progress.fraction * 100))% · " : ""
            let totalText = progress.total > 0
                ? " / \(ByteCountFormatter.string(fromByteCount: progress.total, countStyle: .file))" : ""
            Text("\(pctText)\(done)\(totalText)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        case .completed(let sizeText):
            Text("\(sizeText) · \(AppLocalized("Tap to view", comment: "Completed download card"))")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        case .failed(let reason):
            Text(reason)
                .font(.system(size: 11))
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }
}

private extension View {
    /// Gentle pulse on the in-progress icon where the OS supports it.
    @ViewBuilder func symbolEffectPulseIfAvailable() -> some View {
        if #available(iOS 17, *) {
            self.symbolEffect(.pulse)
        } else {
            self
        }
    }
}

/// KVO bridge: republishes a WKDownload's NSProgress (fractionCompleted /
/// byte counts) on the main thread so SwiftUI text refreshes live — a bare
/// `Progress` held in a struct is not observed by SwiftUI for Text purposes.
final class DownloadProgressObserver: ObservableObject {
    @Published var fraction: Double
    @Published var completed: Int64
    @Published var total: Int64
    private var observation: NSKeyValueObservation?

    init(progress: Progress) {
        fraction = progress.fractionCompleted
        completed = progress.completedUnitCount
        total = progress.totalUnitCount
        // fractionCompleted changes whenever completed/total unit counts do,
        // so one observation covers all three published values.
        observation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.fraction = p.fractionCompleted
                self?.completed = p.completedUnitCount
                self?.total = p.totalUnitCount
            }
        }
    }
}

/// [T-ios-webview-error-ui] Observes the manager's `loadError` and renders the
/// shared Safari-style overlay (with Retry) over the agent browser's blank
/// page. Split into its own `@ObservedObject` view so a `loadError` change
/// actually re-renders — the parent reads `manager` via a computed property and
/// wouldn't otherwise observe it.
private struct BrowserLoadErrorOverlay: View {
    @ObservedObject var manager: BrowserUseManager

    var body: some View {
        if let err = manager.loadError {
            WebLoadErrorOverlay(error: err) { manager.retryFailedLoad() }
        }
    }
}
