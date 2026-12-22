import SwiftUI

enum EtoDetails {
    static let key = "eto.showTechnicalDetails"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: key) }

    static func toggle() {
        UserDefaults.standard.set(!enabled, forKey: key)
        NotificationCenter.default.post(name: .messageListNeedsResnapshot, object: nil)
    }

    /// Only presentation changes. The original tool blocks remain available
    /// in the session and in the model's context.
    @MainActor
    static func isTechnical(_ block: AssistantBlock) -> Bool {
        if case .failed = block.toolStatus { return false }
        switch block.kind {
        case .shellTool, .fileReadTool, .fileWriteTool, .fileEditTool, .readImageTool, .browserTool, .thinking:
            return true
        case .memoryTool(let name) where name == "eto_todos" || name == "eto_library" || name == "eto_board" || name == EtoThreadRecall.name: return true
        case .memoryTool, .userAskTool, .delegateTool, .info, .text:
            return false
        }
    }
}

struct EtoDetailsToggle: View {
    @AppStorage(EtoDetails.key) private var enabled = false

    var body: some View {
        Toggle("Show Technical Details", isOn: Binding(
            get: { enabled },
            set: { if $0 != enabled { EtoDetails.toggle() } }
        ))
    }
}
