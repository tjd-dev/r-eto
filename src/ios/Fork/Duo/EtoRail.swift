import SwiftUI

/// One window's handoff from the thread list to its main composer.
@MainActor
final class EtoRailState: ObservableObject {
    @Published var dismissKeyboard = false
    weak var visibleWalkie: EtoWalkie?
    var openBoardFor: String?
    var draft: (id: String, text: String)?

    func takeDraft(for id: String?) -> String? {
        guard let draft, draft.id == id else { return nil }
        self.draft = nil
        return draft.text
    }
    private var pending: (thread: String, text: String, expires: Date)?
    private var expiry: Task<Void, Never>?

    func submit(_ text: String, to thread: String) {
        guard EtoMainChat.shared.openId == thread, !SessionLockStore.shared.isVisuallyLocked(thread) else { return }
        guard pending == nil else { reportUnsent(); return }
        pending = (thread, text, Date().addingTimeInterval(30))
        expiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.discard(for: thread)
        }
        EtoThreads.open(thread)
    }

    func deliver(to thread: String?, actions: ComposerActionChannel) {
        guard let message = pending, thread == message.thread else { return }
        expiry?.cancel()
        pending = nil
        guard message.expires > Date(), EtoMainChat.shared.isMain(thread),
              !SessionLockStore.shared.isVisuallyLocked(message.thread),
              actions.send(.walkieMessage(message.text)) else { reportUnsent(); return }
    }

    func discard(for thread: String?) {
        guard let pending, pending.thread == thread else { return }
        expiry?.cancel()
        self.pending = nil
        reportUnsent()
    }

    private func reportUnsent() {
        MinisToast.show(AppLocalized("Voice message wasn’t sent"), systemImage: "mic.slash")
    }
}

struct EtoRailDestinations: View {
    let browser: EtoBrowser
    var home = false
    var tools: AnyView?
    @State private var todos = false
    @State private var library = false

    var body: some View {
        Menu {
            Button {
                if browser.isPresented { browser.close() }
                if home || browser.visibleChat == nil { EtoThreads.open(EtoMainChat.shared.openId) }
            } label: { Label("Chat", systemImage: "bubble.left") }
            Button {
                if !browser.isPresented {
                    if let vm = browser.visibleChat,
                       !SessionLockStore.shared.isVisuallyLocked(vm.sessionId ?? vm.draftId ?? "") {
                        browser.open(vm)
                    } else {
                        browser.openStandalone()
                    }
                }
            } label: { Label("Browser", systemImage: "globe") }
            .disabled(browser.isPresented)
            Button { library = true } label: { Label("Library", systemImage: "books.vertical") }
            Button { todos = true } label: { Label("Todo List", systemImage: "checklist") }
            Button {
                if browser.isPresented { browser.close() }
                if home || browser.visibleChat == nil {
                    let id = EtoMainChat.shared.openId
                    browser.rail.openBoardFor = id
                    EtoThreads.open(id)
                } else if browser.chatActions?.send(.openBoard) != true {
                    MinisToast.show(AppLocalized("Open an unlocked local chat first"), systemImage: "lock")
                }
            } label: { Label("Test Mode", systemImage: "rectangle.split.3x3") }
            if let tools { Divider(); tools }
        } label: {
            Label("Chat, Browser, Todo List", systemImage: home ? "ellipsis" : (browser.isPresented ? "globe" : "square.grid.2x2"))
        }
        .accessibilityIdentifier("eto.destinations")
        .sheet(isPresented: $library) { EtoLibraryView() }
        .sheet(isPresented: $todos) { EtoTodoList() }
    }
}

/// Only native buttons move into Duo's system rail. A custom toolbar view
/// would land in the middle of the bottom edge, over the composer.
struct EtoRailWalkie: View {
    let browser: EtoBrowser
    var home = false

    var body: some View {
        Button {
            if home || browser.visibleChat == nil { EtoThreads.open(EtoMainChat.shared.openId) }
            else { browser.chatActions?.send(.toggleWalkie) }
        } label: {
            Label("Walkie-Talkie", systemImage: "waveform")
        }
        .accessibilityIdentifier(home ? "eto.home.walkie" : "eto.chat.walkie")
        .accessibilityHint("Hold to talk. Release to send or slide up to cancel.")
    }
}

/// Restrict the window recognizer to touches on our native bar item.
/// Short taps and VoiceOver activation still belong to the button.
struct EtoRailHold: UIViewRepresentable {
    let browser: EtoBrowser

    func makeUIView(context: Context) -> Observer {
        let observer = Observer()
        observer.browser = browser
        observer.isUserInteractionEnabled = false
        return observer
    }

    func updateUIView(_ view: Observer, context: Context) { view.browser = browser }

