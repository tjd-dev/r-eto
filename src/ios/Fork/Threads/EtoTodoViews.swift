import SwiftUI

/// All three surfaces use the same live sources. A draft stays with its own
/// request, even when a different thread resolves or a new question appears.
@MainActor
private struct EtoInbox: DynamicProperty {
    @ObservedObject var main = EtoMainChat.shared
    @ObservedObject var todos = EtoTodos.shared
    @ObservedObject var locks = SessionLockStore.shared
    @ObservedObject var center = UserAskCenter.shared

    var work: [EtoTask] {
        locks.isVisuallyLocked(main.openId) ? [] : EtoTask.rows(parent: main.openId)
    }

    func questions(in work: [EtoTask]) -> [EtoQuestion] {
        EtoQuestion.pending(work: work, asks: Array(center.asks.values)) { id in
            guard !locks.isVisuallyLocked(id) else { return nil }
            if main.isMain(id) { return AppLocalized("Main chat") }
            guard let chat = main.threads.first(where: { $0.id == id }), !chat.isRemote, !chat.isChild else { return nil }
            let title = chat.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return title.isEmpty ? AppLocalized("Untitled thread") : title
        }
    }
}

struct EtoTodoPreview: View {
    let work: [EtoTask]
    private var inbox = EtoInbox()
    @State private var expanded = false
    @State private var selected: EtoQuestion?

    var body: some View {
        let questions = inbox.questions(in: work)
        let count = questions.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: 0) {
            if let first = questions.first {
                Button { selected = first } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "questionmark.bubble.fill").foregroundStyle(.tint)
                        Text("Questions for you").font(.headline)
                        Spacer(minLength: 4)
                        if questions.count > 3 { Text("See All").font(.subheadline) }
                        Text(count, format: .number).font(.headline.monospacedDigit()).foregroundStyle(.tint)
                        Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 46).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Label("No questions waiting", systemImage: "checkmark.circle")
                    .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            }
            ForEach(questions.prefix(3)) { question in
                Button {
                    selected = question
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: question.title).font(.caption.weight(.medium))
                                .foregroundStyle(.secondary).lineLimit(1)
                            Text(verbatim: question.text).font(.subheadline).lineLimit(2)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "arrowshape.turn.up.left").foregroundStyle(.tint)
                    }
                    .padding(.vertical, 8).frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Answer this question")
            }
            Divider()
            Button { expanded = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                    Text("Eto’s list").font(.subheadline.weight(.medium))
                    Spacer()
                    if let first = work.first(where: { $0.working || $0.queued }) {
                        Text(first.status).font(.subheadline).foregroundStyle(.secondary)
                    } else if !inbox.todos.list.open.isEmpty {
                        Text(inbox.todos.list.open.count, format: .number).foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                }
                .frame(minHeight: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .sheet(isPresented: $expanded) { EtoTodoList() }
        .sheet(item: $selected) { EtoQuestionSheet(start: $0.id) }
    }
}

struct EtoChatTodoInset: ViewModifier {
    let visible: Bool
    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            if visible { EtoChatTodos() }
            content
        }
    }
}

private struct EtoChatTodos: View {
    private var inbox = EtoInbox()
    @State private var expanded = false
    @State private var answering = false

    var body: some View {
        let work = inbox.work
        let questions = inbox.questions(in: work)
        let count = questions.reduce(0) { $0 + $1.count }
        let active = work.first { $0.working || $0.queued }
        VStack(spacing: 0) {
            if !inbox.locks.isVisuallyLocked(inbox.main.openId),
               count > 0 || active != nil || !inbox.todos.list.open.isEmpty {
                Button {
                    if count > 0 { answering = true } else { expanded = true }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: count > 0 ? "questionmark.bubble.fill" : "checklist")
                            .foregroundStyle(.tint)
                        if count > 0 {
                            Text("Questions for you")
                            Spacer(minLength: 0)
                            Text(count, format: .number).monospacedDigit().foregroundStyle(.tint)
                        } else {
                            if let active {
                                Text(verbatim: active.status + " · " + active.title).lineLimit(1)
                            } else {
                                Text("Eto’s list")
                            }
                            Spacer(minLength: 0)
                        }
                        Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(.regularMaterial, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).padding(.bottom, 5)
            }
        }
        .sheet(isPresented: $expanded) { EtoTodoList() }
        .sheet(isPresented: $answering) { EtoQuestionSheet(start: nil) }
    }
}

private struct EtoQuestionSheet: View {
    let start: String?
    private var inbox = EtoInbox()
    @Environment(\.dismiss) private var dismiss
    @State private var thread: HelperSheetTarget?

