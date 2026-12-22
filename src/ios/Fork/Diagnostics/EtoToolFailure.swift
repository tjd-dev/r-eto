import Foundation

/// This is the entire wire format. Never add tool input/output, dynamic names,
/// session IDs, or error descriptions. Unknown tool names collapse to "other".
struct EtoToolFailure: Codable, Sendable, Equatable {
    enum Tool: String, Codable, CaseIterable, Sendable {
        case homekit, homekit_lights, homekit_set, homekit_get, homekit_trigger
        case homekit_search, homekit_list, homekit_scenes
        case contacts_lookup, calendar_events, eto_todos, shell_execute, browser_use
        case file_read, file_write, file_edit, read_image, memory_write, memory_get
        case user_ask, subagent_task, eto_search_threads, other

        case app_chat, app_storage, app_sync, app_network, app_provider, app_voice, app_browser
        case app_files, app_access, app_interface, app_automation, app_system, app_other

        static func classify(_ name: String, action: String?) -> Self {
            if name == "homekit" {
                switch action {
                case "lights": return .homekit_lights
                case "set": return .homekit_set
                case "get": return .homekit_get
                case "trigger": return .homekit_trigger
                case "search": return .homekit_search
                case "list": return .homekit_list
                case "scenes": return .homekit_scenes
                default: return .homekit
                }
            }
            guard !name.hasPrefix("homekit_"), !name.hasPrefix("app_") else { return .other }
            return Self(rawValue: name) ?? .other
        }
    }

    enum Reason: String, Codable, CaseIterable, Sendable {
        case invalid_args, truncated, placeholder, loop_blocked, policy, permission_denied
        case authorization_denied, ambiguous, no_data, not_available, unconfirmed
        case incomplete, partial_read, missing_room, missing_value, internal_error
        case timeout, network, unknown_tool, execution
        case no_tool_call, app_error, app_critical, app_fault, crash, hang

        static func home(_ code: String, action: String?, missingRoom: Bool, missingValue: Bool) -> Self {
            switch code {
            case "invalid_args":
                if action == "lights" && missingRoom { return .missing_room }
                if (action == "lights" || action == "set") && missingValue { return .missing_value }
                return .invalid_args
            case "ambiguous", "authorization_denied", "no_data", "not_available",
                 "unconfirmed", "incomplete", "internal_error", "permission_denied", "partial_read":
                return Self(rawValue: code) ?? .execution
            default: return .execution
            }
        }

        static func thrown(_ error: Error) -> Self {
            guard let network = error as? URLError else { return .execution }
            return network.code == .timedOut ? .timeout : .network
        }
    }

    enum Duration: String, Codable, CaseIterable, Sendable {
        case under1s, from1to5s, from5to15s, over15s, unknown
        init(seconds: TimeInterval) {
            switch seconds {
            case ..<1: self = .under1s
            case ..<5: self = .from1to5s
            case ..<15: self = .from5to15s
            default: self = .over15s
            }
        }
    }

    static func current(_ tool: Tool, _ reason: Reason, duration: Duration = .unknown) -> Self {
        Self(id: UUID(), build: Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0,
             os: ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
             tool: tool, reason: reason, duration: duration)
    }

    let id: UUID // Fresh per failure. Only retries reuse it.
    let build: Int
    let os: Int
    let tool: Tool
    let reason: Reason
    let duration: Duration
}
