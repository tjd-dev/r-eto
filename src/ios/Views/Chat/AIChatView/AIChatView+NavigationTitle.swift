//
//  AIChatView+NavigationTitle.swift
//  Minis - chat page (AIChatView)
//
//  AIChatView, navigation title: the principal toolbar content hosted by
//  ChatToolbarHost and its equatable keys, the title / model selector view,
//  speed tier and fast-mode availability, the thinking-level badge, and the
//  session title snapshot used by the title pill.
//
//  Map of the AIChatView files: AIChatView/AIChatView.swift.
//

import AVFoundation
import AVKit
import Combine
import PhotosUI
import QuickLook
import QuickLook
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WebKit

extension AIChatView {
    // MARK: - Navigation Title + Model Selector

    /// [T-ios-navbar-toolbar-host] Principal toolbar content, extracted from
    /// the old inline ToolbarItem so ChatToolbarHost can render it. Layout
    /// preserved verbatim:
    /// [T-navbar-title-centering] iOS 18 and below let the principal toolbar
    /// item shrink to its content width and anchor it left-of-center — wrap in
    /// an infinite-width HStack with bookend Spacers on legacy iOS. iOS 19+
    /// centres it on the bar only while it fits there, else pins it leading,
    /// so it goes through ChatNavGapCentredLayout [FIX-261025-21]. Both cap
    /// the width to (screen − ~140pt chrome) so long titles truncate instead
    /// of pushing through the trailing menu.
    @ViewBuilder
    var chatNavPrincipalContent: some View {
        // Cap the title width to (screen − chrome) on ALL versions.
        //
        // [NavTitleGestureTruncation 2026-07-24] iOS 19+ previously left the
        // titleView unconstrained, letting the system principal toolbar decide
        // the truncation width from whatever space the left/right bar items
        // leave. During an INTERACTIVE pop (edge-swipe), the system snapshots
        // the nav bar and interpolates bar-item positions; at some drag/cancel
        // frames the principal's available width widens, so lineLimit(1) stops
        // truncating and a long title momentarily "un-truncates" to its full
        // form — a jarring jump when the user cancels the swipe. Pinning an
        // explicit, version-stable cap makes the truncation point identical in
        // the steady state and every transition frame, so the title never
        // pops to full. Does not affect normal-length titles (they're under
        // the cap). This is a MITIGATION of the system snapshot behavior, not
        // a fix of it: the top-crop of the snapshot itself is UIKit-level and
        // out of SwiftUI's reach.
        let cap = max(120, SceneMetrics.bounds.width - 140)
        if #available(iOS 19, *) {
            // [FIX-261025-21] Centred between the bar's buttons, not on the bar.
            ChatNavGapCentredLayout {
                titleView
                    .frame(maxWidth: cap)
            }
        } else {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                titleView
                    .frame(maxWidth: cap)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// [T-ios-navbar-toolbar-host] Everything the toolbar DISPLAYS (principal
    /// title + trailing menu), snapshotted as one Equatable key gating the
    /// whole ToolbarContent rebuild.
    var chatToolbarKey: ChatToolbarKey {
        ChatToolbarKey(
            navTitle: navTitleKey,
            messagesEmpty: vm.messages.isEmpty,
            hasSession: vm.sessionId != nil,
            isForcePulling: isForcePulling,
            iCloudSyncEnabled: iCloudSyncEnabled,
            memoryEnabled: vm.memoryEnabled,
            showEnhancedCacheToggle: cached.vm.showEnhancedCacheToggle,
            enhancedCacheEnabled: cached.vm.enhancedCacheEnabled,
            showFastModeToggle: activeModelSupportsFastMode,
            speedTier: displayedSpeedTier,
            showUltrafast: activeModelSupportsUltrafast,
            overlayCloseEpoch: toolbarOverlayCloseEpoch,
            keepAwakeEnabled: keepAwakeThisChat,
            screenSaverNowEnabled: screenSaverNowThisChat,
            mode: etoModeMenuState  // [fork-models]
        )
    }

    /// [T-codex-fast-mode] True when the session's active model can use Fast
    /// Mode. Broadened from Codex-OAuth-only to: ANY
    /// Responses-API provider + a gpt-family model. Concretely the request
    /// must travel the Responses API path — providerType .openAIResponses
    /// (any credential/base, e.g. sub2api relays, which pass service_tier
    /// through), or the genuine Codex OAuth route (.openAI + OAuth + no
    /// custom base) — and the model id must contain "gpt" (mirrors the
    /// official fast catalog: gpt-5.6-sol/terra/luna, gpt-5.5, gpt-5.4).
    /// [T-codex-speed-tier] The chosen tier (tier key, else the legacy Bool).
    private var storedSpeedTier: SpeedTier {
        SpeedTier(rawValue: speedTierRaw) ?? (codexFastModeEnabled ? .fast : .standard)
    }

    /// [T-codex-speed-tier] Ultrafast is offered on top of Fast only for a
    /// whitelisted model on the Responses / Codex OAuth route — never xAI,
    /// whose Priority Processing has no Ultrafast. The whitelist and why it is
    /// one: SpeedTierSettings.supportsUltrafast.
    var activeModelSupportsUltrafast: Bool {
        guard activeModelSupportsFastMode else { return false }
        let display = SessionModelDisplay(store: configStore, draftGroupId: vm.initialGroupId, draftEntryId: vm.draftEntryId)
        guard let (instance, modelId) = display.resolvedInstanceAndModel(for: vm.sessionId),
              instance.providerType != .xAI else { return false }
        return SpeedTierSettings.supportsUltrafast(modelId: modelId)
    }

    /// [T-codex-speed-tier] The tier the menu and the badge show — the one the
    /// request will use: Ultrafast chosen but not offered for this model reads
    /// (and is sent) as Fast.
    var displayedSpeedTier: SpeedTier {
        guard activeModelSupportsFastMode else { return .standard }
        let stored = storedSpeedTier
        if stored == .ultrafast, !activeModelSupportsUltrafast { return .fast }
        return stored
    }

    var activeModelSupportsFastMode: Bool {
        let display = SessionModelDisplay(store: configStore, draftGroupId: vm.initialGroupId, draftEntryId: vm.draftEntryId)
        guard let (instance, modelId) = display.resolvedInstanceAndModel(for: vm.sessionId) else { return false }
        // [T-xai-priority-processing] xAI Priority Processing is the same
        // user-facing feature (pay more, go faster) reached through the same
        // "…" menu switch, so xAI models offer it too. Checked BEFORE the
        // gpt-family guard below: xAI ships grok-*, so requiring "gpt" in the
        // model id would silently never show the switch. Provider-type match
        // rather than a URL sniff, mirroring how the OpenAI branches identify
        // their route; the request-side `isXAI` host check in OpenAIProvider
        // stays as the second gate.
        if instance.providerType == .xAI { return true }
        guard modelId.lowercased().contains("gpt") else { return false }
        if instance.providerType == .openAIResponses { return true }
        return instance.providerType == .openAI
            && instance.credentialType == .oauth
            && (instance.customBaseURL?.isEmpty ?? true)
    }

    /// [T-ios-navbar-principal-streaming-stability] Snapshot of everything
    /// titleView displays — must stay in lockstep with titleView's reads
    /// (see NavTitleKey doc). Cheap to compute per body pass.
    private var navTitleKey: NavTitleKey {
        #if DEBUG
        NavbarEvalStats.toolbarPass += 1
        #endif
        let sessionTitle: String? = (titlePillSession?.title?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? etoUntitledThread  // [fork-threads]
        return NavTitleKey(
            sessionTitle: sessionTitle,
            canEditTitle: titlePillSession != nil,
            soulName: soulName,
            modelProblem: etoModelProblem,  // [fork-models]
            thinkingLevelName: vm.currentThinkingLevel.displayName,
            titleLocked: titleIsVisuallyLocked
        )
    }

    // The Duo overlay has no navigation bar behind it. Keep just the title
    // and model warning legible while the transcript scrolls past.
    var floatingChatTitle: some View {
        titleView
            .padding(.horizontal, 14)
            .padding(.vertical, 4)
            .floatingGlass(Capsule())
    }

    private var titleView: some View {
        let problem = etoModelProblem  // [fork-models]
        let legacyLayout = !ProcessInfo.processInfo.isiOSAppOnMac && {
            if #available(iOS 26, *) { return false }
            return true
        }()

        // The main title opens the thread menu. In a thread the title
        // still opens its editor directly.
        let sessionTitle: String? = (titlePillSession?.title?.trimmingCharacters(in: .whitespacesAndNewlines))
            .flatMap { $0.isEmpty ? nil : $0 } ?? etoUntitledThread  // [fork-threads]
        let canEditTitle = titlePillSession != nil

        let main = EtoMainChat.shared.isMain(vm.sessionId ?? draftId)
        let title = main ? soulName : (sessionTitle ?? soulName)
        return VStack(spacing: legacyLayout ? -3 : -2) {
            HStack(spacing: 5) {
                if !vm.messages.isEmpty {
                    let size: CGFloat = problem == nil ? 36 : 24
                    EtoConversationSprite(vm: vm, voice: voiceVM)
                        .frame(width: size, height: size)
                        .fixedSize()
                }
                if main {
                    EtoThreadMenu(title: title, canEdit: canEditTitle, compact: problem != nil) {
                        titlePillEditSession = titlePillSession
                    }
                } else {
                    Button {
                        if let s = titlePillSession { titlePillEditSession = s }
                    } label: {
                        Text(verbatim: title)
                            .minimumScaleFactor(legacyLayout ? 0.85 : 1.0)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canEditTitle)
                }
            }
            .font(.system(size: legacyLayout ? 13 : 16, weight: .semibold))
            .foregroundStyle(ChatColors.primaryText)
            // [fork-models] The model picker, provider line and thinking badge
            // that sat here are in the "..." menu (EtoModeViews).
            if let problem {
                Button {
                    showModelPicker = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                        Text(verbatim: problem).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.caption2)
                    .foregroundStyle(Color.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, legacyLayout ? 2 : 3)
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the model picker", comment: "VoiceOver hint for the model picker button"))
            }
        }
        // [T-navbar-title-clip 2026-05-21] Nudge the whole legacy title
        // stack down so the first row clears the status-bar / Dynamic
        // Island band. iOS 16-18 baseline-aligns the `.principal` item
        // to the toolbar title baseline — adding top padding on the
        // OUTER stack shifts its rendered position downward without
        // resizing any individual row. iOS 26 leaves at 0 (liquid
        // glass centers correctly).
        .padding(.top, legacyLayout ? 6 : 0)
        // iOS 26+: fix height to match liquid-glass navbar; older OS: let it size naturally
        .modifier(NavTitleFrameModifier())
        // [T-navbar-title-fontsize] Lock the entire principal-toolbar
        // title stack to the standard (.large) Dynamic Type size. Users
        // with system / app font scaling cranked up were having the
        // model name + "provider · model" subtitle overflow the navbar
        // band and clip. The numeric sizes used above (16/.caption2/9)
        // still scale with Dynamic Type by default; clamping the
        // environment here freezes them at the design baseline without
        // having to rewrite every Text modifier individually.
        .dynamicTypeSize(.large)
        // Blur the title (and model/provider subtitle) while the session
        // is locked, mirroring the chat body's SessionLockGateOverlay.
        // `SessionLockStore.isVisuallyLocked` is the single source of
        // truth — the same helper drives the gate overlay and the chat
        // list row, so all three sites lock and unlock in lockstep.
        .blur(radius: titleIsVisuallyLocked ? 8 : 0)
        .allowsHitTesting(!titleIsVisuallyLocked)
        .animation(.easeInOut(duration: 0.15), value: titleIsVisuallyLocked)
    }

    /// True when the current session's navbar title must render blurred —
    /// observed via `@ObservedObject lockStore` so toggles to the lock
    /// state push a re-render of the toolbar synchronously with the gate.
    var titleIsVisuallyLocked: Bool {
        guard let sid = vm.sessionId, !sid.isEmpty else { return false }
        return lockStore.isVisuallyLocked(sid)
    }

    // MARK: - Session Title Snapshot

    func refreshTitlePillSession() {
        guard let sid = vm.sessionId else {
            titlePillSession = nil
            return
        }
        // ChatStore is an actor — must await off the main actor. Bouncing
        // back to the main actor before mutating @State avoids the strlen /
        // SQLite data race that crashed when called synchronously from the
        // view body (concurrent with sync engine writes).
        Task {
            let next = await ChatStore.shared.getSession(sid)
            await MainActor.run {
                guard sid == vm.sessionId else { return }
                if next?.id != titlePillSession?.id
                    || next?.title != titlePillSession?.title
                    || next?.category != titlePillSession?.category {
                    // Direct replace — animating the toolbar title makes the
                    // old "Minis" string slide before the real title swaps
                    // in, which looks broken. SwiftUI's default crossfade
                    // for non-animated text changes is what we want.
                    titlePillSession = next
                }
            }
        }
    }
}

/// [FIX-261025-21] Centres the chat title between the navigation bar's
/// leading and trailing buttons.
///
/// On iOS 19+ UIKit sizes a `.principal` item to its ideal width and centres
/// it on the whole bar when it fits there; when it does not - the trailing
/// side is much wider than the leading one - it pins the item leading, right
/// after the leading button (measured on the iPad simulator, 669 pt bar,
/// 218 pt title: centre 175 pt where the gap's centre is 234 pt). On iPhone
/// Duo's inner screen the status bar sits beside "..." in the bar's
/// trailing corner, so the title landed beside the sidebar button. A
/// `.frame(maxWidth: .infinity)` does not help: the ideal width is still the
/// text's.
///
/// This layout's ideal width is unbounded, so UIKit always takes the pinned
/// path and offers it the whole gap between the buttons; the title is then
/// centred in that gap itself. Where the two sides are equal (iPhone) the
/// gap's centre is the bar's, so nothing moves there. A title longer than
/// the gap still truncates (the child is offered the bounds' width).
///
/// [FIX-261102-18] A back swipe that is cancelled leaves UIKit's bar host at
/// the ideal width, inside a title container still as wide as the gap. Centred
/// on those bounds the title sat 50,000 pt off screen: the bar kept Back and
/// "...", and the title and model rows were gone until the chat was reopened.
/// So bounds at the ideal width are not a real gap. The title is centred in the
/// last gap UIKit really gave, measured from the host's leading edge, which
/// stays on the container's.
private struct ChatNavGapCentredLayout: Layout {
    struct Cache {
        var gapWidth: CGFloat?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }
    /// The default rebuilds the cache, which would lose the gap.
    func updateCache(_ cache: inout Cache, subviews: Subviews) {}

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ChatNavGap.greedyWidth
        let height = child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height)).height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let child = subviews.first else { return }
        let gap = ChatNavGap.width(bounds: bounds.width, lastGap: cache.gapWidth, barWidth: SceneMetrics.bounds.width)
        if ChatNavGap.isRealGap(bounds.width) { cache.gapWidth = gap }
        child.place(at: CGPoint(x: bounds.minX + gap / 2, y: bounds.midY),
                    anchor: .center,
                    proposal: ProposedViewSize(width: gap, height: bounds.height))
    }
}

// BEGIN ChatNavGap
/// [FIX-261102-18] Which width the title is laid out in.
enum ChatNavGap {
    /// Ideal width reported when UIKit asks without a width: larger than any
    /// bar, so the item never counts as fitting on the bar's centre.
    static let greedyWidth: CGFloat = 100_000
    /// Bar buttons and their margins on one side, for a title with no gap on
    /// record yet.
    static let typicalSideInset: CGFloat = 76

    static func isRealGap(_ boundsWidth: CGFloat) -> Bool {
        boundsWidth < greedyWidth
    }

    static func width(bounds: CGFloat, lastGap: CGFloat?, barWidth: CGFloat) -> CGFloat {
        if isRealGap(bounds) { return bounds }
        return lastGap ?? max(120, barWidth - 2 * typicalSideInset)
    }
}
// END ChatNavGap
