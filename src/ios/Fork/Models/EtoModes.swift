//
//  EtoModes.swift
//  Fork - three plain choices in place of models, providers and groups.
//
//  A mode is an ordinary model group with a fixed id: its own model first, the
//  other two behind it, so a busy model falls through to the next. Chats bind
//  to the group, which means changing the model behind a mode changes every
//  chat that uses it.
//
//  Upstream files hook in on lines tagged `[fork-models]`.
//

import CryptoKit
import Foundation

extension LLMModel {
    static let claudeOpus56 = LLMModel(id: "claude-opus-5-6", displayName: "Claude Opus 5.6",
                                       provider: "Anthropic", contextWindow: 1_000_000, maxOutputTokens: 128_000)
    static let claudeSonnet56 = LLMModel(id: "claude-sonnet-5-6", displayName: "Claude Sonnet 5.6",
                                         provider: "Anthropic", contextWindow: 1_000_000, maxOutputTokens: 128_000)
}

enum EtoMode: String, CaseIterable, Identifiable {
    case fast, balanced, smartest

    var id: String { rawValue }
    var groupId: String { "eto-mode-\(rawValue)" }

    init?(groupId: String?) {
        guard let mode = Self.allCases.first(where: { $0.groupId == groupId }) else { return nil }
        self = mode
    }

    var title: String {
        switch self {
        case .fast: return AppLocalized("Fast")
        case .balanced: return AppLocalized("Balanced")
        case .smartest: return AppLocalized("Smartest")
        }
    }

    var hint: String {
        switch self {
        case .fast: return AppLocalized("Quick answers")
        case .balanced: return AppLocalized("Everyday tasks")
        case .smartest: return AppLocalized("Hard problems")
        }
    }

    var symbol: String {
        switch self {
        case .fast: return "hare"
        case .balanced: return "circle.lefthalf.filled"
        case .smartest: return "sparkles"
        }
    }

    /// Stored in the group, so not localized.
    fileprivate var groupName: String { rawValue.capitalized }

    fileprivate var model: LLMModel {
        switch self {
        case .fast:
            return LLMModel(id: "claude-haiku-5-5", displayName: "Claude Haiku 5.5", provider: "Anthropic",
                            contextWindow: 1_000_000, maxOutputTokens: 128_000)
        case .balanced: return .claudeSonnet56
        case .smartest: return .claudeOpus56
        }
    }

    fileprivate var thinking: ThinkingLevel { self == .fast ? .low : .medium }

    fileprivate var order: [EtoMode] {
        switch self {
        case .fast: return [.fast, .balanced, .smartest]
        case .balanced: return [.balanced, .smartest, .fast]
        case .smartest: return [.smartest, .balanced, .fast]
        }
    }
}

// MARK: - The bundled key

/// An Anthropic key built into the app. Anyone with the app file can read it
/// out, so it belongs in personal builds only. The file is git-ignored; a
/// build without it starts with the usual provider setup.
#if ETO_FRIENDS
enum EtoBundledKey {
    static let isPending = false
}
#else
enum EtoBundledKey {
    static let instanceId = "eto-bundled-anthropic"
    private static let appliedKey = "eto.bundledKey.applied"

