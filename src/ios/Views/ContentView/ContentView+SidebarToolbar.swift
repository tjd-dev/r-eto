//
//  ContentView+SidebarToolbar.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  Toolbar items for the thread list.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI

extension ContentView {
    // MARK: - Sidebar Toolbar

    /// [UI-261025-02] Whether the bottom-bar group (search, new chat) is up:
    /// one column, not selecting, past onboarding.
    /// [FIX-261027-01] And only in the system's vertical bar (iPhone Duo's
    /// outer screen). The trial put them in the bottom bar on every iPhone,
    /// where they became one small capsule in the middle of the bottom edge;
    /// one column on a horizontal bar has the floating buttons in the bottom
    /// corners again (fabRow, in the stack list's bottom inset).
    var showsHomeBottomBarItems: Bool {
        homeUsesVerticalBar && !isWideLayout && !isSelecting
            && !hidesFABForOnboarding(listIsEmpty: filteredSessions.isEmpty)
    }

    /// [UI-261025-05] The home list shows read replies as an item of the
    /// system's vertical bar, so the floating capsule steps aside
    /// (SpeechCapsulePlacement, owner "home"). Not on a horizontal bar, in two
    /// columns, or while the group is down - the capsule is as before there.
    var homeBarOwnsSpeechControls: Bool { homeUsesVerticalBar && showsHomeBottomBarItems }

    var usesSplitRail: Bool { isWideLayout && homeUsesVerticalBar }

    @ToolbarContentBuilder
    var splitRailControls: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            if usesSplitRail {
                if !etoBrowser.isPresented { browserTools }
                settingsButton
            }
        }
    }

    private var settingsButton: some View {
        Button {
            activeToolSheet = .settings
        } label: {
            // [UI-261024-01] Title + symbol: the bar shows the symbol,
            // the system overflow menu and VoiceOver the title.
            Label {
                Text("Settings")
            } icon: {
                Image(systemName: "gear")
                    // [FIX-261024-07] A mounted folder needs re-selecting.
                    .overlay(alignment: .topTrailing) {
                        MountReauthorizationDot().offset(x: 3, y: -3)
                    }
            }
        }
    }

    private var browserTools: some View {
        Menu {
            Button {
                if isWideLayout, let chat = etoBrowser.visibleChat,
                   chat.sessionId.map({ !SessionLockStore.shared.isVisuallyLocked($0) }) ?? true {
                    etoBrowser.open(chat)
                } else {
                    etoBrowser.openStandalone()
                }
            } label: {
                Label("Open Browser", systemImage: "globe")
            }
            Button {
                activeToolSheet = .browserManagement
            } label: {
                Label("Browser Settings", systemImage: "globe.badge.chevron.backward")
            }
            if #available(iOS 17.0, *), SyncV2Bootstrap.isEnabled {
                Button { activeToolSheet = .syncMigrationDetail } label: {
                    Label("iCloud Sync", systemImage: "icloud")
                }
            }
            Menu {
                EtoDetailsToggle()
                Button { showTerminal = true } label: {
                    Label("Shell Terminal", systemImage: "terminal")
                }
                Button { activeToolSheet = .rootfsManagement } label: {
                    Label("Rootfs Management", systemImage: "externaldrive")
                }
            } label: { Label("Advanced", systemImage: "slider.horizontal.3") }
            #if DEBUG
            Divider()
            // [debug] Keep Screen Awake — disables auto-lock while the app
            // is foregrounded. Tap toggles; a checkmark shows the current
            // state. Memory-only (not persisted). DEBUG builds only.
            Button {
                keepScreenAwake.toggle()
                IdleTimerLease.set(.debugMenu, held: keepScreenAwake, reason: "debug menu")
            } label: {
                Label("Keep Screen Awake", systemImage: keepScreenAwake ? "checkmark.circle.fill" : "sun.max")
            }
            #endif
        } label: {
            Label("Tools", systemImage: "globe")
        }
    }

    @ToolbarContentBuilder
    var sidebarToolbarContent: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .principal) {
                // [T-ios-ipad-sidebar-title-offcentre] Same width claim as the
                // idle title below — this label is LONGER ("Select Sessions"
                // vs a short SOUL name) and shares the bar with Cancel and
                // Select All, so the narrow sidebar column squeezes it harder.
                Text(selectedIds.isEmpty ? "Select Sessions" : "\(selectedIds.count) Selected")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } else if !etoGreetingIsHeader {
            ToolbarItem(placement: .principal) {
                // Centre the title over any network badges regardless of button widths.
                NavBarCenteredTitle {
                    VStack(spacing: 1) {
                        Text("Threads")
                            .font(.system(size: 18.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        NetworkStatusBadges()
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarLeading) {
            if isSelecting {
                Button("Cancel") {
                    isSelecting = false
                    selectedIds.removeAll()
                }
            } else {
                if usesSplitRail {
                    Button {
                        Self.columnVisibilityBinding($storedColumnVisibility).wrappedValue = .detailOnly
                    } label: {
                        Label("Hide Sidebar", systemImage: "sidebar.leading")
                    }
                } else {
                    settingsButton
                }
            }
        }
        .minisVisibilityPriority(.high)
        ToolbarItem(placement: .topBarTrailing) {
            if isSelecting {
                Button(selectedIds.count == sessions.count ? "Deselect All" : "Select All") {
                    if selectedIds.count == sessions.count {
                        selectedIds.removeAll()
                    } else {
                        selectedIds = Set(sessions.map(\.id))
                    }
                }
            } else if hasAlarms {
                Button {
                    showAlarmList = true
                } label: {
                    Label("Alarms", systemImage: "alarm")
                }
            }
        }
        .minisVisibilityPriority(.low)
        ToolbarItem(placement: .topBarTrailing) {
            if !isSelecting {
                if !usesSplitRail { browserTools }
            }
        }
        .minisVisibilityPriority(.standard)
        // [UI-261025-02] Search and new chat as bottom-bar items, search
        // first: in iPhone Duo's vertical bar the system stacks them at the
        // bottom of the column (search above new chat, as Messages), on a
        // horizontal bar they sit in the bottom bar. One group, no spacers;
        // the group outranks every other item, so when the column runs short
        // the others overflow first. Not while selecting (the selection
        // toolbar owns the bottom), nor before onboarding has a model group
        // to chat with (as the floating buttons did).
        ToolbarItemGroup(placement: .bottomBar) {
            // [UI-261025-04] One column only; two columns use the floating
            // buttons (fabRow). [FIX-261027-01] And only in the vertical bar.
            if showsHomeBottomBarItems {
                // [UI-261025-05] In the vertical bar, read replies' controls
                // (while they exist) sit above search: added and removed at
                // the top of the group, so search and new chat stay put at
                // the column's bottom edge.
                if homeBarOwnsSpeechControls && speechPresence.isActive {
                    ReadRepliesBarItem()
                }
                homeSearchToolbarButton
                homeNewChatToolbarButton
            }
        }
        .minisVisibilityPriority(.highest)
    }
}
