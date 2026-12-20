import SwiftUI

/// One entry point for the lifetime of a task, including later turns in the same thread.
struct EtoWorkRow: View {
    @ObservedObject var block: AssistantBlock
    let parentID: String
    @Binding var detailBlock: AssistantBlock?

    @Environment(\.chatSearchMessageId) private var searchMessageId

    var body: some View {
        let info = HelperBlockInfo.parse(block)
        Button {
            let child = block.helperChildSessionId
                ?? AIChatViewModel.parseDelegateResult(block.content)?["child_session_id"] as? String
            guard let child, !child.isEmpty else {
                detailBlock = block
                return
            }
            NotificationCenter.default.post(name: .openHelperSheet, object: nil, userInfo: [
                "parentSessionId": parentID, "childSessionId": child, "title": info.title
            ])
        } label: {
            HStack(spacing: 11) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    SearchHighlightText(info.title, blockId: block.id, field: .title, messageId: searchMessageId)
                        .font(.subheadline.weight(.medium)).lineLimit(2)
                    SearchHighlightText(info.etoWorkStatus, blockId: block.id, field: .activity, messageId: searchMessageId)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 9)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(verbatim: AppLocalized("Open work thread")))
        .padding(.vertical, 4)
    }
}
