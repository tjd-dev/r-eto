#if ETO_FRIENDS
import ClaudeAppAttest
import DeviceCheck
import Foundation
import SwiftAnthropic

enum EtoFriends {
    static let origin = "https://api.anthropic.com"
    static let instance = "eto-claude-direct"
    static let group = "eto-claude-opus-5-6"
    static let secondaryGroup = "eto-claude-sonnet-5" // Keep the existing local group ID.
    static let consent = "eto.claude.direct.consent.v1"
    static let models: [LLMModel] = [.claudeOpus56, .claudeSonnet56]

    static var supported: Bool {
        guard #available(iOS 27, *), Bundle.main.bundleIdentifier == "dev.tjd.eto" else { return false }
        return DCAppAttestService.shared.isSupported
    }

    static var enabled: Bool { supported && UserDefaults.standard.bool(forKey: consent) }

    @MainActor
    static func configure(_ store: ProviderConfigStore, enabled: Bool) {
        UserDefaults.standard.set(enabled && supported, forKey: consent)
        guard enabled, supported else {
            if store.instance(for: instance) != nil { store.removeInstance(instance) }
            return
        }
        LocalOnlyProviders.mark(instance)
        if var existing = store.instance(for: instance) {
            if existing.label == "Claude Sonnet 5" {
                existing.label = "Claude"
                store.updateInstance(existing)
            }
        } else {
            store.addInstance(ProviderInstance(id: instance, label: "Claude",
                providerType: .anthropic, credentialType: .apiKey))
        }
        // Existing installs may still be waiting for 5.6 provider access.
        let fallback = ModelEntry(providerInstanceId: instance, model: .claudeSonnet5)
        let previous = fallback.id
        store.addEntry(fallback)
        let upgrading = store.group(for: secondaryGroup)?.memberEntryIds == [previous]
        let entries = models.map { ModelEntry(providerInstanceId: instance, model: $0) }
        for (id, entry) in zip([group, secondaryGroup], entries) {
            LocalOnlyProviders.mark(id)
            store.addEntry(entry)
            let members = id == group ? [entry.id, entries[1].id, previous] : [entry.id, previous]
            if var saved = store.group(for: id) {
                if id == secondaryGroup && upgrading {
                    saved.memberEntryIds = members
                    saved.name = entry.model.displayName
                    store.updateGroup(saved)
                }
            } else {
                store.addGroup(ModelGroup(id: id, name: entry.model.displayName,
                    memberEntryIds: members, defaultThinkingLevel: id == group ? .medium : .low))
            }
        }
        if store.defaultPrimaryGroupId.flatMap({ store.group(for: $0) }) == nil
            || (upgrading && store.defaultPrimaryGroupId == secondaryGroup) {
            store.defaultPrimaryGroupId = group
        }
        if store.defaultSubGroupId.flatMap({ store.group(for: $0) }) == nil {
            store.defaultSubGroupId = secondaryGroup
        }
        if upgrading {
            for (id, var binding) in store.config.sessionBindings {
                var changed = false
                func legacy(_ source: SessionModelSource?) -> Bool {
                    guard case .group(let id, let resolved) = source else { return false }
                    return id == secondaryGroup && (resolved == previous || resolved.isEmpty)
                }
                if legacy(binding.primarySource) {
                    binding.primarySource = .group(groupId: group, resolvedEntryId: entries[0].id)
                    changed = true
                }
                if legacy(binding.subModelSource) {
                    binding.subModelSource = .group(groupId: secondaryGroup, resolvedEntryId: entries[1].id)
                    changed = true
                }
                guard changed else { continue }
                store.setBinding(binding, for: id)
            }
        }
    }

    static func client() -> URLSessionHTTPClientAdapter {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FriendsProtocol.self]
        return URLSessionHTTPClientAdapter(urlSession: URLSession(configuration: config))
    }
}

/// SwiftAnthropic owns the Messages encoding and event parser. The direct
/// adapter only accepts that body and never forwards caller credentials.
private final class FriendsProtocol: URLProtocol {
    private var work: Task<Void, Never>?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { work?.cancel() }

    override func startLoading() {
        guard #available(iOS 27, *), EtoFriends.enabled, request.httpMethod == "POST",
              let url = request.url, url.scheme == "https", url.host == "api.anthropic.com",
              ["/v1/messages", "/v1/messages/count_tokens"].contains(url.path),
              let mutable = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else {
            client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired))
            return
        }
        RequestBodyPatcher.materializeBodyStream(mutable)
        RequestBodyPatcher.applyKeyAuthBodyPatches(to: mutable)
        guard let body = mutable.httpBody, !body.isEmpty else {
            client?.urlProtocol(self, didFailWithError: URLError(.requestBodyStreamExhausted))
            return
        }
        let beta = mutable.value(forHTTPHeaderField: "anthropic-beta")
        work = Task {
            do {
                let (bytes, response) = try await DirectClaude.send(
                    body: body, counting: url.path.hasSuffix("/count_tokens"), beta: beta)
                try Task.checkCancellation()
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                var chunk = Data()
                for try await byte in bytes {
                    chunk.append(byte)
                    if byte == 10 || chunk.count >= 8192 {
                        try Task.checkCancellation()
                        client?.urlProtocol(self, didLoad: chunk)
                        chunk.removeAll(keepingCapacity: true)
                    }
                }
                try Task.checkCancellation()
                if !chunk.isEmpty { client?.urlProtocol(self, didLoad: chunk) }
                client?.urlProtocolDidFinishLoading(self)
            } catch {
                if !Task.isCancelled { client?.urlProtocol(self, didFailWithError: error) }
            }
        }
    }
}
#endif
