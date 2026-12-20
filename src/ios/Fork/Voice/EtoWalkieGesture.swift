import SwiftUI
import UIKit

/// Observe a one-finger pull alongside the transcript's own pan. Sampling the
/// scroll position at touch-down excludes a drag that scrolls up to the top.
struct EtoWalkieGesture: UIViewControllerRepresentable {
    let walkie: EtoWalkie
    let actions: ComposerActionChannel
    let enabled: Bool

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.walkie = walkie
        observer.actions = actions
        return observer
    }

    func updateUIViewController(_ observer: Observer, context: Context) {
        observer.enabled = enabled
    }

    final class Observer: UIViewController, UIGestureRecognizerDelegate {
        weak var walkie: EtoWalkie?
        weak var actions: ComposerActionChannel?
        var enabled = false
        private var pull: EtoWalkiePull?
        private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handle))

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = false
            pan.delegate = self
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            parent?.view.addGestureRecognizer(pan)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            pan.view?.removeGestureRecognizer(pan)
            walkie?.cancel()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard enabled, touch.type == .direct, walkie?.phase == .idle,
                  view.bounds.contains(touch.location(in: view)), let hit = touch.view else { return false }
            var current: UIView? = hit
            while let child = current {
                if let list = child as? NoAnimationCollectionView {
                    return EtoWalkiePull.canBegin(offset: list.contentOffset.y, inset: list.adjustedContentInset.top,
                                                   decelerating: list.isDecelerating)
                        && SidebarEdgeSwipe.Coordinator.bodyCanStart(at: touch.location(in: nil), on: hit)
                }
                if child is UIControl { return false }
                if let scroll = child as? UIScrollView, scroll.isScrollEnabled,
                   scroll.contentSize.height > scroll.bounds.height + 1 { return false }
                current = child.superview
            }
            return false
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let v = pan.velocity(in: view)
            return enabled && v.y > abs(v.x) * 1.7
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other === (other.view as? NoAnimationCollectionView)?.panGestureRecognizer
        }

        @objc private func handle(_ pan: UIPanGestureRecognizer) {
            guard let walkie, let actions else { return }
            if pan.state == .began { pull = EtoWalkiePull() }
            guard let step = pull?.move(pan.translation(in: nil)) else { return }
            guard enabled, step != .cancel else {
                pull = nil
                walkie.cancel()
                return
            }
            switch pan.state {
            case .began, .changed:
                walkie.pull(step, actions: actions)
            case .ended:
                pull = nil
                walkie.release(actions)
            default:
                pull = nil
                walkie.cancel()
            }
        }
    }
}

struct EtoWalkieFeedback: View {
    @ObservedObject var walkie: EtoWalkie
    let bottomInset: CGFloat

    var body: some View {
        switch walkie.phase {
        case .idle, .pressing:
            EmptyView()
        case .pulling:
            prompt("Pull down to talk", symbol: "arrow.down")
        case .holding:
            prompt("Hold to talk", symbol: "mic")
        case .recording(let started):
            VStack(spacing: 0) {
                VStack(spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill").foregroundStyle(EtoPalette.accentColor)
                        Text("Listening")
                        Text(started, style: .timer).monospacedDigit().fixedSize().foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.semibold))
                    Text("Release to send · Slide up to cancel")
                        .font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
                .accessibilityElement(children: .combine)
                EtoWalkieGlow(meter: walkie.meter)
                    .frame(height: 76)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: 540, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, max(0, bottomInset - 14))
            .allowsHitTesting(false)
        case .transcribing:
            HStack(spacing: 10) {
                ProgressView()
                Text("Transcribing…")
                Button("Cancel") { walkie.cancel() }
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
        }
    }

    private func prompt(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 12)
            .allowsHitTesting(false)
    }
}

/// Newest microphone energy at the center, fading out toward both edges.
/// The soft light and the fine contour share one path. Silence flattens
/// both, without a repeating animation or a continuously running clock.
private struct EtoWalkieGlow: View {
    @ObservedObject var meter: EtoWalkieMeter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let samples = meter.levels
        let peak = samples.first ?? 0
        let still = reduceMotion
        let solid = reduceTransparency
        let blue = EtoPalette.color(.ultramarine, scheme)
        let teal = EtoPalette.color(.lagoon, scheme)
        let gold = EtoPalette.color(.butter, scheme)
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [.clear, teal, blue, gold, blue, teal, .clear]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            var wave = Path()
            var previous = CGPoint(x: 0, y: center.y)
            wave.move(to: previous)
            for index in -(samples.count - 1)...(samples.count - 1) {
                let n = abs(index)
                let position = Double(index) / Double(samples.count - 1)
                let energy = still ? 0 : samples[n]
                let envelope = 1 - position * position
                let height = energy * envelope * center.y * 0.84
                let point = CGPoint(x: center.x * (1 + position),
                                    y: center.y - height * cos(Double(n) * 0.88))
                // Join midpoints so each sample controls the curve without
                // forcing a horizontal tangent at every sample.
                let midpoint = CGPoint(x: (point.x + previous.x) / 2, y: (point.y + previous.y) / 2)
                wave.addQuadCurve(to: midpoint, control: previous)
                previous = point
            }
            wave.addLine(to: previous)
            if !solid {
                var halo = context
                halo.addFilter(.blur(radius: 14))
                halo.opacity = 0.48 + peak * 0.38
                halo.stroke(wave, with: shading, lineWidth: 20 + peak * 14)
                var bloom = context
                bloom.addFilter(.blur(radius: 4))
                bloom.stroke(wave, with: shading, lineWidth: 5 + peak * 4)
            }
            context.opacity = solid ? 1 : 0.66 + peak * 0.34
            context.stroke(wave, with: shading, lineWidth: (solid ? 3 : 1.8) + peak * 1.4)
        }
        .accessibilityHidden(true)
    }
}
