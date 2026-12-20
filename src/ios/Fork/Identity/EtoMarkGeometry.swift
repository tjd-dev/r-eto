//
//  EtoMarkGeometry.swift
//  Fork - the circles behind the Eto mark, and how they drift.
//
//  Two compositions from the owner's "Blob Identity" canvas: the app icon
//  (Icon.dc.html, a 1024 plate) and Welcome A (Main.dc.html, a 390 x 520
//  art box). Each field is a few circles merged by a goo threshold: a
//  Gaussian blur, then alpha' = scale * alpha + offset, clamped. One colour
//  per field; fields are painted bottom to top in the order given here.
//
//  Drift reproduces the welcome's CSS: `animation: dX <base>s ease-in-out
//  <delay>s infinite alternate`, with the base duration multiplied by one
//  speed factor (the canvas's `--spd`, 2.75; larger is slower) and the
//  delay left unscaled, as in Main.dc.html. The still frame is the base
//  position; a drifting frame is still + level * (drift(tau) - drift(0)),
//  so the first animated frame equals the still one and Reduce Motion is
//  the still frame.
//
//  Foundation-only (CoreGraphics types only) so the harness tests it and
//  the asset script compiles it on macOS.
//

import CoreGraphics
import Foundation

/// A drift class from the welcome mockup: a translation vector in art
/// pixels (390 wide), a base duration and a negative start delay.
enum EtoDrift: String, CaseIterable, Sendable {
    case a, b, c, d, e, f

    var vector: CGVector {
        switch self {
        case .a: return CGVector(dx: 10, dy: -7)
        case .b: return CGVector(dx: -9, dy: 8)
        case .c: return CGVector(dx: 6, dy: 10)
        case .d: return CGVector(dx: -10, dy: -5)
        case .e: return CGVector(dx: 12, dy: 3)
        case .f: return CGVector(dx: -4, dy: -12)
        }
    }

    /// Seconds at speed 1.
    var baseDuration: Double {
        switch self {
        case .a: return 9
        case .b: return 11
        case .c: return 8
        case .d: return 12
        case .e: return 10
        case .f: return 7
        }
    }

    /// The CSS `animation-delay`, negative so nothing starts in sync.
    var delay: Double {
        switch self {
        case .a: return -2
        case .b: return -5
        case .c: return -1
        case .d: return -7
        case .e: return -3
        case .f: return -4
        }
    }

    /// The eased, alternating progress (0...1) at `tau` seconds.
    func progress(at tau: Double, speed: Double) -> Double {
        let duration = baseDuration * max(speed, 0.01)
        let elapsed = max(tau - delay, 0)
        let cycle = elapsed.truncatingRemainder(dividingBy: duration * 2)
        var p = cycle / duration
        if p > 1 { p = 2 - p }
        // `alternate` plays the reverse leg with the timing function mirrored;
        // ease-in-out is symmetric, so easing the folded progress is the same.
        return EtoDrift.cssEaseInOut(p)
    }

    /// CSS `ease-in-out`: cubic-bezier(0.42, 0, 0.58, 1), solved for x by
    /// bisection (x is monotone in s; 40 halvings land within 1e-12).
    static func cssEaseInOut(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let m = 1 - s
            return 3 * m * m * s * p1 + 3 * m * s * s * p2 + s * s * s
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if bezier(mid, 0.42, 0.58) < x { lo = mid } else { hi = mid }
        }
        return bezier((lo + hi) / 2, 0, 1)
    }

    /// The translation at `tau`, in art pixels.
    func offset(at tau: Double, speed: Double) -> CGVector {
        let p = progress(at: tau, speed: speed)
        return CGVector(dx: vector.dx * p, dy: vector.dy * p)
    }
}

struct EtoCircle: Equatable, Sendable {
    var center: CGPoint
    var radius: CGFloat
    /// Nil never moves.
    var drift: EtoDrift?

    init(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ drift: EtoDrift? = nil) {
        center = CGPoint(x: x, y: y)
        radius = r
        self.drift = drift
    }

    var frame: CGRect {
        CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }
}

