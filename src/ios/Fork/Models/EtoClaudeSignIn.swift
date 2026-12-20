//
//  EtoClaudeSignIn.swift
//  Fork - "Sign in with Claude" in a build that cannot use it.
//
//  Requests made with a Claude account must open with Claude Code's own
//  identifying line. Upstream ships that build setting empty and stops the app
//  with a fatalError when it is missing. Eto leaves it empty: such a sign-in
//  counts as having no credential, is not offered, and says so when used.
//
//  Upstream files hook in on lines tagged `[fork-models]`.
//

import Foundation

enum EtoClaudeSignIn {
    static let isSupported = !ProviderCustomizationGenerated.anthropicOAuthIdentifierPrompt.isEmpty

    /// A Claude account sign-in this build cannot send with. A pasted token is
    /// sent like a key, so it still works.
    static func isUnusable(_ instance: ProviderInstance) -> Bool {
        !isSupported && instance.providerType == .anthropic && instance.credentialType == .oauth
            && ProviderKeychainHelper.loadOAuthString(instanceId: instance.id, account: "manual-oauth-token") == nil
    }

    static var message: String {
        AppLocalized("Signing in with Claude doesn't work in this version of R. Eto. Choose a mode, or add an API key in Settings.")
    }

    /// Defaults and chats whose every model sits behind such a sign-in can never
    /// answer, so they move to the built-in modes. Any other choice is left alone.
    @MainActor
    static func replaceUnusableDefaults(in store: ProviderConfigStore) {
        // A pasted token cannot be seen while the phone is locked.
        guard !isSupported, ProtectedDataGate.isAvailable else { return }
        func isDead(entry id: String) -> Bool {
            store.entry(for: id).flatMap { store.instance(for: $0.providerInstanceId) }.map(isUnusable) ?? false
        }
        func isDead(_ groupId: String?) -> Bool {
            guard let group = groupId.flatMap({ store.group(for: $0) }), !group.memberEntryIds.isEmpty else { return false }
            return group.memberEntryIds.allSatisfy { isDead(entry: $0) }
        }
        for (sessionId, binding) in store.config.sessionBindings {
            switch binding.primarySource {
            case .directEntry(let entryId, _) where isDead(entry: entryId): break
            case .group(let groupId, _) where isDead(groupId): break
            default: continue
            }
            EtoModes.bind(sessionId, to: .smartest, store: store)
        }
        if isDead(store.defaultPrimaryGroupId), store.group(for: EtoMode.smartest.groupId) != nil {
            store.defaultPrimaryGroupId = EtoMode.smartest.groupId
        }
        if isDead(store.defaultSubGroupId), store.group(for: EtoMode.fast.groupId) != nil {
            store.defaultSubGroupId = EtoMode.fast.groupId
        }
    }
}
