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
                EtoBlobMark(phase: phase, motion: .welcome(wave: wave),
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
    // Keep the upgrade path specific to this diagnostics-only revision.
    // A future full walkthrough must not skip its other steps.
    #if ETO_FRIENDS
    static let diagnosticsRevision = 7
    #else
    static let diagnosticsRevision = 4
    #endif
    static let requiredRevision = diagnosticsRevision

    let revisiting: Bool
    private let diagnosticsOnly: Bool
    let finish: () -> Void

    init(revisiting: Bool = false, completedRevision: Int = 0, finish: @escaping () -> Void) {
        self.revisiting = revisiting
        self.finish = finish
        // Testers who already finished the previous setup only see the new
        // choice. Don't reapply their cloud, profile or provider settings.
        let upgrade = !revisiting && Self.requiredRevision == Self.diagnosticsRevision
            && completedRevision == Self.diagnosticsRevision - 1
        diagnosticsOnly = upgrade
        _step = State(initialValue: upgrade ? .diagnostics : .welcome)
    }

    private enum Step: CaseIterable {
        case welcome, cloud, profile, claude, diagnostics, access
    }

    private var steps: [Step] {
        #if ETO_FRIENDS
        if EtoFriends.supported { return Step.allCases }
        #endif
        return Step.allCases.filter { $0 != .claude }
    }

    private var stepIndex: Int { steps.firstIndex(of: step) ?? 0 }
    @State private var step: Step
    @StateObject private var setup = EtoSetupOptions()
    @State private var draft = EtoProfile(.default)
    @State private var original = EtoProfile(.default)
    @State private var saveFailed = false
    @State private var restore = false
    #if ETO_FRIENDS
    @State private var friends = false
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
            .background { EtoGlowBackdrop() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome && !diagnosticsOnly {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { go(steps[max(0, stepIndex - 1)]) } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                        .disabled(setup.applying)
                    }
                    ToolbarItem(placement: .principal) {
                        ProgressView(value: Double(stepIndex + 1), total: Double(steps.count))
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
                VStack(spacing: step == .diagnostics ? 14 : 24) {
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
                    case .claude:
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 52)).foregroundStyle(.tint).accessibilityHidden(true)
                        heading("Powered by Claude", "Claude writes every reply during this beta. No account or API key needed.")
                        Text("By continuing, you allow R. Eto to send your messages, chat history, attachments and tool results directly to Anthropic. You can change this anytime in Settings.")
                            .font(.body).foregroundStyle(.secondary).lineSpacing(2)
                            .multilineTextAlignment(.center)
                        NavigationLink("Privacy Policy") { EtoPrivacyView() }
                            .frame(minHeight: 44)
                    case .diagnostics:
                        Image(systemName: "heart.text.square.fill")
                            .font(.system(size: 38)).foregroundStyle(.tint).accessibilityHidden(true)
                        heading("Help improve R. Eto", "I rely on diagnostics to fix crashes, freezes and actions Eto misses.")
                        EtoDiagnosticsSetup()
                    case .access:
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 48)).foregroundStyle(.tint).accessibilityHidden(true)
                        heading("Choose what to share", "Connect only what you want \(draft.displayName) to use. You can skip any or all of these.")
                        EtoAccessChoices()
                        Text("Your AI provider may receive relevant details when you ask for help. Manage app connections in R. Eto Settings and device permissions in iOS Settings.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    Spacer(minLength: 0)
                    if heightClass == .compact || editing { actions }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 500)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            // A long setup page can be scrolled to the bottom. The next
            // page needs its own scroll position so its heading is visible.
            .id(step)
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
                case .profile: go(steps[stepIndex + 1])
                case .claude:
                    #if ETO_FRIENDS
                    friends = true
                    #endif
                    go(.diagnostics)
                case .diagnostics:
                    if diagnosticsOnly { finish() } else { go(.access) }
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
            #if ETO_FRIENDS
            if step == .claude {
                Button("Use My Own Provider") {
                    friends = false
                    go(.diagnostics)
                }
                .frame(minHeight: 44)
            }
            #endif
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
            if revisiting { return "Done" }
            let usingFriends = friends && EtoFriends.supported
            let otherGroups = providers.modelGroups.contains { $0.id != EtoFriends.group && $0.id != EtoFriends.secondaryGroup }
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
        case .profile, .claude: "Continue"
        case .diagnostics: diagnosticsOnly ? "Done" : "Continue"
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
        if !revisiting && friends && EtoFriends.enabled && providers.defaultPrimaryGroupId == nil {
            providers.defaultPrimaryGroupId = EtoFriends.group
        }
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
