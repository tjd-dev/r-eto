import SwiftUI

/// A tap sends the four pools out in a little orbit before they settle
/// back into the mark that follows the conversation.
private struct WelcomeMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene
    @State private var start = Date()
    @State private var burst = Date()

    var body: some View {
        Button {
            burst = Date()
        } label: {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced || scene != .active)) { tick in
                let elapsed = max(0, tick.date.timeIntervalSince(burst))
                let t = min(1, elapsed / 1.25)
                let wave = reduced ? 0 : pow(sin(.pi * t), 2)
                let phase = reduced ? 0 : tick.date.timeIntervalSince(start) * 0.85
                EtoBlobMark(phase: phase, motion: EtoMotion(
                    rate: 1, spread: 1 + 0.44 * wave, pulse: 0.04 + wave * 0.11, turn: 0.09),
                    rotation: reduced ? 0 : 2 * .pi * t * t * (3 - 2 * t))
                    .scaleEffect(1 - 0.09 * wave)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(reduced)
        .accessibilityLabel("Animate Eto")
        .accessibilityHidden(reduced)
    }
}

struct EtoWelcome: View {
    // Increase only when a new walkthrough must be completed by everyone.
    // The previous release's Boolean and chat history do not count.
    #if ETO_FRIENDS
    static let requiredRevision = 5
    #else
    static let requiredRevision = 3
    #endif