    var body: some View {
        let questions = inbox.questions(in: inbox.work)
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if questions.isEmpty {
                            Label("All caught up", systemImage: "checkmark.circle")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                        }
                        ForEach(questions) { question in
                            VStack(alignment: .leading, spacing: 8) {
                                switch question.source {
                                case .worker(let task):
                                    Button {
                                        thread = HelperSheetTarget(id: task.id, title: task.title)
                                    } label: {
                                        HStack {
                                            Text(verbatim: question.title).lineLimit(2)
                                            Image(systemName: "chevron.forward").font(.caption.bold())
                                        }
                                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                                    }
                                    .accessibilityHint("Open task thread")
                                    Text(verbatim: question.text).fixedSize(horizontal: false, vertical: true)
                                    EtoThreadReply(task: task, parent: inbox.main.openId)
                                case .card(let ask):
                                    Text(verbatim: question.title).font(.subheadline.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    UserAskLiveCard(ask: ask)
                                }
                                if question.id != questions.last?.id { Divider().padding(.top, 8) }
                            }
                            .id(question.id)
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .onAppear { if let start { proxy.scrollTo(start, anchor: .top) } }
            }
            .navigationTitle("Questions for you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $thread) { HelperTranscriptPage(target: $0).helperTranscriptSheetStyle() }
        }
    }
}

private struct EtoTodoList: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var todos = EtoTodos.shared
    @ObservedObject private var main = EtoMainChat.shared
    @ObservedObject private var locks = SessionLockStore.shared
    @State private var draft = ""
    @State private var error: String?
    @State private var thread: HelperSheetTarget?
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            List {
                if !locks.isVisuallyLocked(main.openId) {
                    let work = EtoTask.rows(parent: main.openId)
                    Section {
                        HStack {
                            TextField("Add a task for Eto", text: $draft)
                                .focused($editing).submitLabel(.done).onSubmit(add)
                            Button(action: add) {
                                Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44)
                            }
                            .buttonStyle(.borderless).accessibilityLabel("Add task for Eto")
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                        items(todos.list.open)
                    } header: { Text("To-dos for Eto") }
                      footer: { Text("Eto remembers these tasks in your main chat. To-dos don’t set alarms.") }
                    tasks("Underway", work.filter { $0.working || $0.queued })
                    tasks("Recent threads", work.filter { $0.priority == 3 })
                    let done = todos.list.items.filter(\.done)
                    if !done.isEmpty {
                        Section("Completed") { items(done) }
                    }
                }
            }
            .navigationTitle("Eto’s list")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $thread) { HelperTranscriptPage(target: $0).helperTranscriptSheetStyle() }
            .onAppear { editing = todos.list.items.isEmpty && EtoTask.rows(parent: main.openId).isEmpty }
        }
    }

    @ViewBuilder private func tasks(_ title: LocalizedStringKey, _ rows: [EtoTask]) -> some View {
        if !rows.isEmpty {
            Section(title) {
                ForEach(rows) { EtoTaskButton(task: $0, thread: $thread) }
            }
        }
    }

    private func items(_ rows: [EtoChecklist.Item]) -> some View {
        ForEach(rows) { item in
            EtoTodoButton(item: item)
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        var next = todos.list
                        next.items.removeAll { $0.id == item.id }
                        save(next)
                    }
                }
        }
    }

    private func add() {
        var next = todos.list
        let key = EtoChecklist.key(EtoChecklist.title(draft))
        let completed = next.items.contains { $0.done && EtoChecklist.key($0.text) == key }
        guard next.update(completed ? "reopen" : "add", lines: draft) else {
            error = AppLocalized("Use up to 200 characters per item and keep at most 50 items open.")
            return
        }
        save(next)
        if error == nil { draft = "" }
    }

    private func save(_ next: EtoChecklist) {
        do { try todos.save(next); error = nil }
        catch { self.error = AppLocalized("Couldn’t save your changes. Try again.") }
    }
}

private struct EtoTodoButton: View {
    let item: EtoChecklist.Item
    @State private var failed = false

    var body: some View {
        Button {
            let todos = EtoTodos.shared
            var next = todos.list
            guard let index = next.items.firstIndex(where: { $0.id == item.id }) else { return }
            guard next.update(next.items[index].done ? "reopen" : "complete", lines: next.items[index].text) else {
                failed = true
                return
            }
            do { try todos.save(next) } catch { failed = true }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(item.done ? Color.accentColor : .secondary)
                Text(verbatim: item.text).strikethrough(item.done).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: item.text))
        .accessibilityValue(item.done ? Text("Completed") : Text("Open"))
        .alert("Couldn’t save your changes", isPresented: $failed) { Button("OK") {} }
    }
}

