// Eto's thread switcher and the main chat row in the thread list.
import SwiftUI

/// Keep recent threads one tap away without a permanent row above the chat.
struct EtoThreadMenu: View {
    let title: String
    let canEdit: Bool
    let compact: Bool
    var sprite: EtoConversationSprite? = nil
    var spriteSize: CGFloat = 46
    @Environment(\.etoBrowser) private var browser
    let edit: () -> Void
    @ObservedObject private var main = EtoMainChat.shared
    @ObservedObject private var activity = SessionActivityTracker.shared
    @ObservedObject private var badges = SessionBadgeStore.shared
    @ObservedObject private var locks = SessionLockStore.shared

    var body: some View {
        Menu {
            Button {
                NotificationCenter.default.post(name: .newChatRequested, object: nil)
            } label: {
                Label("New Thread", systemImage: "square.and.pencil")
            }
            if let browser {
                Button { browser.chatActions?.send(.openBoard) } label: {
                    Label("Test Mode", systemImage: "rectangle.split.3x3")
                }
            }
            if canEdit {
                Button(action: edit) { Label("Edit Session", systemImage: "pencil") }
            }
            if !main.threads.isEmpty {
                Section("Threads") {
                    ForEach(main.threads.prefix(12)) { thread in
                        let running = activity.isActive(thread.id)
                        let unread = badges.hasUnread(for: thread.id)
                        Button { EtoThreads.open(thread.id) } label: {
                            Label(name(of: thread, running: running),
                                  systemImage: running ? "ellipsis.circle" : unread ? "circle.fill" : "bubble.left")
                        }
                        .accessibilityValue(running ? AppLocalized("Working") : unread ? AppLocalized("Unread") : "")
                    }
                }
            }
        } label: {
            if let sprite {
                sprite.frame(width: spriteSize, height: spriteSize).padding(7).contentShape(Circle())
            } else {
                HStack(spacing: 5) {
                    Text(verbatim: title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(.secondary)
                }
                .frame(minHeight: compact ? 22 : 44)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(title), \(AppLocalized("Threads"))"))
    }

    private func name(of thread: ChatSession, running: Bool) -> String {
        if locks.isVisuallyLocked(thread.id) { return AppLocalized("Locked") }
        if let title = thread.title, !title.isEmpty { return title }
        if let line = thread.lastMessage, !line.isEmpty { return String(line.prefix(80)) }
        return running ? AppLocalized("Working") : AppLocalized("New Thread")
    }
}

// MARK: - Row above the thread list

struct EtoMainChatRow: View {
    let name: String
    let selected: Bool
    let snippet: String?
    let searching: Bool
    let isHeader: Bool
    let syncEnabled: Bool

    @ObservedObject private var sync = ICloudSyncActivity.shared
    @State private var showSync = false
    @State private var pressing = false

    @ObservedObject private var main = EtoMainChat.shared
    @ObservedObject private var activity = SessionActivityTracker.shared
    @ObservedObject private var badges = SessionBadgeStore.shared
    @ObservedObject private var locks = SessionLockStore.shared
    @ObservedObject private var todos = EtoTodos.shared

    var body: some View {
        let locked = locks.isVisuallyLocked(main.openId)
        let work = locked ? [] : EtoTask.rows(parent: main.openId)
        let active = work.first(where: { $0.working })
        let running = activity.isActive(main.openId) || active != nil
        let unread = main.sessionId.map { badges.hasUnread(for: $0) } ?? false
        VStack(spacing: 4) {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                let greeting = greeting(at: tick.date)
                let detail = subtitle(locked: locked, active: active, running: running)
                Button { EtoThreads.open(main.openId) } label: {
                    EtoGreetingLabel(title: greeting.title, subtitle: detail, leading: greeting.leading,
                                     trailing: greeting.trailing, isHeader: isHeader, running: running,
                                     selected: selected, unread: unread, syncing: showSync, pressing: pressing)
                }
                .buttonStyle(EtoGreetingPress(pressing: $pressing))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: name) + Text(", ") + Text(greeting.title))
                .accessibilityValue(detail + (unread ? Text(", ") + Text("Unread") : Text(""))
                    + (showSync ? Text(", ") + Text("iCloud Sync") + Text(", ") + Text("Syncing...") : Text("")))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            if isHeader { NetworkStatusBadges() }
            if !locked && !searching {
                EtoTodoPreview(showsList: !isHeader, work: work)
                EtoDreamRow()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, isHeader ? 0 : 8)
        .task(id: syncEnabled && sync.isActive) {
            // Avoid flashing the glow for brief checks with no changes.
            let busy = syncEnabled && sync.isActive
            if busy { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled else { return }
            showSync = busy
        }
        .task(id: locked ? nil : main.sessionId) {
            guard !locked, let id = main.sessionId else { return }
            let store = SubAgentTerminationStore.shared
            let missing = store.tasks(parent: id).filter { $0.taskTitle == nil }.map(\.sessionId)
            guard !missing.isEmpty else { return }
            let titles = await ChatStore.shared.etoTaskTitles(missing, parent: id)
            if !Task.isCancelled { store.restoreTaskTitles(titles, parent: id) }
        }
    }

    private func greeting(at date: Date) -> (title: LocalizedStringKey, leading: EtoPaint, trailing: EtoPaint) {
        let paints = EtoGlow.paints(at: date)
        let title: LocalizedStringKey = switch Calendar.current.component(.hour, from: date) {
        case 5..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
        return (title, paints.leading, paints.trailing)
    }

    private func subtitle(locked: Bool, active: EtoTask?, running: Bool) -> Text {
        if locked { return Text("Locked") }
        if let snippet { return Text(verbatim: snippet) }
        if let active { return Text("Working on \(active.title)") }
        if running { return Text("\(name) is thinking…") }
        return Text("What’s on your mind?")
    }
}

private struct EtoGreetingPress: ButtonStyle {
    @Binding var pressing: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onChange(of: configuration.isPressed) { _, down in pressing = down }
    }
}

private struct EtoGreetingLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.layoutDirection) private var direction
    let title: LocalizedStringKey
    let subtitle: Text
    let leading, trailing: EtoPaint
    let isHeader, running, selected, unread, syncing: Bool

    let pressing: Bool
    var body: some View {
        HStack(spacing: 8) {
            EtoBlobSprite(activity: running ? .working : .idle)
                .frame(width: 62, height: 62)
                .padding(.trailing, 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                subtitle.font(.subheadline).foregroundStyle(.primary.opacity(0.78)).lineLimit(2)
            }
            .padding(.top, isHeader ? 10 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Share one column so syncing never reflows the greeting.
            VStack(spacing: 6) {
                if unread {
                    Circle().fill(Color.accentColor).frame(width: 9, height: 9)
                }
                if syncing {
                    Image(systemName: "arrow.triangle.2.circlepath.icloud")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20)
            .accessibilityHidden(true)
            Image(systemName: "chevron.forward").font(.caption.bold())
                .rotationEffect(.degrees(pressing || selected ? (direction == .rightToLeft ? -90 : 90) : 0))
                .animation(reduced ? nil : .snappy(duration: 0.22), value: pressing || selected)
                .foregroundStyle(selected ? Color.accentColor : .secondary).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, isHeader ? 28 : 16)
        .padding(.bottom, isHeader ? 0 : 16)
        .background {
            EtoGreetingGlow(leading: leading, trailing: trailing, isHeader: isHeader, syncing: syncing)
                .padding(.horizontal, -14)
                .padding(.top, isHeader ? -85 : -24)
                .padding(.bottom, isHeader ? -138 : -42)
                .padding(.trailing, isHeader ? -90 : 0)
        }
        .contentShape(Rectangle())
    }
}

/// Keep the animation local so the greeting and task rows only update when their data changes.
private struct EtoGreetingGlow: View {
    let leading, trailing: EtoPaint
    let isHeader, syncing: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.scenePhase) private var scene

    var body: some View {
        if !opaque {
            let still = reduceMotion || scene != .active
            TimelineView(.animation(minimumInterval: 1 / 24, paused: still)) { tick in
                let phase = still ? 0 : tick.date.timeIntervalSinceReferenceDate * 0.45
                // On the vertical bar keep the brightest light behind the orb.
                let first = isHeader
                    ? UnitPoint(x: 0.19 + 0.06 * sin(phase), y: 0.46 + 0.08 * cos(phase))
                    : UnitPoint(x: 0.34 + 0.27 * sin(phase), y: 0.5 + 0.25 * cos(phase))
                let second = isHeader
                    ? UnitPoint(x: 0.62 + 0.06 * cos(phase), y: 0.42 - 0.12 * sin(phase))
                    : UnitPoint(x: 0.70 + 0.25 * cos(phase), y: 0.5 - 0.22 * sin(phase))
                ZStack {
                    RadialGradient(colors: [EtoGlow.color(leading).opacity(0.38), .clear],
                                   center: first, startRadius: 0, endRadius: (isHeader ? 225 : 152) + 22 * cos(phase))
                    RadialGradient(colors: [EtoGlow.color(trailing).opacity(0.28), .clear],
                                   center: second, startRadius: 0, endRadius: (isHeader ? 264 : 148) + 20 * sin(phase))
                    if syncing {
                        RadialGradient(colors: [.cyan.opacity(0.42), .blue.opacity(0.30), .clear],
                                       center: UnitPoint(x: 0.48 + 0.32 * sin(phase * 4), y: 0.55),
                                       startRadius: 0, endRadius: 168)
                    }
                }
                .animation(still ? nil : .easeInOut(duration: 0.35), value: syncing)
                .mask(LinearGradient(colors: [.clear, .black, .black, .clear],
                                     startPoint: .top, endPoint: .bottom))
                .blur(radius: 10)
            }
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Opening

enum EtoThreads {
    /// A worker belongs in its parent’s transcript sheet, never in the sidebar.
    @MainActor
    static func openSource(_ id: String, from parent: String?) async {
        guard let thread = await ChatStore.shared.getSession(id) else { return }
        guard let owner = thread.parentSessionId else { return open(id) }
        guard owner == parent, !SessionLockStore.shared.isLocked(id) else { return }
        NotificationCenter.default.post(name: .openHelperSheet, object: nil, userInfo: [
            "parentSessionId": owner, "childSessionId": id, "title": thread.title ?? ""
        ])
    }

    /// The route notifications and links use, so there is one way in.
    @MainActor
    static func open(_ id: String) {
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": id])
    }
}

extension ContentView {
    /// [fork-threads] One column: the main chat sits under every thread opened
    /// from it, from a notification or from a link, so Back leads to Eto.
    func openOverMainChat(_ id: String) {
        let main = EtoMainChat.shared
        guard !main.isMain(id) else { return switchToSession(id, animated: true) }
        searchFocused = false
        let mainIsOnScreen = navigationPath.count == 1 && main.isMain(currentStackSessionId)
        if mainIsOnScreen {
            var next = navigationPath
            next.append(id)
            commitNavigationPath(next, animated: UIApplication.shared.applicationState == .active, target: id)
        } else {
            commitNavigationPath(NavigationPath([main.openId, id]), target: id)
        }
        currentStackSessionId = id
    }

    /// [fork-threads] Whether first-run setup owns the list: no model to chat with.
    var etoShowsOnboarding: Bool {
        providerStore.modelGroups.isEmpty && !EtoBundledKey.isPending
            && EtoMainChat.shared.sessionId == nil && sessions.isEmpty
    }

    private var etoShowsMainRow: Bool {
        guard !isSelecting, !etoShowsOnboarding else { return false }
        guard let ids = searchMatchedIds else { return true }
        return EtoMainChat.shared.sessionId.map(ids.contains) ?? false
    }

    /// In the vertical bar layout the greeting takes the place of the principal title.
    var etoGreetingIsHeader: Bool { homeUsesVerticalBar && etoShowsMainRow }

    /// [fork-threads] First row of the list in both layouts.
    func etoMainRow() -> AnyView {
        guard etoShowsMainRow else { return AnyView(EmptyView()) }
        let main = EtoMainChat.shared
        let selected = isWideLayout && (main.isMain(selectedSessionId) || (main.sessionId.map(isSessionHighlighted) ?? false))
        let snippet = isSearching ? main.sessionId.flatMap { searchMatchSnippets[$0] } : nil
        return AnyView(
            EtoMainChatRow(name: soulName, selected: selected, snippet: snippet, searching: isSearching,
                           isHeader: homeUsesVerticalBar, syncEnabled: iCloudSyncEnabled)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .modifier(SelectionDisabledIfAvailable())
        )
    }

    /// The task list owns the space below the greeting, even before the first thread.
    @ViewBuilder
    var etoEmptyList: some View {
        if etoShowsOnboarding { emptyState }
        else if !isSelecting && !searchFocused {
            VStack(spacing: 6) {
                Text("No other chats yet").font(.headline)
                Text("Start a chat below and it’ll appear here.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)
            .allowsHitTesting(false)
        }
    }
}

extension AIChatView {
    /// [fork-threads] Eto's name heads the main chat only; a thread without a
    /// title yet says what it is.
    var etoUntitledThread: String? {
        EtoMainChat.shared.isMain(vm.sessionId ?? draftId) ? nil : AppLocalized("New Thread")
    }
}

// Older child records tracked run state only. Fetch their existing titles
// on the database actor without loading the transcripts.
extension ChatStore {
    func etoTaskTitles(_ ids: [String], parent: String) -> [String: String] {
        var result = [String: String]()
        for id in ids {
            guard let child = getSession(id), child.parentSessionId == parent,
                  let title = child.title else { continue }
            result[id] = AgentJobRegistry.stripChildSessionTitlePrefix(title)
        }
        return result
    }
}