    final class Observer: UIView, UIGestureRecognizerDelegate {
        weak var browser: EtoBrowser?
        private let listWalkie = EtoWalkie()
        private weak var activeWalkie: EtoWalkie?
        private var actions = ComposerActionChannel()
        private var home = false
        private var origin = CGPoint.zero
        private var pill: UIHostingController<EtoRecordingPill>?
        private lazy var hold: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handle))
            gesture.minimumPressDuration = 0.16
            gesture.allowableMovement = 25
            gesture.delegate = self
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            hold.view?.removeGestureRecognizer(hold)
            activeWalkie?.cancel()
            activeWalkie = nil
            pill?.view.removeFromSuperview()
            pill = nil
            window?.addGestureRecognizer(hold)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard touch.type == .direct, activeWalkie == nil else { return false }
            var view = touch.view
            while let item = view {
                if item.accessibilityIdentifier == "eto.chat.walkie" || item.accessibilityIdentifier == "eto.home.walkie" {
                    home = item.accessibilityIdentifier == "eto.home.walkie"
                    origin = touch.location(in: window)
                    return true
                }
                view = item.superview
            }
            return false
        }

        @objc private func handle(_ gesture: UILongPressGestureRecognizer) {
            guard let browser, let window else { return }
            switch gesture.state {
            case .began:
                let chat = home ? nil : browser.rail.visibleWalkie
                let walkie = chat ?? listWalkie
                guard walkie.phase == .idle else { return }
                // Keep the original destination alive through transcription.
                // A subsequent hold may belong to a different thread.
                actions = ComposerActionChannel()
                prepare(browser)
                guard walkie.beginPress(actions, alreadyHeld: true) else {
                    MinisToast.show(AppLocalized("Walkie-Talkie unavailable"), systemImage: "mic.slash")
                    return
                }
                guard walkie.listening else { return }
                activeWalkie = walkie
                if chat != nil, actions.send(.presentWalkie) { return }
                pill?.view.removeFromSuperview()
                let host = UIHostingController(rootView: EtoRecordingPill(walkie: walkie))
                host.view.backgroundColor = .clear
                host.view.isUserInteractionEnabled = false
                host.view.frame = CGRect(x: min(window.bounds.width - 128, max(8, origin.x - 94)),
                                         y: min(window.bounds.height - 52, max(8, origin.y - 22)), width: 120, height: 44)
                window.addSubview(host.view)
                pill = host
            case .changed:
                if gesture.location(in: window).y < origin.y - 56 { activeWalkie?.cancel() }
            case .ended:
                _ = activeWalkie?.endPress(actions)
                activeWalkie = nil
            default:
                activeWalkie?.cancel()
                activeWalkie = nil
            }
        }

        private func prepare(_ browser: EtoBrowser) {
            let thread = EtoMainChat.shared.openId
            let home = self.home || browser.visibleChat == nil
            let target = browser.chatActions
            actions.handler = { [weak browser, weak target, home] action in
                guard let browser else { return false }
                if !home {
                    let sent = target != nil && browser.chatActions === target && target?.send(action) == true
                    if case .walkieMessage = action, !sent {
                        MinisToast.show(AppLocalized("Voice message wasn’t sent"), systemImage: "mic.slash")
                    }
                    return sent
                }
                guard thread == EtoMainChat.shared.openId, !SessionLockStore.shared.isVisuallyLocked(thread) else {
                    if case .walkieMessage = action {
                        MinisToast.show(AppLocalized("Voice message wasn’t sent"), systemImage: "mic.slash")
                    }
                    return false
                }
                switch action {
                case .walkieAvailable: return true
                case .walkieMessage(let text): browser.rail.submit(text, to: thread); return true
                default: return false
                }
            }
        }
    }
}

private struct EtoRecordingPill: View {
    @ObservedObject var walkie: EtoWalkie
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            if walkie.listening || walkie.phase == .transcribing {
                HStack(spacing: 12) {
                    if walkie.listening { EtoMiniWave(meter: walkie.meter) }
                    else { ProgressView().controlSize(.small) }
                    Image(systemName: "mic.fill")
                }
                .frame(width: 120, height: 44)
                .background(.regularMaterial, in: Capsule())
                .transition(reduced ? .opacity : .scale(scale: 0.5, anchor: .trailing).combined(with: .opacity))
            }
        }
        .animation(reduced ? nil : .snappy(duration: 0.22), value: walkie.listening)
    }
}

private struct EtoMiniWave: View {
    @ObservedObject var meter: EtoWalkieMeter
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<9, id: \.self) { i in
                let level = meter.levels[EtoWalkieMeter.count - 17 + 2 * i].magnitude
                Capsule().frame(width: 3, height: 4 + 23 * min(1, level))
            }
        }
        .foregroundStyle(EtoPalette.accentColor)
        .frame(height: 30)
    }
}

struct EtoRailBack: View {
    @ObservedObject var rail: EtoRailState
    let browser: EtoBrowser
    let title: LocalizedStringKey
    let back: () -> Void
    var body: some View {
        EtoTurningBack(down: rail.dismissKeyboard, title: title) {
            if rail.dismissKeyboard { browser.chatActions?.send(.back) }
            else { back() }
        }
    }
}

/// Duo extracts a native bar item from a plain Label. Rotating the SwiftUI
/// view itself would detach it from the rail, so animate its template image.
struct EtoTurningBack: View {
    let down: Bool
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        TurningItem(progress: down ? 1 : 0, rtl: direction == .rightToLeft,
                    title: down ? "Dismiss Keyboard" : title, action: action)
            .animation(reduced ? nil : .easeInOut(duration: 0.24), value: down)
    }

    private struct TurningItem: View, Animatable {
        var progress: Double
        let rtl: Bool
        let title: LocalizedStringKey
        let action: () -> Void
        var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        var body: some View {
            Button(action: action) {
                Label { Text(title) } icon: { Image(uiImage: icon) }
            }
        }

        private var icon: UIImage {
            let config = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            let glyph = UIImage(systemName: rtl ? "chevron.right" : "chevron.left", withConfiguration: config)
            return UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { context in
                guard let glyph else { return }
                context.cgContext.translateBy(x: 13, y: 13)
                context.cgContext.rotate(by: progress * (rtl ? 1 : -1) * .pi / 2)
                glyph.draw(at: CGPoint(x: -glyph.size.width / 2, y: -glyph.size.height / 2))
            }.withRenderingMode(.alwaysTemplate)
        }
    }
}
