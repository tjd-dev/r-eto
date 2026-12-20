//
//  SidebarResizeHandle.swift
//  Minis
//
//  [UI-261025-04] The boundary between the two columns: a separator line
//  and a grip that drags the list column wider or narrower.
//

import SwiftUI

/// A small vertical grip with a finger-sized target. A material backing
/// keeps the grip visible against arbitrary page content at the edge.
struct EtoPullGrip: View {
    var leading = false
    var overContent = false

    var body: some View {
        Capsule()
            .fill(Color(uiColor: .secondaryLabel))
            .frame(width: 5, height: 36)
            .padding(5)
            .background {
                if overContent { Capsule().fill(.regularMaterial) }
            }
            .frame(width: 44, height: 56, alignment: leading ? .leading : .trailing)
            .contentShape(Rectangle())
    }
}

struct EtoPullTab: View {
    let leading: Bool
    let towardTrailing: Bool
    var reversePull: (() -> Void)? = nil
    let label: String
    let action: () -> Void
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        EtoPullGrip(leading: leading, overContent: true)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onEnded { value in
                    if Self.activates(value.translation, towardTrailing: towardTrailing,
                                      rightToLeft: direction == .rightToLeft) {
                        activate()
                    } else if let reversePull,
                              Self.activates(value.translation, towardTrailing: !towardTrailing,
                                             rightToLeft: direction == .rightToLeft) {
                        reversePull()
                    }
                })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { activate() }
    }

    private func activate() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { action() }
    }

    static func activates(_ travel: CGSize, towardTrailing: Bool, rightToLeft: Bool) -> Bool {
        if abs(travel.width) < 8 && abs(travel.height) < 8 { return true }
        let distance = towardTrailing != rightToLeft ? travel.width : -travel.width
        return distance >= 24 && distance > abs(travel.height)
    }
}

/// [UI-261025-04] Only drawn between two visible columns. Resizing uses
/// global coordinates because the boundary moves underneath the finger.
/// Tapping the grip or pulling past the minimum tucks the list away.
struct SidebarResizeHandle: View {
    @Binding var committed: Double
    @Binding var live: CGFloat?

    static let minWidth: CGFloat = 280

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.displayScale) private var displayScale
    @State private var dragStart: CGFloat?
    @AppStorage("splitColumnVisibility") private var storedVisibility = "all"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Half the window, never less than the minimum.
    static var maxWidth: CGFloat {
        max(minWidth, SceneMetrics.bounds.width * 0.5)
    }

    static func clamp(_ width: CGFloat) -> CGFloat {
        min(max(width, minWidth), maxWidth)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(Color(UIColor.separator))
                .frame(width: 1 / max(displayScale, 1))
                .frame(maxHeight: .infinity)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            EtoPullGrip(leading: true)
                .gesture(drag)
                .accessibilityElement()
                .accessibilityLabel(AppLocalized("Resize sidebar"))
                .accessibilityAction(named: Text("Hide Sidebar")) { collapse() }
                .accessibilityAdjustableAction { direction in
                    let step: CGFloat = 40
                    let base = CGFloat(committed)
                    let next = direction == .increment ? base + step : base - step
                    committed = Double(Self.clamp(next))
                }
        }
        .frame(width: 44)
    }

    private func collapse() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) {
            ContentView.columnVisibilityBinding($storedVisibility).wrappedValue = .detailOnly
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.width) >= 8 || dragStart != nil else { return }
                let start = dragStart ?? Self.clamp(CGFloat(committed))
                if dragStart == nil { dragStart = start }
                // Global x grows rightwards; the list column widens towards
                // its trailing side, which is leftwards right-to-left.
                let dx = layoutDirection == .rightToLeft ? -value.translation.width
                                                         : value.translation.width
                live = Self.clamp(start + dx)
            }
            .onEnded { value in
                let travel = value.translation
                let dx = layoutDirection == .rightToLeft ? -travel.width : travel.width
                let tapped = dragStart == nil && abs(dx) < 8 && abs(travel.height) < 8
                let pulledPastEdge = (dragStart ?? Self.clamp(CGFloat(committed))) + dx < Self.minWidth - 32
                if tapped || pulledPastEdge {
                    collapse()
                } else if let width = live {
                    committed = Double(width)
                }
                live = nil
                dragStart = nil
            }
    }
}

