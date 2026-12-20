import SwiftUI

/// One presentation per window. A size-class change can rebuild the chat
/// while the browser is open, but must never allocate another pool of tabs.
@MainActor
final class EtoBrowser: ObservableObject {
    // The list's own pool is independent of any thread, including a locked
    // or recently closed chat. It gets the same canvas, without a chat tab.
    private enum Presentation {
        case standalone
        case chat(AIChatViewModel)
    }
    @Published private var presentation: Presentation?
    var isPresented: Bool { presentation != nil }
    var owner: AIChatViewModel? {
        guard case let .chat(chat) = presentation else { return nil }
        return chat
    }
    weak var visibleChat: AIChatViewModel?
    var isWide = false

    // Before the first message, an empty draft has no cached chat to keep
    // its tabs alive while the compact stack is back on the list.
    private var draftTabs: (id: String, pool: BrowserTabPool)?

    func keepDraftTabsForList() {
        guard let owner, owner.sessionId == nil, let id = owner.draftId,
              id == EtoMainChat.shared.draftId, !owner.hasUnsentDraft else { return }
        draftTabs = (id, owner.browserTabPool)
    }

    func restoreDraftTabs(to chat: AIChatViewModel) {
        guard let saved = draftTabs, chat.draftId == saved.id else { return }
        draftTabs = nil
        guard chat.sessionId == nil, saved.pool.sessionId == nil,
              chat.browserTabPool.tabs.isEmpty else { return }
        chat.browserTabPool = saved.pool
        chat.objectWillChange.send()
    }

    func open(_ chat: AIChatViewModel) {
        guard owner !== chat else { return }
        close()
        presentation = .chat(chat)
    }

    func openStandalone() {
        close()
        presentation = .standalone
    }

    func close() {
        guard isPresented else { return }
        if let owner, owner.browserTakeoverActive { owner.resumeFromBrowserTakeover() }
        presentation = nil
    }

    func select(_ id: String?) {
        if let owner, let id, id == owner.sessionId || id == owner.draftId { return }
        close()
    }

    /// The canvas borrows the sidebar's space. Do not persist a temporary
    /// collapse, or let a late split-view update overwrite the restored state.
    func columns(_ saved: Binding<NavigationSplitViewVisibility>) -> Binding<NavigationSplitViewVisibility> {
        guard isPresented else { return saved }
        return Binding(get: { .detailOnly }, set: { [weak self] visibility in
            guard let self, self.isPresented, visibility != .detailOnly,
                  UIApplication.shared.applicationState == .active else { return }
            self.close()
            saved.wrappedValue = visibility
        })
    }
}

private struct EtoBrowserKey: EnvironmentKey {
    static let defaultValue: EtoBrowser? = nil
}

extension EnvironmentValues {
    var etoBrowser: EtoBrowser? {
        get { self[EtoBrowserKey.self] }
        set { self[EtoBrowserKey.self] = newValue }
    }
}

/// A native control in the split view's detail host, above the scrolling
/// transcript. The action follows the current window through size changes.
struct EtoSplitChatListButton: UIViewRepresentable {
    let showChatList: () -> Void

    final class Coordinator {
        var action: (() -> Void)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        let symbol = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        button.setImage(UIImage(systemName: "sidebar.leading", withConfiguration: symbol), for: .normal)
        button.tintColor = .label
        button.accessibilityLabel = AppLocalized("Chat List")
        button.accessibilityIdentifier = "browser.chatList"
        button.addAction(UIAction { [weak coordinator = context.coordinator] _ in
            coordinator?.action?()
        }, for: .primaryActionTriggered)
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.action = showChatList
    }
}

struct EtoBrowserPane: View {
    let chat: AIChatViewModel
    let close: () -> Void
    let switchThread: (String, Int) -> Void
    @State private var takeover = false

    var body: some View {
        BrowserSheetView(pool: chat.browserTabPool, isTakeoverActive: takeover,
                         onTakeover: { chat.browserTakeoverActive = true },
                         onHandBack: { chat.resumeFromBrowserTakeover() }, onClose: close,
                         switchThread: switchThread)
            .onReceive(chat.$browserTakeoverActive.removeDuplicates()) { takeover = $0 }
    }
}

extension ContentView {
    func showChatListFromBrowser() {
        if !isWideLayout { etoBrowser.keepDraftTabsForList() }
        etoBrowser.close()
        if isWideLayout {
            pendingBackgroundNavigation = nil
            let columns = Self.columnVisibilityBinding($storedColumnVisibility)
            withAnimation { columns.wrappedValue = .all }
        } else {
            // A thread can be several levels deep. Return to the list in one pop.
            commitNavigationPath(NavigationPath(), animated: true)
        }
    }

    func browserPane(_ chat: AIChatViewModel) -> some View {
        EtoBrowserPane(chat: chat, close: etoBrowser.close) { id, tabID in
            // Resolve again at selection time. A thread may have been
            // locked, deleted or evicted while the picker was visible.
            guard let target = EtoBrowserThreads.chat(id),
                  target.browserTabPool.tabs.contains(where: { $0.id == tabID }) else { return }
            let pool = target.browserTabPool
            guard (!pool.isAgentBrowsing && pool.agentActivities.isEmpty) || pool.selectedTabId == tabID else { return }
            pool.selectedTabId = tabID
            pool.touchActivity()
            etoBrowser.open(target)
            switchToSession(id)
        }
    }
}

@MainActor
enum EtoBrowserThreads {
    static func chat(_ id: String) -> AIChatViewModel? {
        let main = EtoMainChat.shared
        guard main.session?.id == id || main.threads.contains(where: { $0.id == id && !$0.isRemote && !$0.isChild }),
              !SessionLockStore.shared.isLocked(id),
              let chat = ViewModelCache.shared.peek(id), chat.sessionId == id else { return nil }
        return chat
    }
}

extension AIChatView {
    func openEtoLink(_ url: URL) {
        guard !titleIsVisuallyLocked else { return }
        let pool = vm.browserTabPool
        if etoBrowser?.isWide == true, !pool.isAgentBrowsing, pool.agentActivities.isEmpty {
            pool.openURL(url)
            openEtoBrowser()
        } else {
            withAnimation { safariURL = url }
        }
    }

    func openEtoBrowser() {
        guard !titleIsVisuallyLocked else { return }
        inputFocused = false
        if let etoBrowser {
            etoBrowser.open(vm)
        } else {
            showBrowserSheet = true
        }
    }

    // Observe the pool in a small child, so page activity does not invalidate
    // the whole transcript. A manual close lasts through this browsing run.
    struct BrowserActivity: View {
        @ObservedObject var pool: BrowserTabPool
        let open: () -> Void

        var body: some View {
            Color.clear.frame(width: 0, height: 0)
                .onChange(of: pool.isAgentBrowsing) { _, browsing in
                    if browsing { open() }
                }
        }
    }
}