private struct EtoTaskButton: View {
    let task: EtoTask
    @Binding var thread: HelperSheetTarget?

    var body: some View {
        Button {
            thread = HelperSheetTarget(id: task.id, title: task.title)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: task.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    Text(verbatim: task.detail).font(.subheadline).lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let list = task.run?.checklist, !list.items.isEmpty {
                    Text("\(list.items.count - list.open.count)/\(list.items.count)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                if task.run != nil {
                    Image(systemName: "chevron.forward")
                        .font(.caption.bold()).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 7).frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(task.run == nil)
        .accessibilityHint("Open task thread")
    }

    private var symbol: String {
        if task.queued { return "clock" }
        if task.working { return "ellipsis.circle" }
        if task.finished { return "checkmark.circle" }
        return task.run?.reason == .cancelled ? "xmark.circle" : "exclamationmark.circle"
    }
}

/// The same actions as a steer or resume in the main chat, with the exact
/// child and job bound to the visible thread instead of inferred from prose.
struct EtoThreadActions: View {
    let child: String
    @ObservedObject private var todos = EtoTodos.shared
    @ObservedObject private var locks = SessionLockStore.shared
    @State private var expanded = false

    var body: some View {
        if let parent = EtoMainChat.shared.sessionId, !locks.isVisuallyLocked(parent),
           let task = EtoTask.rows(parent: parent).first(where: { $0.id == child }), let run = task.run {
            VStack(alignment: .leading, spacing: 8) {
                if let list = run.checklist, !list.items.isEmpty {
                    DisclosureGroup(isExpanded: $expanded) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(list.items) { step in
                                    Label(step.text, systemImage: step.done ? "checkmark.circle.fill" : "circle")
                                        .strikethrough(step.done)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(maxHeight: 130)
                    } label: {
                        Text("\(task.status) · \(list.items.count - list.open.count) of \(list.items.count) steps")
                    }
                    .font(.subheadline)
                }
                if task.needsReply { Text(verbatim: task.detail).font(.subheadline.weight(.medium)).lineLimit(3) }
                if task.queued || run.questionState == .reviewing {
                    Text(verbatim: task.status).font(.footnote).foregroundStyle(.secondary)
                } else {
                    EtoThreadReply(task: task, parent: parent).id(run.jobId)
                }
            }
            .padding(.horizontal).padding(.vertical, 8).background(.regularMaterial)
        }
    }
}

/// Reuse the exact thread routing and stale-run checks in the inbox.
private struct EtoThreadReply: View {
    let task: EtoTask
    let parent: String
    @ObservedObject private var locks = SessionLockStore.shared
    @State private var draft = ""
    @FocusState private var composing: Bool
    @State private var sending = false
    @State private var feedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(task.needsReply ? "Your answer" : "Send a follow-up", text: $draft, axis: .vertical)
                    .focused($composing).lineLimit(1...4).padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 20))
                Button {
                    guard let job = task.run?.jobId, !sending else { return }
                    sending = true
                    Task { await submit(task, parent: parent, job: job) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Send to this thread")
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.disabled(sending)
            if let feedback { Text(feedback).font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private func submit(_ task: EtoTask, parent: String, job: String) async {
        let child = task.id
        defer { sending = false }
        let message = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        feedback = nil
        let changed = AppLocalized("This thread changed. Review it before sending again.")
        guard await ChatStore.shared.sessionExists(id: parent) else { feedback = changed; return }
        let (vm, fresh) = ViewModelCache.shared.getOrCreate(for: parent)
        if fresh { await vm.loadSession() }
        guard !locks.isVisuallyLocked(parent), EtoMainChat.shared.sessionId == parent,
              let current = EtoTask.rows(parent: parent).first(where: { $0.id == child }),
              current.run?.jobId == job, current.working == task.working, !current.queued,
              current.needsReply == task.needsReply, !message.isEmpty else { feedback = changed; return }
        if task.working {
            guard vm.executeAgentStatus(args: ["action": "steer", "job_id": job, "message": message]).success else { feedback = changed; return }
            AgentJobRegistry.shared.jobs[job]?.userThreadReplies.append(message)
            feedback = AppLocalized("Queued for the next step.")
        } else {
            if let reason = await vm.resumeInterruptedHelper(childSessionId: child, ask: ResumeAsk(message: message, fromThread: true)) {
                feedback = reason
                return
            }
            feedback = nil
        }
        composing = false
        draft = ""
    }
}
