// Shared by the live sprite and scripts/eto-blobs.sh. Coordinates are in a
// 100-point square, with room for the shapes to swell without clipping.
import CoreGraphics
import Foundation

enum EtoActivity: CaseIterable {
    case idle, listening, thinking, working, replying

    var motion: EtoMotion {
        switch self {
        case .idle:      EtoMotion(rate: 0.68, spread: 1,    pulse: 0.025, turn: 0.05)
        case .listening: EtoMotion(rate: 1.55, spread: 1.1,  pulse: 0.075, turn: 0.12)
        case .thinking:  EtoMotion(rate: 2.15, spread: 0.73, pulse: 0.045, turn: 0.52)
        case .working:   EtoMotion(rate: 2.65, spread: 0.88, pulse: 0.08,  turn: 0.27)
        case .replying:  EtoMotion(rate: 3.55, spread: 1,    pulse: 0.16,  turn: 0.09)
        }
    }
}

struct EtoMotion {
    var rate, spread, pulse, turn: Double

    // Only the wider orbit on the welcome screen needs more headroom.
    var orbScale: Double { 0.85 - max(0, spread - 1.1) * 0.5 }

    static func welcome(wave: Double) -> Self {
        Self(rate: 1, spread: 1 + 0.44 * wave, pulse: 0.04 + wave * 0.11, turn: 0.09)
    }

    func blended(to end: Self, by t: Double) -> Self {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return Self(rate: mix(rate, end.rate), spread: mix(spread, end.spread),
                    pulse: mix(pulse, end.pulse), turn: mix(turn, end.turn))
    }
}

/// Integrate a smoothstep rate ramp so changing pace never jumps to a
/// different point on the wave, even if a tool starts mid-transition.
struct EtoBlobClock {
    private var start: Date
    private var phase = 0.0
    private var from, to: EtoMotion

    init(_ activity: EtoActivity, at date: Date) {
        start = date
        from = activity.motion
        to = from
    }

    mutating func change(to activity: EtoActivity, at date: Date) {
        (phase, from) = sample(at: date)
        start = date
        to = activity.motion
    }

    func sample(at date: Date) -> (phase: Double, motion: EtoMotion) {
        let duration = 0.46
        let elapsed = max(0, date.timeIntervalSince(start))
        let t = min(1, elapsed / duration)
        let ramp = t * t * (3 - 2 * t)
        let area = duration * t * t * t * (1 - t / 2) + max(0, elapsed - duration)
        let travel = from.rate * elapsed + (to.rate - from.rate) * area
        return (phase + travel, from.blended(to: to, by: ramp))
    }
}

struct EtoBlob {
    let name: String
    let light, deep: EtoRGB
    let x, y, rx, ry, angle, seed: Double

    // Back to front. Each pool has its own proportions and wave phase.
    static let all = [
        EtoBlob(name: "Lagoon", light: .init(hex: 0x48E5C5), deep: .init(hex: 0x009B99),
                x: 32, y: 34, rx: 22, ry: 17, angle: -0.74, seed: 1.1),
        EtoBlob(name: "Butter", light: .init(hex: 0xFFE681), deep: .init(hex: 0xFFAE23),
                x: 72, y: 24, rx: 11, ry: 10, angle: 0.58, seed: 3.8),
        EtoBlob(name: "FlightOrange", light: .init(hex: 0xFF9153), deep: .init(hex: 0xFF2612),
                x: 66, y: 58, rx: 23, ry: 19, angle: -0.94, seed: 5.2),
        EtoBlob(name: "Ultramarine", light: .init(hex: 0x5595FF), deep: .init(hex: 0x3022F8),
                x: 39, y: 63, rx: 25, ry: 20, angle: 0.12, seed: 2.4),
    ]

    func path(phase: Double, motion: EtoMotion) -> CGPath {
        surface(phase: phase, motion: motion).path
    }

    func surface(phase: Double, motion: EtoMotion) -> Surface {
        let beat = phase + seed
        let turn = motion.turn * sin(phase)
        let dx = (x - 50) * motion.spread + 2.3 * sin(beat)
        let dy = (y - 50) * motion.spread + 2.6 * cos(beat * 0.83)
        let cx = 50 + dx * cos(turn) - dy * sin(turn)
        let cy = 50 + dy * cos(turn) + dx * sin(turn)
        let tilt = angle + turn + 0.23 * sin(beat * 0.87)
        let u = cos(tilt), v = sin(tilt)
        let scale = 1 + motion.pulse * sin(2 * phase - seed)
        return Surface(beat: beat, tilt: tilt, transform: CGAffineTransform(
            a: rx * scale * u, b: rx * scale * v, c: -ry * scale * v, d: ry * scale * u,
            tx: cx, ty: cy))
    }

    /// The glass and the colour inside it share one moving coordinate system.
    struct Surface {
        let beat, tilt: Double
        let transform: CGAffineTransform

        func point(_ angle: Double, depth: Double = 1) -> CGPoint {
            let r = depth * (1 + 0.12 * sin(3 * angle + beat) + 0.085 * cos(2 * angle - beat * 1.31))
            return CGPoint(x: r * cos(angle), y: r * sin(angle)).applying(transform)
        }

        // A periodic cubic spline keeps the seam tangent-continuous.
        var path: CGPath {
            let count = 16
            let points = (0..<count).map { point(Double($0) * 2 * .pi / Double(count)) }
            let path = CGMutablePath()
            path.move(to: points[0])
            for i in 0..<count {
                let a = points[(i + count - 1) % count], b = points[i]
                let c = points[(i + 1) % count], d = points[(i + 2) % count]
                path.addCurve(to: c,
                              control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                              control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
            }
            path.closeSubpath()
            return path
        }
    }
}
