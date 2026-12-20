//
//  EtoMainChat.swift
//  Fork - one chat with Eto, and sub threads for separate tasks.
//
//  The main chat is an ordinary session whose `source` is "eto-main". It is
//  made once, by the first message sent in it, and the app opens to it. Every
//  other visible chat is one of its sub threads: its own session, so its own
//  context, files and running task. Nothing is migrated: chats from before
//  this are simply threads.
//
//  Upstream files hook in on lines tagged `[fork-threads]`.
//

import Foundation

@MainActor
final class EtoMainChat: ObservableObject {
    static let shared = EtoMainChat()

    /// The `source` of the main chat's row. iCloud does not carry that column,
    /// so each device has its own main chat; another device's is a thread here.
    static let source = "eto-main"
    private static let savedIdKey = "eto.mainChat.sessionId"

    /// The main chat's row; nil until something has been sent in it.
    @Published private(set) var session: ChatSession?
    /// Its id, also known before the first list load.
    @Published private(set) var sessionId: String?
    /// The sub threads, newest first.
    @Published private(set) var threads: [ChatSession] = []

    /// The draft the main chat is opened as until it has a row.
    private(set) var draftId = ContentView.makeNewSessionId()

    private init() {
        sessionId = UserDefaults.standard.string(forKey: Self.savedIdKey)
        // In one column the list waits for a chat's next update before it
        // reloads, so a thread Eto just opened would be missing until then.
        NotificationCenter.default.addObserver(forName: .sessionDidCreate, object: nil, queue: .main) { note in
            guard let id = note.object as? String else { return }
            Task { @MainActor in await EtoMainChat.shared.noteCreated(id) }
        }
    }

    private func noteCreated(_ id: String) async {
        guard let new = await ChatStore.shared.getSession(id), !new.isChild, !isMain(id),
              !threads.contains(where: { $0.id == id }) else { return }
        threads.insert(new, at: 0)
    }

    /// What to navigate to for the main chat.
    var openId: String { sessionId ?? draftId }

    func isMain(_ id: String?) -> Bool {
        guard let id else { return false }
        return id == sessionId || id == draftId
    }

    /// The main chat's draft got its row.
    func adopt(_ newSession: ChatSession) {
        session = newSession
        remember(newSession.id)
    }

    /// Takes the main chat out of a freshly loaded list and returns the sub
    /// threads. Should there ever be two marked rows, the older one wins.
    func split(_ all: [ChatSession]) -> [ChatSession] {
        let main = Self.pickMain(all)
        if let main {
            if main != session || main.lastMessage != session?.lastMessage { session = main }
            remember(main.id)
        } else if let missing = sessionId {
            forgetIfDeleted(missing)
        }
        let rest = all.filter { $0.id != main?.id }
        if rest != threads { threads = rest }
        return rest
    }

    nonisolated static func pickMain(_ all: [ChatSession]) -> ChatSession? {
        all.filter { $0.source == source && !$0.isRemote && !$0.isChild }
            .min { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    private func remember(_ id: String) {
        guard sessionId != id else { return }
        sessionId = id
        UserDefaults.standard.set(id, forKey: Self.savedIdKey)
    }

    /// The list had no main chat. It may have been read just before the row
    /// was written, so ask the store before starting over with a new draft.
    private func forgetIfDeleted(_ id: String) {
        Task {
            guard await !ChatStore.shared.sessionExists(id: id) else { return }
            forget([id])
        }
    }

    /// Deleted: the next message in the main chat makes a new one.
    func forget(_ deleted: Set<String>) {
        guard let id = sessionId, deleted.contains(id) else { return }
        session = nil
        sessionId = nil
        draftId = ContentView.makeNewSessionId()
        UserDefaults.standard.removeObject(forKey: Self.savedIdKey)
    }
}

// MARK: - What Eto is told

extension AIChatViewModel {
    /// [fork-threads] Routing details go at the end of the prompt so the
    /// cached prefix remains stable when a question is resolved.
    var etoThreadFragment: String {
        if etoChecklistAvailable { return etoChecklistContext + (isHelper ? "" : etoPendingQuestions) }
        guard helperConfig == nil, let sessionId else { return "" }
        let main = EtoMainChat.shared
        // Main-chat routing lives in etoCoordinatorPrompt. With agents off,
        // the ordinary tool loop handles work directly.
        if main.isMain(sessionId) { return etoPendingQuestions }
        guard let mainId = main.sessionId else { return "" }
        return "\n\nMain chat and sub threads: this chat is a sub thread for one task. "
            + "The person's main chat with you is session \(mainId), and its messages are not in your context. "
            + "If a request here depends on something said there, read it with `minis-sessions-cli messages --id \(mainId)`. "
            + "Stay on this thread's task, and when it is done end with a short result the person can act on."
    }
}
