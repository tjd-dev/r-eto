import SwiftUI

struct EtoLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = EtoLibrary.shared
    @ObservedObject private var locks = SessionLockStore.shared
    @AppStorage(EtoLibrary.dreamingKey) private var dreaming = true
    @AppStorage(EtoLibrary.filesKey) private var autoFiles = true
    @State private var query = ""
    @State private var files = false
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                Picker("Library", selection: $files) {
                    Text("Memories").tag(false)
                    Text("Files").tag(true)
                }.pickerStyle(.segmented).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                let entries = library.index?.search(query, excluding: locks.lockedSessionIds).filter {
                    ($0.kind == .file) == files
                } ?? []
                if entries.isEmpty {
                    ContentUnavailableView(query.isEmpty ? (files ? "No files yet" : "No memories yet") : "No matches",
                                           systemImage: files ? "folder" : "bookmark")
                }
                ForEach(entries) { item in
                    NavigationLink {
                        EtoEntryEditor(item: item) { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.title).font(.headline).lineLimit(2)
                            HStack {
                                Text(item.kind.rawValue.capitalized)
                                if item.locked { Image(systemName: "lock.fill").accessibilityLabel("Locked") }
                                Spacer()
                                Text(item.updated, style: .date)
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if query.isEmpty {
                    Section {
                        Toggle("Dreaming", isOn: $dreaming)
                            .onChange(of: dreaming) { _, on in
                                if !on { library.change { try $0.clear(dreamsOnly: true) } }
                            }
                        Toggle("Save documents", isOn: $autoFiles)
                    } footer: {
                        Text("Dreaming suggests occasional questions in your chat list when Eto summarizes a conversation. Turning it off clears pending questions. Save documents keeps structured replies as Markdown files on this device.")
                    }
                    Section {
                        Text("With memory on, the main chat can search your Library. Other chats can search their own items. Locked chats are excluded. Editing a memory locks it against model changes. Clearing a chat removes its saved items.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Library").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search titles and contents")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New memory", systemImage: "plus") { adding = true }
                }
            }
            .navigationDestination(isPresented: $adding) {
                EtoEntryEditor(item: EtoEntry(kind: .note, title: "", body: "", thread: "", source: "user", locked: true),
                               creating: true) { dismiss() }
            }
            .alert("Library", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })) {
                Button("OK") { library.error = nil }
            } message: { Text(library.error ?? "") }
        }
    }
}

private struct EtoEntryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var library = EtoLibrary.shared
    @ObservedObject private var locks = SessionLockStore.shared
    let item: EtoEntry
    var creating = false
    let close: () -> Void
    @State private var title = ""
    @State private var bodyText = ""
    @State private var locked = false
    @State private var confirm = false

    var body: some View {
        if locks.isLocked(item.thread) || (!creating && library.index?.entry(item.id) != item) {
            ContentUnavailableView("Item unavailable", systemImage: "lock")
        } else {
            Form {
                if let file = item.fileName, let root = library.index?.root {
                    let url = root.appendingPathComponent(file)
                    if item.kind == .image, let photo = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: photo).resizable().scaledToFit().accessibilityLabel(item.title)
                    }
                    ShareLink(item: url) { Label("Share file", systemImage: "square.and.arrow.up") }
                }
                if item.kind == .file {
                    Text(verbatim: item.body).textSelection(.enabled)
                } else {
                    Section {
                        TextField("Title", text: $title)
                        TextField("What should Eto remember?", text: $bodyText, axis: .vertical)
                            .lineLimit(4...16)
                        if !item.thread.isEmpty {
                            Toggle("Lock against model edits", isOn: $locked)
                        }
                    } footer: {
                        if item.thread.isEmpty {
                            Text("Only you can edit memories you add here.")
                        } else {
                            Text("Your edits lock this memory. You can unlock it later.")
                        }
                    }
                }
                if !item.thread.isEmpty {
                    Button("Open source chat", systemImage: "bubble.left") {
                        close()
                        EtoThreads.open(item.thread)
                    }
                }
                if !creating {
                    Button("Delete", role: .destructive) { confirm = true }
                        .confirmationDialog("Delete this item? The original chat will stay.", isPresented: $confirm, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                if library.change({ try $0.remove([item]) }) { dismiss() }
                            }
                        }
                }
            }
            .navigationTitle(creating ? "New memory" : item.title).navigationBarTitleDisplayMode(.inline)
            .onAppear { title = item.title; bodyText = item.body; locked = item.locked }
            .toolbar {
                if item.kind != .file {
                    Button("Save") {
                        if library.change({ store in
                            if creating {
                                var new = item
                                new.title = title
                                new.body = bodyText
                                try store.insert(new, user: true)
                            } else {
                                try store.edit(item, title: title, body: bodyText,
                                               locked: locked, user: true)
                            }
                        }) { dismiss() }
                    }.disabled(EtoLibraryIndex.words(title).isEmpty || title.count > 120 ||
                               bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || bodyText.utf8.count > 8000)
                }
            }
        }
    }
}

struct EtoDreamRow: View {
    @ObservedObject private var library = EtoLibrary.shared
    @ObservedObject private var locks = SessionLockStore.shared
    @AppStorage(EtoLibrary.dreamingKey) private var enabled = true
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if enabled && phase == .active {
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                if let item = library.index?.due(now: tick.date, excluding: locks.lockedSessionIds) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Dreaming", systemImage: "moon.stars").font(.caption.bold()).foregroundStyle(.secondary)
                        Text(verbatim: item.body)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 18) { actions(item) }
                            VStack(alignment: .leading) { actions(item) }
                        }.buttonStyle(.borderless).font(.subheadline)
                    }
                }
            }
        }
    }

    @ViewBuilder private func actions(_ item: EtoEntry) -> some View {
        Button("Open chat") {
            if library.change({ try $0.remove([item]) }) { EtoThreads.open(item.thread) }
        }.frame(minHeight: 44)
        Button("Later") { library.change { try $0.snooze(item, now: Date()) } }.frame(minHeight: 44)
        Button("Dismiss") { library.change { try $0.remove([item]) } }.frame(minHeight: 44)
    }
}