/// One colour field.
struct EtoBlobGroup: Equatable, Sendable {
    var paint: EtoPaint
    /// Gaussian sigma in composition units.
    var sigma: CGFloat
    /// False draws the circles crisp (the welcome's lone Ultramarine dot).
    var gooey: Bool
    var circles: [EtoCircle]
}

enum EtoMarkComposition: Sendable {
    case icon
    case welcome

    /// The design's coordinate space.
    var canvasSize: CGSize {
        switch self {
        case .icon: return CGSize(width: 1024, height: 1024)
        case .welcome: return CGSize(width: 390, height: 520)
        }
    }

    /// feColorMatrix alpha row: alpha' = scale * alpha + offset.
    var alphaScale: Double {
        switch self {
        case .icon: return 20
        case .welcome: return 18
        }
    }

    var alphaOffset: Double {
        switch self {
        case .icon: return -9
        case .welcome: return -8
        }
    }

    /// The blurred coverage at which the threshold crosses 0.5.
    var edgeAlpha: Double {
        (0.5 - alphaOffset) / alphaScale
    }

    /// Fields in paint order, bottom to top.
    var groups: [EtoBlobGroup] {
        switch self {
        case .icon:
            return [
                EtoBlobGroup(paint: .ink, sigma: 30, gooey: true, circles: [
                    EtoCircle(330, 560, 180, .a), EtoCircle(520, 640, 165, .c), EtoCircle(700, 570, 150, .d),
                ]),
                EtoBlobGroup(paint: .butter, sigma: 30, gooey: true, circles: [
                    EtoCircle(530, 800, 86, .b), EtoCircle(634, 822, 60, .e),
                ]),
                EtoBlobGroup(paint: .lagoon, sigma: 30, gooey: true, circles: [
                    EtoCircle(330, 620, 96, .e), EtoCircle(420, 662, 64, .f),
                ]),
                EtoBlobGroup(paint: .ultramarine, sigma: 30, gooey: true, circles: [
                    EtoCircle(722, 612, 70, .b),
                ]),
                EtoBlobGroup(paint: .flightOrange, sigma: 30, gooey: true, circles: [
                    EtoCircle(650, 290, 100, .a), EtoCircle(752, 332, 68, .d),
                ]),
            ]
        case .welcome:
            return [
                EtoBlobGroup(paint: .ink, sigma: 16, gooey: true, circles: [
                    EtoCircle(108, 252, 72, .a), EtoCircle(202, 290, 66, .c), EtoCircle(290, 258, 60, .d),
                ]),
                EtoBlobGroup(paint: .butter, sigma: 12, gooey: true, circles: [
                    EtoCircle(214, 398, 40, .b), EtoCircle(262, 410, 28, .e),
                ]),
                EtoBlobGroup(paint: .lagoon, sigma: 12, gooey: true, circles: [
                    EtoCircle(118, 296, 44, .e), EtoCircle(160, 316, 30, .f),
                ]),
                EtoBlobGroup(paint: .ultramarine, sigma: 12, gooey: false, circles: [
                    EtoCircle(300, 288, 28, .b),
                ]),
                EtoBlobGroup(paint: .flightOrange, sigma: 12, gooey: true, circles: [
                    EtoCircle(272, 118, 44, .a), EtoCircle(318, 136, 30, .d),
                ]),
            ]
        }
    }

    /// The largest sigma of any field.
    var maxSigma: CGFloat {
        groups.map(\.sigma).max() ?? 0
    }

    /// The union of the still-frame circles, in composition units.
    var artRect: CGRect {
        var rect: CGRect?
        for group in groups {
            for circle in group.circles {
                rect = rect.map { $0.union(circle.frame) } ?? circle.frame
            }
        }
        return rect ?? .zero
    }

    /// `artRect` grown by one sigma on every side, so the gooey fillets and
    /// the drift never clip when the art is fitted on its own.
    var paddedArtRect: CGRect {
        artRect.insetBy(dx: -maxSigma, dy: -maxSigma)
    }

    /// The welcome vectors are in pixels of a 314-unit-wide art box; other
    /// compositions scale by their own art width.
    var driftReferenceWidth: CGFloat {
        EtoMarkComposition.welcome.artRect.width
    }
}