/// [UI-261025-09] Whether the split view's two columns are side by side -
/// the list column beside the detail, both fully visible - as opposed to the
/// list as a drawer over a dimmed detail (portrait iPad, iPhone Duo's inner
/// screen when narrow), collapsed into one column, or the list hidden. Read
/// from the hosting UISplitViewController's displayMode / isCollapsed - the
/// actual column state, not the device - by a zero-size view in the list
/// column, which re-reads it whenever it lays out, moves to a window or the
/// size class changes, and once more after a transition settles (a
/// drawer opening or closing is animated).
///
/// The view keeps the Binding only and writes on the next run loop turn,
/// never during a SwiftUI update (as VerticalBarProbe).
///
/// [FIX-261026-05] It also reports whether the list is a drawer over the
/// detail (`drawer`), read from the same display mode.
struct SplitColumnsProbe: UIViewRepresentable {
    @Binding var sideBySide: Bool
    @Binding var drawer: Bool
    /// [UI-261029-01] Given this probe, to answer for the chat page.
    var presence: ListDrawerPresence?

    final class ProbeView: UIView {
        var onChange: ((Bool, Bool) -> Void)?
        private var last: (sideBySide: Bool, drawer: Bool)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isHidden = true
            if #available(iOS 17.0, *) {
                registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (probe: ProbeView, _: UITraitCollection) in
                    probe.reportSoon()
                }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { reportSoon() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        /// Now, and again once a column transition has had time to finish.
        func reportSoon() {
            report()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.report() }
        }

        func report() {
            let mode = Self.displayMode(from: self)
            let value = (sideBySide: mode.map(Self.isSideBySide) ?? false,
                         drawer: mode.map(Self.isDrawer) ?? false)
            guard value.sideBySide != last?.sideBySide || value.drawer != last?.drawer else { return }
            last = value
            let onChange = onChange
            DispatchQueue.main.async { onChange?(value.sideBySide, value.drawer) }
        }

        /// The hosting split view's display mode, nil when it is collapsed
        /// into one column or not found.
        static func displayMode(from view: UIView) -> UISplitViewController.DisplayMode? {
            var responder: UIResponder? = view
            while let r = responder {
                if let split = (r as? UIViewController)?.splitViewController {
                    return split.isCollapsed ? nil : split.displayMode
                }
                responder = r.next
            }
            return nil
        }

        static func isSideBySide(_ mode: UISplitViewController.DisplayMode) -> Bool {
            switch mode {
            case .oneBesideSecondary, .twoBesideSecondary, .twoDisplaceSecondary:
                return true
            default:
                // secondaryOnly (list hidden), oneOverSecondary /
                // twoOverSecondary (a drawer over the detail).
                return false
            }
        }

        static func isDrawer(_ mode: UISplitViewController.DisplayMode) -> Bool {
            mode == .oneOverSecondary || mode == .twoOverSecondary
        }
    }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView(frame: .zero)
        presence?.probe = view
        let sideBySide = $sideBySide
        let drawer = $drawer
        view.onChange = { side, over in
            if sideBySide.wrappedValue != side { sideBySide.wrappedValue = side }
            if drawer.wrappedValue != over { drawer.wrappedValue = over }
        }
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        presence?.probe = uiView
        uiView.reportSoon()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ProbeView, context: Context) -> CGSize? {
        .zero
    }
}

/// [UI-261029-01] Whether the list is a drawer open over the chat, for the
/// chat page (the detail column), which must not raise the keyboard by itself
/// over it. Read-only: it reads the split view's display mode through the
/// probe at the moment it is asked - the same `isDrawer` as
/// `splitListIsDrawer` - instead of a copy of that state, so a drawer that
/// has just closed (a chat chosen in it) is already reported closed, and
/// nothing on the chat page re-renders when the drawer opens or closes.
///
/// Side by side, collapsed into one column or with the list hidden it is
/// false; the one-column stack has no probe and no presence at all.
final class ListDrawerPresence {
    weak var probe: UIView?

    var isOpen: Bool {
        guard let probe, let mode = SplitColumnsProbe.ProbeView.displayMode(from: probe) else { return false }
        return SplitColumnsProbe.ProbeView.isDrawer(mode)
    }
}

private struct ListDrawerPresenceKey: EnvironmentKey {
    static let defaultValue: ListDrawerPresence? = nil
}

extension EnvironmentValues {
    /// [UI-261029-01] Set on the split view's detail column only.
    var listDrawerPresence: ListDrawerPresence? {
        get { self[ListDrawerPresenceKey.self] }
        set { self[ListDrawerPresenceKey.self] = newValue }
    }
}
