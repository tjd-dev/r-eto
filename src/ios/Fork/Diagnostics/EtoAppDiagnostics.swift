import Foundation

/// The logger and MetricKit can run on arbitrary threads. Never touch the
/// main actor synchronously, pass log text, or keep a dynamic category.
final class EtoAppDiagnostics: @unchecked Sendable {
    static let shared = EtoAppDiagnostics()
    typealias Event = EtoToolFailure
    typealias Sink = @Sendable (Event, UUID) -> Void

    private let lock = NSLock()
    private var subscription: (grant: UUID, since: Date, sink: Sink)?
    private var last: [Event.Tool: [Event.Reason: TimeInterval]] = [:]

    func subscribe(grant: UUID, since: Date, sink: @escaping Sink) {
        lock.withLock {
            last.removeAll()
            subscription = (grant, since, sink)
        }
    }

    func stop() {
        lock.withLock {
            subscription = nil
            last.removeAll()
        }
    }

    private static func area(_ category: String) -> Event.Tool {
        switch category {
        case "AIChatVM", "ChatSearch", "BlocksLost", "ContextUsageHint", "MemoryEdit", "UserAsk", "DraftSession": .app_chat
        case "ChatStore", "Storage", "ProviderConfigDB", "SubAgentStore", "ScheduledJobStore": .app_storage
        case "iCloud", "CloudSync", "Backup", "ICloudBackup", "SyncCore", "SyncConflict", "SyncMigration",
             "SyncTransport", "ForceSync", "RemoteSync", "SkillSync": .app_sync
        case "Network", "NetCancel", "NetTrail", "NetworkMount", "Tailscale": .app_network
        case "Provider", "ProviderConfigStore", "AnthropicProvider", "AnthropicStreamTransport", "AnthropicAgent",
             "GeminiProvider", "OpenAIProvider", "LLMPool", "ModelGroupRouter", "StreamError", "StreamDiag": .app_provider
        case "Voice", "VoiceProvider", "VoiceFactory", "VoiceOutput", "VoicePanel", "VoiceResolver", "VoiceCorrection",
             "AudioPlayback", "AudioSession", "VAD", "Speech", "SystemVoice", "DoubaoASR", "DoubaoTTS": .app_voice
        case "BrowserTabPool", "BrowserTabPoolRegistry", "BrowserUse", "BrowserHistory", "BrowserResourceMonitor",
             "BrowserUseOffloadBridge", "WebPreview", "WebAppWeb": .app_browser
        case "MountedFolders", "MountedFolderCoordinator", "FileTool", "RootfsManager", "ISHCoordinator",
             "FileMentionIndex", "Share", "ChatExport", "AttachMount": .app_files
        case "Keychain", "AppLock", "OffloadPermission", "ProtectedData", "MCPOAuth", "ClaudeOAuth",
             "GeminiOAuth", "CodexOAuth", "CopilotOAuth": .app_access
        case "InputBarLayout", "MessageList", "Sidebar", "MarkdownRenderer", "ComposerKeyboard", "HomeList",
             "CellSizing", "TableLayout", "FloatingWindow", "ScrollStall": .app_interface
        case "SkillStore", "MCPStore", "ScheduledJobRunner", "AgentJobRegistry", "HelperRunner", "ToolLoopDetector",
             "ToolPreflight", "ToolArgsProbe", "Handoff", "LiveActivity": .app_automation
        case "AppDelegate", "Lifecycle", "AlwaysOn", "ResourceDiag", "HangDetector": .app_system
        default: .app_other
        }
    }

    func log(category: String, level: String, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let reason: Event.Reason
        switch level {
        case "ERROR": reason = .app_error
        case "CRIT": reason = .app_critical
        case "FAULT": reason = .app_fault
        default: return
        }
        let area = Self.area(category)
        let target = lock.withLock { () -> (UUID, Sink)? in
            guard let subscription else { return nil }
            if let previous = last[area]?[reason], now - previous < 300 { return nil }
            last[area, default: [:]][reason] = now
            return (subscription.grant, subscription.sink)
        }
        if let (grant, sink) = target { sink(.current(area, reason), grant) }
    }

    /// Require the entire diagnostic window to fall within the current opt-in.
    /// Use the affected build, even if the user has updated since the incident.
    func incident(since start: Date, build: String, os: String, hangSeconds: Double? = nil) {
        guard let target = lock.withLock({ subscription }), start >= target.since,
              let version = Int(build), (1...999999).contains(version),
              let major = os.split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }),
              (17...99).contains(major) else { return }
        target.sink(Event(id: UUID(), build: version, os: major, tool: .app_system,
                          reason: hangSeconds == nil ? .crash : .hang,
                          duration: hangSeconds.map { .init(seconds: $0) } ?? .unknown), target.grant)
    }
}
