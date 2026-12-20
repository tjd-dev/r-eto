#if ETO_FRIENDS
import ClaudeAppAttest
import DeviceCheck
import Foundation
import SwiftAnthropic

enum EtoFriends {
    static let origin = "https://api.anthropic.com"
    static let instance = "eto-claude-direct"
    static let group = "eto-claude-sonnet-5"
    static let consent = "eto.claude.direct.consent.v1"
    static let model = LLMModel.claudeSonnet5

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
        LocalOnlyProviders.mark(group)
        if store.instance(for: instance) == nil {
            store.addInstance(ProviderInstance(id: instance, label: "Claude Sonnet 5",
                providerType: .anthropic, credentialType: .apiKey))
        }
        let entry = ModelEntry(providerInstanceId: instance, model: model)
        store.addEntry(entry)
        if store.group(for: group) == nil {
            store.addGroup(ModelGroup(id: group, name: "Claude Sonnet 5",
                memberEntryIds: [entry.id], defaultThinkingLevel: .low))
        }
        if store.defaultPrimaryGroupId.flatMap({ store.group(for: $0) }) == nil {
            store.defaultPrimaryGroupId = group
        }
        if store.defaultSubGroupId.flatMap({ store.group(for: $0) }) == nil {
            store.defaultSubGroupId = group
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