    var revisiting = false
    let finish: () -> Void
    private enum Step: Int { case welcome, cloud, profile, access }
    @State private var step: Step = .welcome
    @StateObject private var setup = EtoSetupOptions()
    @State private var draft = EtoProfile(.default)
    @State private var original = EtoProfile(.default)
    @State private var saveFailed = false
    @State private var restore = false
    #if ETO_FRIENDS
    @State private var friends = UserDefaults.standard.object(forKey: EtoFriends.consent) as? Bool ?? true
    #endif
    @ObservedObject private var providers = ProviderConfigStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.verticalSizeClass) private var heightClass
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                pages
                if heightClass != .compact && !editing {
                    actions
                        .padding(.horizontal, 24)
                        .padding(.vertical, 6)
                        .frame(maxWidth: 500)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { go(Step(rawValue: step.rawValue - 1) ?? .welcome) } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                        .disabled(setup.applying)
                    }
                    ToolbarItem(placement: .principal) {
                        ProgressView(value: Double(step.rawValue + 1), total: 4)
                            .frame(maxWidth: 92).accessibilityLabel("Setup progress")
                    }
                }
                if revisiting && step != .access {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cancel", action: finish).foregroundStyle(.secondary).disabled(setup.applying)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editing = false }
                }
            }
            .sheet(isPresented: $restore, onDismiss: reload) {
                NavigationStack {
                    BackupAndRestoreView(initialTab: .restore)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { restore = false }
                            }
                        }
                }
            }
            .alert("Couldn’t Save Your Assistant", isPresented: $saveFailed) {
                Button("Keep Editing", role: .cancel) {}
                if !revisiting {
                    Button("Continue Without Changes", action: complete)
                }
            } message: { Text("Unlock your device and try again. You can also edit your assistant later in Settings.") }
        }
        .tint(EtoPalette.accentColor)
        .onAppear { if step == .welcome { reload() } }
    }

    private var pages: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 0)
                    switch step {
                    case .welcome:
                        WelcomeMark()
                            .frame(width: min(248, proxy.size.width * 0.64),
                                   height: min(248, proxy.size.height * 0.44))
                        heading("Welcome to R. Eto", "Plan your day, explore the web, or pick up a task right where you left off.")
                    case .cloud:
                        heading("Recommended Setup", "Choose how R. Eto saves your work and keeps you up to date.")
                        EtoCloudSetup(options: setup, revisiting: revisiting)
                    case .profile:
                        EtoBlobSprite(activity: editing ? .listening : .idle).frame(width: 88, height: 88)
                        heading("Make it yours", "Choose a name and how you’d like your assistant to sound.")
                        profile
                    case .access:
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 48)).foregroundStyle(.tint).accessibilityHidden(true)
                        heading("Choose what to share", "Connect only what you want \(draft.displayName) to use. You can skip any or all of these.")
                        #if ETO_FRIENDS
                        if EtoFriends.supported {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle("Use Claude Sonnet 5", isOn: $friends)
                                Text("When you use Claude, R. Eto sends your messages, chat history, attachments and tool results directly to Anthropic. Apple verifies this installation. No account or API key is needed. Turn this off to use your own provider.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                NavigationLink("Privacy Policy") { EtoPrivacyView() }
                            }
                        }
                        #endif
                        EtoAccessChoices()
                        Text("When you ask for help, relevant details may be sent to your selected AI provider. Manage app connections in R. Eto Settings and device permissions in iOS Settings.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    Spacer(minLength: 0)
                    if heightClass == .compact || editing { actions }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 500)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                .id(step)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func heading(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(spacing: 10) {
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(detail).font(.body).foregroundStyle(.secondary).lineSpacing(2)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var profile: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Name").font(.headline)
            TextField("Eto", text: $draft.name)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .padding(16).background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("Assistant name")
            Text("Personality").font(.headline).padding(.top, 10)
            ViewThatFits(in: .horizontal) {
                HStack { presets }
                VStack(alignment: .leading) { presets }
            }
            TextField("Describe a style in your own words", text: $draft.style, axis: .vertical)
                .lineLimit(2...5)
                .padding(16).background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityLabel("Personality")
        }
        .focused($editing)
    }

    @ViewBuilder private var presets: some View {
        preset("Warm", AppLocalized("Be friendly and encouraging. Use plain language."))
        preset("Direct", AppLocalized("Lead with the answer. Keep replies short and practical."))
        preset("Playful", AppLocalized("Be curious and upbeat. Use a little wit when it fits."))
    }

    private func preset(_ title: LocalizedStringKey, _ value: String) -> some View {
        Button { draft.style = value } label: {
            Text(title).font(.subheadline.weight(.medium)).fixedSize()
                .padding(.horizontal, 15).padding(.vertical, 9)
                .foregroundStyle(draft.style == value ? Color.white : Color.primary)
                .background(draft.style == value ? EtoPalette.accentColor : Color(uiColor: .secondarySystemFill), in: Capsule())
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(draft.style == value ? .isSelected : [])
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if step == .cloud && setup.review && !setup.applying {
                if let issue = setup.issue {
                    HStack {
                        Text(issue).font(.footnote).foregroundStyle(.secondary)
                        Button("Retry") { applySetup() }
                    }
                }
                if setup.sync && setup.historyCount > 0 && !SyncV2Bootstrap.isMigrationRequested {
                    NavigationLink("Include Earlier Chats and Files") { SyncMigrationDetailView() }
                        .frame(minHeight: 44)
                }
            }
            Button {
                switch step {
                case .welcome: go(.cloud)
                case .cloud:
                    if setup.review { showProfile() } else { applySetup() }
                case .profile: go(.access)
                case .access: save()
                }
            } label: {
                Text(actionTitle)
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 128)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).buttonBorderShape(.capsule)
            .disabled(setup.applying)
            if step == .welcome && !revisiting {
                Button("Restore from Backup") { restore = true }
                    .font(.subheadline).frame(minHeight: 44)
                    .accessibilityIdentifier("eto.welcome.restore")
            }
        }
    }

    private var actionTitle: LocalizedStringKey {
        #if ETO_FRIENDS
        if step == .access {
            if friends && EtoFriends.supported && !EtoFriends.enabled { return "Agree & Use Claude" }
            if revisiting { return "Done" }
            let usingFriends = friends && EtoFriends.supported
            let otherGroups = providers.modelGroups.contains { $0.id != EtoFriends.group }
            return usingFriends || otherGroups ? "Start Chatting" : "Continue to Model Setup"
        }
        #endif
        return switch step {
        case .welcome: "Get Started"
        case .cloud:
            if setup.applying { "Checking…" }
            else if setup.review && setup.cloudUnavailable { "Continue Without iCloud" }
            else if setup.review && setup.backup && !setup.backupReady { "Continue Without Backup" }
            else if setup.review { "Continue" }
            else { "Apply Choices" }
        case .profile: "Continue"
        case .access: revisiting ? "Done" : (providers.modelGroups.isEmpty && !EtoBundledKey.isPending ? "Continue to Model Setup" : "Start Chatting")
        }
    }

    private func applySetup() {
        Task {
            guard step == .cloud, !setup.applying else { return }
            if await setup.apply() {
                showProfile()
            } else {
                setup.review = true
            }
        }
    }

    private func showProfile() {
        if draft == original { reload() }
        go(.profile)
    }

    private func go(_ next: Step) {
        editing = false
        withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { step = next }
    }

    private func reload() {
        original = EtoProfile(SoulStore.load()?.metadata ?? SoulStore.cachedMetadata)
        draft = original
    }

    private func complete() {
        #if ETO_FRIENDS
        EtoFriends.configure(providers, enabled: friends)
        #endif
        if setup.backup && setup.backupReady { EtoSetupBackup.start() }
        finish()
    }

    private func save() {
        guard draft != original else { return complete() }
        SoulStore.ensureExists()
        guard var file = SoulStore.load() else { saveFailed = true; return }
        draft.applyChanges(from: original, to: &file)
        do {
            try SoulStore.save(file)
            complete()
        } catch { saveFailed = true }
    }
}
