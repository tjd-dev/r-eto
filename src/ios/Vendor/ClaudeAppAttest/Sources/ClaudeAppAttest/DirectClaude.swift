import ClaudeAPI
import Foundation

/// The caller supplies a Messages payload, never a destination or credential.
@available(iOS 27, *)
public enum DirectClaude {
    private static let origin = URL(string: "https://api.anthropic.com")!
    private static let clientID = "clid_01SUoLFdvra3YxUxC2BViH5d"
    private static let transport = URLSessionTransport(session: URLSession(configuration: .ephemeral))
    private static let session = AppAttestSession(clientID: clientID, baseURL: origin,
                                                   attestation: DeviceAttestationService(), transport: transport)

    public static func send(body: Data, counting: Bool, beta: String?) async throws
        -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
        try await send(body: body, counting: counting, beta: beta, auth: session, http: transport)
    }

    static func send(body: Data, counting: Bool, beta: String?, auth: AppAttestSession, http: any HTTPTransport)
        async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
        let path = counting ? "v1/messages/count_tokens" : "v1/messages"
        var request = URLRequest(url: origin.appending(path: path), timeoutInterval: 300)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue(beta, forHTTPHeaderField: "anthropic-beta")
        request.setValue(Telemetry.userAgent, forHTTPHeaderField: "user-agent")
        for attempt in 0...1 {
            try Task.checkCancellation()
            let token = try await auth.currentToken()
            try Task.checkCancellation()
            request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
            let result = try await http.bytes(for: request)
            guard (result.1 as? HTTPURLResponse)?.statusCode == 401 else { return result }
            await auth.invalidateToken(usedToken: token)
            if attempt == 1 { return result }
        }
        throw URLError(.userAuthenticationRequired)
    }
}
