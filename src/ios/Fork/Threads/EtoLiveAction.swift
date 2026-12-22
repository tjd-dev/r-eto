import Foundation

/// Eto judges urgency and scope in the same request that selects the tool.
/// The app limits the direct path to one short operation per user turn.
enum EtoLiveAction {
    static let shellTimeout: TimeInterval = 10
    private static let browserActions = ["navigate", "list_tabs", "get_text", "get_readable", "get_page_info"]

    static func supports(_ name: String) -> Bool {
        switch name {
        case "homekit": true
        case "contacts_lookup", "calendar_events", "shell_execute", "browser_use", "file_read", "file_write", "read_image": true
        default: false
        }
    }

    @MainActor
    static func userTurn(in messages: [ChatMessage], at index: Int, origin: ProgrammaticPromptOrigin?) -> Int? {
        guard messages.indices.contains(index), messages[index].role == .assistant,
              let user = messages[..<index].lastIndex(where: { $0.role == .user && !$0.isQueued }),
              messages[user].isUserTurnAnchor else { return nil }
        // An injected turn keeps the loop's original programmatic origin.
        // Prefer the actual queued input's source when we have it.
        if let fromComposer = messages[user].queuedFromComposer {
            guard fromComposer else { return nil }
        } else {
            switch origin {
            case .job, .cli: return nil
            case .shortcut, .userAskAnswer, nil: break
            }
        }
        return user
    }

    @MainActor
    static func available(in messages: [ChatMessage], at index: Int, origin: ProgrammaticPromptOrigin?) -> Bool {
        guard let user = userTurn(in: messages, at: index, origin: origin) else { return false }
        // Count existing blocks so a retry cannot repeat a completed action.
        for reply in messages[(user + 1)...index] where reply.role == .assistant {
            for block in reply.blocks {
                switch block.kind {
                case .thinking, .text, .info, .memoryTool, .userAskTool: continue
                default: return false
                }
            }
        }
        return true
    }

    /// Derive from the enabled tools so settings and provider capabilities
    /// still control availability. Keep worker-only parameters off this path.
    static func definition(for tool: AgentToolDefinition) -> AgentToolDefinition? {
        guard supports(tool.name) else { return nil }
        if tool.name == "homekit" { return tool }
        var parameters = tool.parameters
        var description = tool.description
        switch tool.name {
        case "shell_execute":
            parameters = parameters.filter { ["tool_title", "command"].contains($0.key) }
            description = """
            One short Alpine shell command (\(Int(shellTimeout)) seconds). No delays, installs, background processes or multi-step scripts. Device examples include apple-alarm timer --duration 5m --label "Tea", apple-weather current and apple-reminders create --title "Buy groceries". Respect permissions and never print secrets.
            """
        case "browser_use":
            parameters = parameters.filter { ["tool_title", "action", "tab_id", "url"].contains($0.key) }
            parameters["action"] = AgentToolParam(type: .string, description: "Open a URL or inspect an existing page.", enumValues: browserActions)
            description = "Open one URL or read an already open page. Delegate searches and research."
        default: break
        }
        return AgentToolDefinition(
            name: tool.name, description: "Only for a simple urgent request or explicit request for speed. " + description,
            parameters: parameters, required: tool.required,
            propertyOrdering: tool.propertyOrdering?.filter { parameters[$0] != nil }
        )
    }

    static func permits(_ name: String, args: [String: Any], tools: [AgentToolDefinition]) -> Bool {
        guard tools.contains(where: { $0.name == name }) else { return false }
        switch name {
        case "shell_execute": return args["delay"] == nil && args["timeout"] == nil
        case "browser_use": return browserActions.contains(args["action"] as? String ?? "")
        default: return true
        }
    }
}