/// When a mark started or stopped moving. Level eases to 0 over `settle`
/// after a stop so the orbits never snap. Started again before a settle has
/// finished, the mark keeps its phase and level eases back up to 1 from
/// where it was, so it never snaps that way either.
struct EtoMarkClock: Equatable, Sendable {
    /// The phase origin.
    var activatedAt: Date?
    var deactivatedAt: Date?
    var settle: TimeInterval = 0.6
    /// When a stop was cut short by a new start (the ease back up).
    private(set) var resumedAt: Date?
    /// The level the current ease started from: down after a stop, or up
    /// after a resume.
    private(set) var rampFrom: Double = 1

    mutating func activate(at date: Date) {
        if activatedAt != nil, deactivatedAt != nil {
            let now = level(at: date)
            if now > 0 {
                // Still settling: keep the phase, ease back up.
                rampFrom = now
                resumedAt = date
            } else {
                activatedAt = date
                resumedAt = nil
                rampFrom = 1
            }
        } else if activatedAt == nil {
            activatedAt = date
            resumedAt = nil
            rampFrom = 1
        }
        deactivatedAt = nil
    }

    mutating func deactivate(at date: Date) {
        guard activatedAt != nil, deactivatedAt == nil else { return }
        rampFrom = level(at: date)
        resumedAt = nil
        deactivatedAt = date
    }

    /// 0 = still, 1 = drifting.
    func level(at date: Date) -> Double {
        guard activatedAt != nil else { return 0 }
        if let off = deactivatedAt {
            let since = date.timeIntervalSince(off)
            guard since < settle, settle > 0 else { return 0 }
            let p = max(since, 0) / settle
            return rampFrom * (0.5 + 0.5 * cos(Double.pi * p))
        }
        if let on = resumedAt {
            let since = date.timeIntervalSince(on)
            guard since < settle, settle > 0 else { return 1 }
            let p = max(since, 0) / settle
            return rampFrom + (1 - rampFrom) * (0.5 - 0.5 * cos(Double.pi * p))
        }
        return 1
    }

    /// Seconds since activation; 0 is the still frame.
    func phase(at date: Date) -> Double {
        guard let on = activatedAt else { return 0 }
        return max(date.timeIntervalSince(on), 0)
    }

    func isAnimating(at date: Date) -> Bool {
        level(at: date) > 0
    }
}

extension EtoMarkComposition {
    /// Maps composition units into `rect` so that `source` fills it with
    /// aspect preserved and centred.
    static func fitTransform(from source: CGRect, into rect: CGRect) -> CGAffineTransform {
        guard source.width > 0, source.height > 0 else { return .identity }
        let scale = min(rect.width / source.width, rect.height / source.height)
        let fitted = CGSize(width: source.width * scale, height: source.height * scale)
        let origin = CGPoint(x: rect.midX - fitted.width / 2, y: rect.midY - fitted.height / 2)
        return CGAffineTransform(translationX: origin.x, y: origin.y)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -source.minX, y: -source.minY)
    }

    /// The circles of every group at `date`, already mapped into `rect` by
    /// `transform` (see `fitTransform`). `gain` multiplies the drift.
    func circleFrames(at date: Date, clock: EtoMarkClock, speed: Double, gain: Double,
                      transform: CGAffineTransform) -> [[CGRect]] {
        let level = clock.level(at: date)
        let tau = clock.phase(at: date)
        let fittedArtWidth = artRect.width * transform.a
        let amplitude = gain * (fittedArtWidth / driftReferenceWidth) / transform.a
        return groups.map { group in
            group.circles.map { circle in
                var center = circle.center
                if level > 0, let drift = circle.drift {
                    let now = drift.offset(at: tau, speed: speed)
                    let start = drift.offset(at: 0, speed: speed)
                    center.x += CGFloat((now.dx - start.dx) * level) * amplitude
                    center.y += CGFloat((now.dy - start.dy) * level) * amplitude
                }
                let frame = CGRect(x: center.x - circle.radius, y: center.y - circle.radius,
                                   width: circle.radius * 2, height: circle.radius * 2)
                return frame.applying(transform)
            }
        }
    }
}
