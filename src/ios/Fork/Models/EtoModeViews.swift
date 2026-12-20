//
//  EtoModeViews.swift
//  Fork - where a mode is picked: the chat's "..." menu and Settings.
//

import SwiftUI
import UIKit

/// [fork-models] What the "..." menu shows about the chat's model. Equatable:
/// it is part of the key that decides when the menu is rebuilt.
struct EtoModeMenuState: Equatable {
    var modes: [EtoMode] = []
    /// nil when the chat uses a model picked by hand.
    var current: EtoMode?
    var modelName = ""
    /// The model answering in place of the mode's own one.
    var standIn: String?
    /// nil when the model has no levels to choose from.
    var thinking: String?

    var subtitle: String {
        guard let current else { return modelName }
        return standIn.map { "\(current.title) · \($0)" } ?? current.title
    }
}

extension ChatTrailingMenuButton {
    /// [fork-models] The menu's first row.
    static func modeMenu(_ state: EtoModeMenuState, send: @escaping (ChatMenuAction) -> Void) -> UIMenu {
        let more = UIAction(title: AppLocalized("More Models…"),
                            image: UIImage(systemName: "ellipsis.circle")) { _ in send(.moreModels) }
        if state.current == nil { more.state = .on; more.subtitle = state.modelName }
        var advanced: [UIMenuElement] = [more]
        if let thinking = state.thinking {
            let action = UIAction(title: AppLocalized("Thinking Level…"),
                                  image: UIImage(systemName: "brain")) { _ in send(.thinkingLevel) }
            action.subtitle = thinking
            advanced.append(action)
        }
        let modes = state.modes.map { mode in
            let action = UIAction(title: mode.title, image: UIImage(systemName: mode.symbol),
                                  state: mode == state.current ? .on : .off) { _ in send(.setMode(mode)) }
            action.subtitle = mode.hint
            return action
        }
        let menu = UIMenu(title: AppLocalized("Mode"),
                          image: UIImage(systemName: state.current?.symbol ?? "cpu"),
                          children: modes + [UIMenu(options: .displayInline, children: advanced)])
        menu.subtitle = state.subtitle
        return menu
    }
}

extension AIChatView {
    /// [fork-models]
    var etoModeMenuState: EtoModeMenuState {
        let display = SessionModelDisplay(store: configStore, draftGroupId: vm.initialGroupId, draftEntryId: vm.draftEntryId)
        let groupId: String?
        if let id = vm.sessionId, let binding = configStore.binding(for: id) {
            if case .group(let bound, _) = binding.primarySource { groupId = bound } else { groupId = nil }
        } else if vm.sessionId == nil, vm.draftEntryId != nil {
            groupId = nil
        } else {
            groupId = vm.initialGroupId ?? configStore.defaultPrimaryGroupId
        }
        let mode = EtoMode(groupId: groupId)
        let entry = vm.resolveCurrentEntry()
        let own = mode.flatMap { configStore.group(for: $0.groupId)?.memberEntryIds.first }
        let hasLevels = !vm.availableThinkingLevels.isEmpty
            && (vm.currentThinkingLevel.isEnabled || vm.currentModelSupportsReasoning)
        return EtoModeMenuState(
            modes: EtoModes.available(in: configStore),
            current: mode,
            modelName: display.displayName(for: vm.sessionId),
            standIn: own != nil && entry?.id != own ? entry?.model.displayName : nil,
            thinking: hasLevels ? vm.currentThinkingLevel.displayName : nil)
    }

    /// [fork-models] The only thing the header says about models: that this
    /// chat cannot run, or is about to run out.
    var etoModelProblem: String? {
        guard let entry = vm.resolveCurrentEntry(),
              configStore.instance(for: entry.providerInstanceId)?.hasAnyCredential == true else {
            return AppLocalized("Choose a model")
        }
        return ModelQuotaStatusDot.isLow(instanceId: entry.providerInstanceId, modelId: entry.baseModel.id)
            ? AppLocalized("Quota is low") : nil
    }
}

/// [fork-models] Settings: the mode of the main chat and of new threads.
struct EtoModeSettingsSection: View {
    @ObservedObject private var store = ProviderConfigStore.shared

    var body: some View {
        let modes = EtoModes.available(in: store)
        if !modes.isEmpty {
            Section {
                ForEach(modes) { mode in
                    let selected = EtoModes.current(in: store) == mode
                    Button {
                        EtoModes.setDefault(mode, store: store)
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: mode.title).foregroundStyle(.primary)
                                    Text(verbatim: mode.hint).font(.footnote).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: mode.symbol)
                            }
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            } header: {
                Text(verbatim: AppLocalized("Mode"))
            } footer: {
                Text(verbatim: AppLocalized("Used in your chat with Eto and in new threads. To change one thread, open its ••• menu."))
            }
        }
    }
}
