import Foundation
import Observation

private final class NoReportRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
@Observable
final class EtoToolReports {
    static let shared = EtoToolReports(events: .shared)
    private(set) var enabled = false
    private(set) var storageError = false
    private(set) var lastSent: Date?
    private(set) var consent: UUID?
    var pendingCount: Int { queue.count }

    private struct Pending: Codable {
        let created: Date
        let report: EtoToolFailure
    }
    private var queue: [Pending] = []
    private let directory: URL
    private let events: EtoAppDiagnostics?
    private var marker: URL { directory.appendingPathComponent("enabled") }
    private var spool: URL { directory.appendingPathComponent("pending.json") }
    private let send: @Sendable (Data) async throws -> Int
    @ObservationIgnored private var upload: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    private var backoff: UInt64 = 30

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("ToolReports", isDirectory: true),
         events: EtoAppDiagnostics? = nil,
         send: @escaping @Sendable (Data) async throws -> Int = { try await EtoToolReports.post($0) }) {
        self.directory = directory
        self.events = events
        self.send = send
        // The old tool-only flag never authorizes broader reporting.
        guard let data = try? Data(contentsOf: marker),
              let since = try? JSONDecoder().decode(Date.self, from: data),
              since <= Date() else { return }
        start(since: since)
        if let data = try? Data(contentsOf: spool),
           let saved = try? JSONDecoder().decode([Pending].self, from: data) {
            queue = Array(saved.suffix(50))
            prune()
        }
    }

    private func start(since: Date) {
        let grant = UUID()
        consent = grant
        enabled = true
        events?.subscribe(grant: grant, since: since) { [weak self] event, grant in
            Task { @MainActor [weak self] in self?.record(event, under: grant) }
        }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value || storageError else { return }
        storageError = false
        if value {
            do {
                var folder = directory
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try folder.setResourceValues(flags)
                // A previous opt-out may have been interrupted after revoking
                // consent but before deleting the queue. Never adopt that queue.
                if FileManager.default.fileExists(atPath: spool.path) {
                    try FileManager.default.removeItem(at: spool)
                }
                let since = Date()
                try JSONEncoder().encode(since).write(to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                start(since: since)
            } catch { storageError = true }
        } else {
            consent = nil
            events?.stop()
            enabled = false
            upload?.cancel()
            retry?.cancel()
            upload = nil
            retry = nil
            queue = []
            lastSent = nil
            backoff = 30
            // Revoke first, so interrupted or partial cleanup stays disabled
            // across launches. Still attempt full cleanup if this step fails.
            try? FileManager.default.removeItem(at: marker)
            do {
                if FileManager.default.fileExists(atPath: directory.path) {
                    try FileManager.default.removeItem(at: directory)
                }
            } catch { storageError = true }
        }
    }

    /// The same consent must cover both the start and the end of a tool call.
    func record(_ report: EtoToolFailure, under grant: UUID) {
        guard consent == grant else { return }
        queue = Array(queue.suffix(49))
        queue.append(Pending(created: Date(), report: report))
        persist()
        flush()
    }

    private func persist() {
        do {
            try JSONEncoder().encode(queue).write(to: spool, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageError = false
        } catch { storageError = true }
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-86400)
        let before = queue.count
        queue.removeAll { $0.created < cutoff }
        if before != queue.count { persist() }
    }

    func flush() {
        guard let grant = consent, upload == nil, retry == nil else { return }
        prune()
        guard !queue.isEmpty else { return }
        upload = Task { [weak self] in
            guard let self, self.consent == grant else { return }
            await self.drain(grant)
        }
    }

    private func drain(_ grant: UUID) async {
        defer { if consent == grant { upload = nil } }
        while consent == grant {
            // An in-flight delivery can span a long app suspension.
            prune()
            guard let next = queue.first else { return }
            let status: Int
            do { status = try await send(JSONEncoder().encode(next.report)) }
            catch { status = 0 }
            guard consent == grant else { return }
            if status == 204 || [400, 413, 415, 422].contains(status) {
                if status == 204 { lastSent = Date() }
                queue.removeAll { $0.report.id == next.report.id }
                persist()
                backoff = 30
                continue
            }
            let delay = backoff
            backoff = min(backoff * 2, 3600)
            retry = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, self.consent == grant else { return }
                self.retry = nil
                self.flush()
            }
            return
        }
    }

    private nonisolated static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config, delegate: NoReportRedirects(), delegateQueue: nil)
    }()

    nonisolated static func post(_ data: Data) async throws -> Int {
        var request = URLRequest(url: URL(string: "https://eto.tjd.dev/v1/tool-failures")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("R-Eto-Diagnostics/1", forHTTPHeaderField: "User-Agent")
        request.httpBody = data
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}
