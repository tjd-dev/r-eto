// Copyright 2026 Anthropic PBC
// SPDX-License-Identifier: Apache-2.0

// R. Eto: extracted the App Attest test fixtures only.
import Foundation
import ClaudeAPI
import Synchronization

enum WireFixtures {
  /// 32 bytes of 0x01, the golden-vector challenge.
  static let challengeBody = Data(
    #"{"challenge":"AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=","expires_in":300}"#.utf8
  )

  /// The pre-issued challenge is the same nonce as `challengeBody`.
  static func oauthBody(token: String, nextChallengeExpiresIn: Double? = nil) -> Data {
    var json = #"{"access_token":"\#(token)","token_type":"Bearer","expires_in":3600"#
    if let nextChallengeExpiresIn {
      json += #","next_challenge":"AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=","#
      json += #""next_challenge_expires_in":\#(nextChallengeExpiresIn)"#
    }
    json += "}"
    return Data(json.utf8)
  }
}

/// Serves the configured responses in order, repeating the last one, and
/// records every request it saw.
final class MockTransport: HTTPTransport {
  private struct CannedResponse {
    let status: Int
    let body: Data
    var headers: [String: String]? = nil
  }

  private let responses: [CannedResponse]
  private let recorded = Mutex<[URLRequest]>([])

  init(status: Int = 200, body: Data) {
    self.responses = [CannedResponse(status: status, body: body)]
  }

  convenience init(responses: [(status: Int, body: Data)]) {
    self.init(responses: responses.map { ($0.status, $0.body, nil) })
  }

  init(responses: [(status: Int, body: Data, headers: [String: String]?)]) {
    precondition(!responses.isEmpty, "MockTransport needs at least one response")
    self.responses = responses.map {
      CannedResponse(status: $0.status, body: $0.body, headers: $0.headers)
    }
  }

  var lastRequest: URLRequest? { recorded.withLock { $0.last } }
  var requests: [URLRequest] { recorded.withLock { $0 } }

  func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    let canned = next(recording: request)
    return (canned.body, response(request, canned))
  }

  func bytes(
    for request: URLRequest
  ) async throws -> (AsyncThrowingStream<UInt8, Error>, URLResponse) {
    let canned = next(recording: request)
    let stream = AsyncThrowingStream<UInt8, Error> { continuation in
      for byte in canned.body { continuation.yield(byte) }
      continuation.finish()
    }
    return (stream, response(request, canned))
  }

  private func next(recording request: URLRequest) -> CannedResponse {
    recorded.withLock {
      $0.append(request)
      return responses[min($0.count - 1, responses.count - 1)]
    }
  }

  private func response(_ request: URLRequest, _ canned: CannedResponse) -> URLResponse {
    HTTPURLResponse(
      url: request.url!,
      statusCode: canned.status,
      httpVersion: "HTTP/1.1",
      headerFields: canned.headers
    )!
  }
}