    private static let key: String? = {
        guard let url = Bundle.main.url(forResource: "EtoBundledAnthropicKey", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }()

    private static func fingerprint(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// There is a key and it has not been set up yet. Each key is applied
    /// once, so someone who deletes the provider does not get it back.
    static var isPending: Bool {
        guard let key else { return false }
        return UserDefaults.standard.string(forKey: appliedKey) != fingerprint(key)
    }

    /// Runs when the provider store has its saved state (see `adoptDB`).
    @MainActor
    static func applyIfNeeded(to store: ProviderConfigStore) {
        if store.instance(for: instanceId) != nil {
            for mode in EtoMode.allCases {
                guard var group = store.group(for: mode.groupId) else { continue }
                let old = group.memberEntryIds
                group.memberEntryIds = old.map { id in
                    for (previous, model) in [(LLMModel.claudeOpus55, LLMModel.claudeOpus56),
                                              (LLMModel.claudeSonnet55, LLMModel.claudeSonnet56)]
                        where id == instanceId + "/" + previous.id {
                        let entry = ModelEntry(providerInstanceId: instanceId, model: model)
                        store.addEntry(entry)
                        return entry.id
                    }
                    return id
                }
                if old != group.memberEntryIds { store.updateGroup(group) }
            }
        }
        guard isPending, let key else { return }
        // This key must not reach iCloud, from the keychain or with the config.
        LocalOnlyProviders.mark(instanceId)
        EtoMode.allCases.forEach { LocalOnlyProviders.mark($0.groupId) }

        ProviderKeychainHelper.saveAPIKey(key, instanceId: instanceId)
        // Locked keychain: leave it pending for the next launch.
        guard ProviderKeychainHelper.loadAPIKey(instanceId: instanceId) == key else { return }

        if store.instance(for: instanceId) == nil {
            store.addInstance(ProviderInstance(id: instanceId, label: "Anthropic (built in)",
                                               providerType: .anthropic, credentialType: .apiKey))
        }
        for mode in EtoMode.allCases {
            store.addEntry(ModelEntry(providerInstanceId: instanceId, model: mode.model))
        }
        for mode in EtoMode.allCases where store.group(for: mode.groupId) == nil {
            store.addGroup(ModelGroup(id: mode.groupId, name: mode.groupName,
                                      memberEntryIds: mode.order.map { "\(instanceId)/\($0.model.id)" },
                                      defaultThinkingLevel: mode.thinking))
        }
        // Someone who already chose their own models keeps them.
        if store.defaultPrimaryGroupId.flatMap({ store.group(for: $0) }) == nil {
            store.defaultPrimaryGroupId = EtoMode.smartest.groupId
        }
        // Titles and small side jobs.
        if store.defaultSubGroupId.flatMap({ store.group(for: $0) }) == nil {
            store.defaultSubGroupId = EtoMode.balanced.groupId
        }
        UserDefaults.standard.set(fingerprint(key), forKey: appliedKey)
    }
}

#endif

// MARK: - Choosing

@MainActor
enum EtoModes {
    static func available(in store: ProviderConfigStore) -> [EtoMode] {
        EtoMode.allCases.filter { store.group(for: $0.groupId) != nil }
    }

    /// What Settings shows: the mode of the main chat and of new threads.
    static func current(in store: ProviderConfigStore) -> EtoMode? {
        EtoMode(groupId: store.defaultPrimaryGroupId)
    }

    /// From Settings: new threads, and the main chat.
    static func setDefault(_ mode: EtoMode, store: ProviderConfigStore) {
        store.defaultPrimaryGroupId = mode.groupId
        if let main = EtoMainChat.shared.sessionId { bind(main, to: mode, store: store) }
    }

    /// Same steps as a group picked in SessionModelPicker.
    static func bind(_ sessionId: String, to mode: EtoMode, store: ProviderConfigStore) {
        guard let group = store.group(for: mode.groupId) else { return }
        let entryId = ModelGroupRouter.resolve(group: group, sessionId: sessionId, store: store) ?? ""
        store.setBinding(SessionModelBinding(sessionId: sessionId,
                                             primarySource: .group(groupId: group.id, resolvedEntryId: entryId),
                                             subModelSource: store.binding(for: sessionId)?.subModelSource),
                         for: sessionId)
        if let level = group.defaultThinkingLevel {
            var config = store.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
            config.thinkingLevel = level
            store.setInferenceConfig(config, for: sessionId)
        }
        NotificationCenter.default.post(name: .sessionModelBindingChanged, object: nil,
                                        userInfo: ["groupId": group.id, "sessionId": sessionId])
        if let entry = store.entry(for: entryId) {
            Task { await ChatStore.shared.updateSessionModelId(sessionId, modelId: entry.model.id) }
        }
    }
}

extension AIChatViewModel {
    /// [fork-models] Picked in this chat's menu. The main chat's mode is also
    /// what new threads start with; a thread's is its own.
    func chooseMode(_ mode: EtoMode) async {
        let store = ProviderConfigStore.shared
        let isMain = EtoMainChat.shared.isMain(sessionId ?? draftId)
        if isMain { store.defaultPrimaryGroupId = mode.groupId }
        pendingThinkingLevel = nil
        if let id = await existingOrPendingSessionId() {
            EtoModes.bind(id, to: mode, store: store)
        } else if isMain {
            // The main draft follows the default, also when Settings changes it.
            objectWillChange.send()
            initialGroupId = nil
            draftModelSource = nil
        } else {
            chooseModelForDraft(.group(groupId: mode.groupId, resolvedEntryId: ""))
        }
    }
}
