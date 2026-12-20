// Threads controls. The vertical system bar on iPhone Duo has its own buttons.
// Other layouts keep search and new thread together in the list's bottom inset.

import SwiftUI

extension ContentView {
    /// [UI-261025-02] Search: opens the search bar at the bottom of the list.
    /// Hidden while that bar is open, and while there is nothing to search.
    @ViewBuilder
    var homeSearchToolbarButton: some View {
        if (!sessions.isEmpty || EtoMainChat.shared.sessionId != nil) && !showSearchBar {
            // [T-ios-crash-objectdestroy-fab-uaf] Capture the channel only.
            Button { [fabActions] in
                fabActions.send(.openSearch)
            } label: {
                Label("Search threads...", systemImage: "magnifyingglass")
            }
        }
    }

    /// [UI-261025-02] New chat: a tap opens a new chat (the primary action);
    /// a long press opens the system menu with what the floating button's
    /// long press offered - a new chat with each model group. With no model
    /// groups it is a plain button. The system builds the long press (Menu
    /// primaryAction), so the item stays a real bar item.
    @ViewBuilder
    var homeNewChatToolbarButton: some View {
        let groups = Array(ProviderConfigStore.shared.config.modelGroups.prefix(10))
        // Menu / ForEach store their closures: hand them the channel, not
        // `self` (the stale ContentView copy crash family).
        let actions = fabActions
        if groups.isEmpty {
            Button { [actions] in
                actions.send(.newChat)
            } label: {
                Label("New Thread", systemImage: "plus")
            }
        } else {
            Menu {
                Section(AppLocalized("New Thread with Group")) {
                    ForEach(groups) { group in
                        Button { [actions] in
                            actions.send(.newChatInGroup(group.id))
                        } label: {
                            Label(group.name, systemImage: "square.stack.3d.up")
                        }
                    }
                }
            } label: {
                Label("New Thread", systemImage: "plus")
            } primaryAction: { [actions] in
                actions.send(.newChat)
            }
        }
    }

    /// [UI-261025-02] The bottom of the list: the search bar while searching,
    /// nothing otherwise (no floating buttons to make room for).
    @ViewBuilder
    var homeSearchRow: some View {
        if showSearchBar && (!sessions.isEmpty || EtoMainChat.shared.sessionId != nil) {
            searchBar
                .padding(.horizontal)
                .padding(.bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search threads", text: $searchText)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .onChange(of: searchFocused) { _, focused in
                        if focused { showSearchBar = true }
                    }
                    .onChange(of: searchText) { scheduleSearch() }
                    .onSubmit { searchFocused = false }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
            .onTapGesture { searchFocused = true }

            if searchFocused || !searchText.isEmpty || (homeUsesVerticalBar && !isWideLayout) {
                Button { dismissSearch() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(searchText.isEmpty ? Text("Cancel") : Text("Clear"))
            }
        }
        .padding(.leading, 17)
        .padding(.trailing, 6)
        .modifier(SearchBarSurface())
        .contentShape(.capsule)
        .onAppear { searchBarAppeared() }
    }

    // A GlassEffectContainer suppresses the long-press group menu here.
    // Keep the surfaces separate and let the safe-area inset follow the keyboard.
    var fabRow: some View {
        let newChat = newChatFAB
            .offset(x: fabDragOffset)
            .simultaneousGesture(fabGroupDrag)
        return HStack(spacing: 10) {
            if fabOnLeft { newChat }
            searchBar
            if !fabOnLeft { newChat }
        }
        .padding(.horizontal, 16)
        .avoidingFold()
        .capsuleProtectedFrame("homeFAB")
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private static var newChatIcon: some View {
        let icon = Image(systemName: "square.and.pencil")
            .font(.system(size: 20, weight: .medium))
            .frame(width: 48, height: 48)
        if #available(iOS 26.0, *) {
            icon.foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .circle)
        } else {
            icon.foregroundStyle(.primary)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
    }

    private var newChatFAB: some View {
        let actions = fabActions
        return Button { [actions] in
            actions.send(.newChat)
        } label: {
            Self.newChatIcon.contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New Thread")
        .contentShape(.contextMenuPreview, Circle())
        .contextMenu {
            let groups = Array(ProviderConfigStore.shared.config.modelGroups.prefix(10))
            if !groups.isEmpty {
                Section(AppLocalized("New Thread with Group")) {
                    ForEach(groups) { group in
                        Button { [actions] in
                            actions.send(.newChatInGroup(group.id))
                        } label: {
                            Label(group.name, systemImage: "square.stack.3d.up")
                        }
                    }
                }
            }
        }
    }

    private static let fabGroupSwitchDistance: CGFloat = 140

    /// Dragging the group towards the other edge moves it there (the
    /// `fabOnLeft` preference, "leading edge"). While a drag is under way a
    /// flag tells the action receiver to ignore the tap that ends
    /// it. Captures Bindings only.
    private var fabGroupDrag: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { [offset = $fabDragOffset, didDrag = $fabDidDrag] value in
                didDrag.wrappedValue = true
                offset.wrappedValue = value.translation.width
            }
            .onEnded { [onLeading = $fabOnLeft, offset = $fabDragOffset, didDrag = $fabDidDrag,
                        rightToLeft = layoutIsRightToLeft] value in
                // Screen x grows to the right; "towards the trailing edge" is
                // rightwards left-to-right and leftwards right-to-left.
                let towardTrailing = rightToLeft ? -value.predictedEndTranslation.width
                                                 : value.predictedEndTranslation.width
                var moveToLeading = onLeading.wrappedValue
                if onLeading.wrappedValue, towardTrailing > Self.fabGroupSwitchDistance { moveToLeading = false }
                if !onLeading.wrappedValue, -towardTrailing > Self.fabGroupSwitchDistance { moveToLeading = true }
                let changed = moveToLeading != onLeading.wrappedValue
                withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                    onLeading.wrappedValue = moveToLeading
                    offset.wrappedValue = 0
                }
                if changed { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    didDrag.wrappedValue = false
                }
            }
    }
}
