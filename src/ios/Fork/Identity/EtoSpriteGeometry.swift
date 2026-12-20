//
//  EtoSpriteGeometry.swift
//  Fork - the Loading Sprite as numbers: a sun, three satellites, the
//  tethers between them, and the clock that runs them.
//
//  From the owner's "Blob Identity" canvas, Loading Sprite board
//  (Sprite.dc.html), in its 100-unit box:
//
//  - Sun: Flight Orange at (50, 50), r 15 in the markup but always driven by
//    `<animate attributeName="r" values="14;16;14" dur="2.2s">` (linear, so
//    a triangle wave; r 14 at t = 0).
//  - Satellites, each an `<animateMotion>` (paced, so constant speed along
//    the path) on an ellipse centred on the sun, tilted by `rotate(a 50 50)`:
//    Lagoon r 7, 20 deg, rx 36 ry 22, 3.2 s, begin -0.4 s, through the
//    bottom first (sweep 0); Butter r 6, -55 deg, rx 30 ry 16, 4.6 s,
//    begin -1.7 s, the opposite way (sweep 1), drawn behind the sun;
//    Ultramarine r 6.5, 100 deg, rx 40 ry 28, 6.1 s, begin -3.2 s, sweep 0.
//  - Tethers: the sun's gooey layer (blur sigma 3.5, alpha x20 -9, so the
//    edge sits at blurred alpha 0.475) also holds a ghost of each satellite
//    on the same path scaled 0.4 about the sun, so the sun swells toward
//    each body as it passes. The satellites themselves are crisp.
//  - Every layer multiplies onto the ones under it.
//
//  Speed is the canvas's `spd`: it multiplies every duration (larger is
//  slower). The canonical still frame is the board at t = 0 and spd 1:
//  sun r 14, each satellite at -begin/duration of its path. Activation
//  starts from it, Reduce Motion holds it, and a stop runs each orbit on at
//  its running speed, then brakes it linearly over 0.6 s onto it, instead
//  of snapping (see `EtoSpriteClock`).
//
//  Foundation-only (CoreGraphics types only) so the harness tests it and
//  scripts/eto-mark.sh compiles it.
//

import CoreGraphics
import Foundation

/// The sprite sizes the app uses, in points.
enum EtoSpriteSize: CaseIterable, Sendable {
    /// Waits that fill a screen.
    case hero
    /// Sheets and the Eto page tile.
    case sheet
    /// Inline with text and in rows.
    case inline
    /// Inside a busy button.
    case button

    var points: CGFloat {
        switch self {
        case .hero: return 120
        case .sheet: return 56
        case .inline: return 24
        case .button: return 20
        }
    }
}

/// Constant-speed travel along an ellipse, as SVG's paced `animateMotion`
/// does: maps a fraction of the path's length to the ellipse angle.
struct EtoPacedEllipse: Sendable {
    let rx: CGFloat
    let ry: CGFloat
    /// Cumulative arc length at `steps` even angle steps over one turn,
    /// measured from the path's start.
    private let lengths: [Double]
    private static let steps = 720

    init(rx: CGFloat, ry: CGFloat) {
        self.rx = rx
        self.ry = ry
        // The path starts at the left end of the ellipse; the arc length
        // swept by an angle delta from there is the same either way round.
        let a = Double(rx), b = Double(ry)
        func speed(_ delta: Double) -> Double {
            let s = sin(delta), c = cos(delta)
            return (a * a * s * s + b * b * c * c).squareRoot()
        }
        let n = Self.steps
        let h = 2 * Double.pi / Double(n)
        var lengths = [Double](repeating: 0, count: n + 1)
        for i in 1...n {
            // Simpson on each step.
            let d0 = Double(i - 1) * h
            let piece = (speed(d0) + 4 * speed(d0 + h / 2) + speed(d0 + h)) * h / 6
            lengths[i] = lengths[i - 1] + piece
        }
        self.lengths = lengths
    }

    var circumference: Double { lengths[lengths.count - 1] }

    /// The angle swept from the start after `fraction` (0...1) of the length.
    func sweep(atFraction fraction: Double) -> Double {
        let f = min(max(fraction, 0), 1)
        let target = f * circumference
        var lo = 0, hi = lengths.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if lengths[mid] < target { lo = mid } else { hi = mid }
        }
        let span = lengths[hi] - lengths[lo]
        let t = span > 0 ? (target - lengths[lo]) / span : 0
        let h = 2 * Double.pi / Double(Self.steps)
        return (Double(lo) + t) * h
    }
}

/// One orbiting body.
struct EtoSatellite: Equatable, Sendable {
    var paint: EtoPaint
    var radius: CGFloat
    /// The orbit's `rotate()` in degrees (clockwise on screen).
    var tilt: Double
    var rx: CGFloat
    var ry: CGFloat
    /// One lap at speed 1, in seconds.
    var duration: Double
    /// The SVG `begin`, in seconds (negative: already under way at t = 0).
    var begin: Double
    /// Sweep flag 1: up over the top first. Otherwise down through the bottom.
    var clockwise: Bool
    /// Drawn under the sun's layer rather than over it.
    var behindSun: Bool
    let pacing: EtoPacedEllipse

    init(paint: EtoPaint, radius: CGFloat, tilt: Double, rx: CGFloat, ry: CGFloat,
         duration: Double, begin: Double, clockwise: Bool, behindSun: Bool) {
        self.paint = paint
        self.radius = radius
        self.tilt = tilt
        self.rx = rx
        self.ry = ry
        self.duration = duration
        self.begin = begin
        self.clockwise = clockwise
        self.behindSun = behindSun
        pacing = EtoPacedEllipse(rx: rx, ry: ry)
    }

    static func == (l: EtoSatellite, r: EtoSatellite) -> Bool {
        l.paint == r.paint && l.radius == r.radius && l.tilt == r.tilt && l.rx == r.rx && l.ry == r.ry
            && l.duration == r.duration && l.begin == r.begin && l.clockwise == r.clockwise
            && l.behindSun == r.behindSun
    }

    /// The fraction of a lap shown at t = 0 on the board (spd 1).
    var stillPhase: Double {
        let p = (-begin / duration).truncatingRemainder(dividingBy: 1)
        return p < 0 ? p + 1 : p
    }

    /// The centre after `phase` laps (any real; the fraction is what counts),
    /// on the orbit scaled by `scale` about the sun.
    func center(atPhase phase: Double, scale: CGFloat = 1) -> CGPoint {
        var f = phase.truncatingRemainder(dividingBy: 1)
        if f < 0 { f += 1 }
        let delta = pacing.sweep(atFraction: f)
        // SVG y points down; a growing angle turns clockwise on screen.
        let angle = Double.pi + (clockwise ? delta : -delta)
        let lx = Double(rx * scale) * cos(angle)
        let ly = Double(ry * scale) * sin(angle)
        let t = tilt * Double.pi / 180
        let c = EtoSpriteGeometry.center
        return CGPoint(x: c.x + CGFloat(lx * cos(t) - ly * sin(t)),
                       y: c.y + CGFloat(lx * sin(t) + ly * cos(t)))
    }
}

/// Where everything is in one frame, in the 100-unit box.
struct EtoSpritePose: Equatable, Sendable {
    var sunRadius: CGFloat
    /// Satellite centres, in `EtoSpriteGeometry.satellites` order.
    var satellites: [CGPoint]
    /// The ghosts inside the sun's gooey layer, same order.
    var ghosts: [CGPoint]
}

enum EtoSpriteGeometry {
    /// The design box.
    static let box = CGRect(x: 0, y: 0, width: 100, height: 100)
    static let center = CGPoint(x: 50, y: 50)

    static let sunPaint = EtoPaint.flightOrange
    /// The sun's radius in the markup; the pulse always overrides it.
    static let sunNominalRadius: CGFloat = 15
    /// `values="14;16;14"`.
    static let sunPulseMin: CGFloat = 14
    static let sunPulseMax: CGFloat = 16
    static let pulseDuration: Double = 2.2

    /// Ghost orbits are the satellite orbits scaled about the sun.
    static let ghostScale: CGFloat = 0.4
    /// The sun layer's feGaussianBlur stdDeviation.
    static let tetherSigma: CGFloat = 3.5
    /// The sun layer's feColorMatrix alpha row.
    static let alphaScale: Double = 20
    static let alphaOffset: Double = -9
    /// The blurred alpha at which the threshold crosses 0.5.
    static var edgeAlpha: Double { (0.5 - alphaOffset) / alphaScale }

    /// Satellites in channel order: Lagoon, Butter, Ultramarine.
    static let satellites: [EtoSatellite] = [
        EtoSatellite(paint: .lagoon, radius: 7, tilt: 20, rx: 36, ry: 22,
                     duration: 3.2, begin: -0.4, clockwise: false, behindSun: false),
        EtoSatellite(paint: .butter, radius: 6, tilt: -55, rx: 30, ry: 16,
                     duration: 4.6, begin: -1.7, clockwise: true, behindSun: true),
        EtoSatellite(paint: .ultramarine, radius: 6.5, tilt: 100, rx: 40, ry: 28,
                     duration: 6.1, begin: -3.2, clockwise: false, behindSun: false),
    ]

    /// Clock channels: the pulse, then one per satellite. Seconds per cycle
    /// at speed 1.
    static var channelDurations: [Double] {
        [pulseDuration] + satellites.map(\.duration)
    }

    /// Channel phases (in cycles) of the canonical still frame.
    static var stillPhases: [Double] {
        [0] + satellites.map(\.stillPhase)
    }

    /// The sun's radius at a pulse phase (linear 14 -> 16 -> 14 per cycle).
    static func sunRadius(atPhase phase: Double) -> CGFloat {
        var f = phase.truncatingRemainder(dividingBy: 1)
        if f < 0 { f += 1 }
        let tri = 1 - abs(2 * f - 1)
        return sunPulseMin + (sunPulseMax - sunPulseMin) * CGFloat(tri)
    }

    /// The pose at channel phases (see `channelDurations`).
    static func pose(phases: [Double]) -> EtoSpritePose {
        precondition(phases.count == satellites.count + 1, "one phase per channel")
        let centres = satellites.enumerated().map { i, s in s.center(atPhase: phases[i + 1]) }
        let ghosts = satellites.enumerated().map { i, s in s.center(atPhase: phases[i + 1], scale: ghostScale) }
        return EtoSpritePose(sunRadius: sunRadius(atPhase: phases[0]), satellites: centres, ghosts: ghosts)
    }

    /// The canonical still frame.
    static var stillPose: EtoSpritePose { pose(phases: stillPhases) }

    /// The layers of a pose in paint order, bottom to top, each multiplied
    /// onto the ones below: satellites behind the sun, the sun's gooey layer
    /// (sun plus ghosts), then the satellites in front. Satellites are crisp.
    static func layers(_ pose: EtoSpritePose) -> [EtoBlobGroup] {
        func satelliteLayer(_ i: Int) -> EtoBlobGroup {
            let s = satellites[i], c = pose.satellites[i]
            return EtoBlobGroup(paint: s.paint, sigma: 0, gooey: false, circles: [EtoCircle(c.x, c.y, s.radius)])
        }
        var sunCircles = [EtoCircle(center.x, center.y, pose.sunRadius)]
        for (i, ghost) in pose.ghosts.enumerated() {
            sunCircles.append(EtoCircle(ghost.x, ghost.y, satellites[i].radius))
        }
        let sun = EtoBlobGroup(paint: sunPaint, sigma: tetherSigma, gooey: true, circles: sunCircles)
        let behind = satellites.indices.filter { satellites[$0].behindSun }.map(satelliteLayer)
        let front = satellites.indices.filter { !satellites[$0].behindSun }.map(satelliteLayer)
        return behind + [sun] + front
    }

    /// The ghost (satellite index) whose tether `bulgeSample` probes: the
    /// one whose disc reaches furthest past the sun's rim in the still frame.
    static var bulgeGhost: Int {
        let pose = stillPose
        let sun = pose.sunRadius
        func reach(_ i: Int) -> CGFloat {
            hypot(pose.ghosts[i].x - center.x, pose.ghosts[i].y - center.y) + satellites[i].radius - sun
        }
        return satellites.indices.max { reach($0) < reach($1) } ?? 0
    }

    /// A point in the still frame that lies outside the bare sun and every
    /// bare ghost, yet inside the sun layer once blurred and thresholded:
    /// the fillet where the sun swells toward `bulgeGhost`. Proves the
    /// tether filter ran (and in the right order).
    ///
    /// Measured at 10 px per unit, that fillet reaches about 0.8 sigma past
    /// the rims' crossing; the sample sits mid-fillet, at 0.4 sigma. Of the
    /// two mirror-image fillets it takes the one further from the other
    /// ghosts' rims, so only the target ghost's tether can fill it.
    static var bulgeSample: CGPoint {
        let pose = stillPose
        let target = bulgeGhost
        let sun = EtoCircle(center.x, center.y, pose.sunRadius)
        let g = EtoCircle(pose.ghosts[target].x, pose.ghosts[target].y, satellites[target].radius)
        let dx = g.center.x - sun.center.x, dy = g.center.y - sun.center.y
        let d = hypot(dx, dy)
        guard d > 0, d < sun.radius + g.radius, d > abs(sun.radius - g.radius) else { return center }
        // Where the rims cross, then further from the line between the centres.
        let along = (d * d + sun.radius * sun.radius - g.radius * g.radius) / (2 * d)
        let h = (max(sun.radius * sun.radius - along * along, 0)).squareRoot()
        let ux = dx / d, uy = dy / d
        let push = h + tetherSigma * 0.4
        let base = CGPoint(x: sun.center.x + ux * along, y: sun.center.y + uy * along)
        let sides = [CGPoint(x: base.x - uy * push, y: base.y + ux * push),
                     CGPoint(x: base.x + uy * push, y: base.y - ux * push)]
        // Distance to the nearest rim of the other ghosts.
        let others = pose.ghosts.indices.filter { $0 != target }.map { i in
            EtoCircle(pose.ghosts[i].x, pose.ghosts[i].y, satellites[i].radius)
        }
        func clearance(_ p: CGPoint) -> CGFloat {
            others.map { hypot(p.x - $0.center.x, p.y - $0.center.y) - $0.radius }.min() ?? .greatestFiniteMagnitude
        }
        return clearance(sides[1]) > clearance(sides[0]) ? sides[1] : sides[0]
    }
}

/// Runs the sprite. Phases are counted in cycles per channel (the pulse,
/// then each satellite). Starting begins at the still frame.
///
/// Stopping never snaps, never reverses and never goes faster than running:
/// each channel keeps its running speed `v` until the distance left to its
/// still phase equals what a linear brake covers in `settle` seconds
/// (`v * settle / 2`), then brakes linearly to rest exactly on that phase.
/// A channel already inside its brake distance when the stop comes cruises
/// on to the brake point a lap later. Channels finish independently, so a
/// stop takes at most one lap plus `settle`; `restsAt` says when the last
/// one lands and `advance(to:)` then turns the clock `.still`. Restarting
/// mid-stop carries on from wherever the bodies are, at running speed.
struct EtoSpriteClock: Equatable, Sendable {
    enum Mode: Equatable, Sendable {
        case still
        case running(since: Date, from: [Double])
        /// Per channel: the phase and speed at the stop, and the phase it
        /// comes to rest on (its still phase plus whole laps).
        case stopping(since: Date, from: [Double], velocity: [Double], landing: [Double])
    }

    /// Duration multiplier, as the board's `spd` (larger is slower).
    private(set) var speed: Double
    /// Seconds each channel spends braking at the end of a stop. Zero stops
    /// at once on the still frame.
    let settle: TimeInterval
    private(set) var mode: Mode = .still

    init(speed: Double = 1, settle: TimeInterval = 0.6) {
        self.speed = speed
        self.settle = max(settle, 0)
    }

    var isActive: Bool {
        if case .running = mode { return true }
        return false
    }

    /// Cycles per second of each channel at the current speed.
    var velocities: [Double] {
        EtoSpriteGeometry.channelDurations.map { 1 / ($0 * max(speed, 0.01)) }
    }

    mutating func activate(at date: Date) {
        switch mode {
        case .running:
            return
        case .still:
            mode = .running(since: date, from: EtoSpriteGeometry.stillPhases)
        case .stopping:
            mode = .running(since: date, from: phases(at: date))
        }
    }

    mutating func deactivate(at date: Date) {
        guard case .running = mode else { return }
        let from = phases(at: date)
        guard settle > 0 else {
            mode = .still
            return
        }
        let velocity = velocities
        let still = EtoSpriteGeometry.stillPhases
        let landing = from.indices.map { i in
            Self.landing(from: from[i], still: still[i], velocity: velocity[i], settle: settle)
        }
        mode = .stopping(since: date, from: from, velocity: velocity, landing: landing)
    }

    /// Ends a finished stop: once every channel rests (`restsAt` has
    /// passed), the clock is `.still`, the same frame. Otherwise nothing.
    mutating func advance(to date: Date) {
        if let rest = restsAt, date >= rest { mode = .still }
    }

    /// Changes speed without a jump: a running clock re-anchors at `date`.
    /// A stop under way keeps the speeds it started with.
    mutating func setSpeed(_ newSpeed: Double, at date: Date) {
        guard newSpeed != speed else { return }
        if case .running = mode {
            let now = phases(at: date)
            speed = newSpeed
            mode = .running(since: date, from: now)
        } else {
            speed = newSpeed
        }
    }

    /// The phase a channel stopping at `from` with speed `velocity` comes to
    /// rest on: the first phase equal to `still` (mod 1) at least the brake
    /// distance `velocity * settle / 2` ahead, as `still` plus whole laps.
    static func landing(from: Double, still: Double, velocity: Double, settle: TimeInterval) -> Double {
        var ahead = (still - from).truncatingRemainder(dividingBy: 1)
        if ahead < 0 { ahead += 1 }
        let brake = max(velocity, 0) * max(settle, 0) / 2
        while ahead < brake { ahead += 1 }
        return still + (from + ahead - still).rounded()
    }

    /// Seconds after the stop at which a channel's brake begins.
    private static func brakeStart(from: Double, velocity: Double, landing: Double, settle: TimeInterval) -> TimeInterval {
        guard velocity > 0 else { return 0 }
        return max((landing - from) / velocity - settle / 2, 0)
    }

    /// One channel `dt` seconds into a stop: running speed, then a linear
    /// brake over `settle` that ends at rest on `landing`.
    private static func stoppingPhase(from: Double, velocity: Double, landing: Double,
                                      settle: TimeInterval, after dt: TimeInterval) -> Double {
        guard velocity > 0, settle > 0 else { return landing }
        let start = brakeStart(from: from, velocity: velocity, landing: landing, settle: settle)
        if dt < start { return from + velocity * dt }
        let left = settle - (dt - start)
        guard left > 0 else { return landing }
        return landing - velocity * left * left / (2 * settle)
    }

    /// When the last channel of a stop under way comes to rest; nil while
    /// running or still.
    var restsAt: Date? {
        guard case let .stopping(since, from, velocity, landing) = mode else { return nil }
        let ends = from.indices.map { i in
            velocity[i] > 0
                ? Self.brakeStart(from: from[i], velocity: velocity[i], landing: landing[i], settle: settle) + settle
                : 0
        }
        return since.addingTimeInterval(ends.max() ?? 0)
    }

    func phases(at date: Date) -> [Double] {
        switch mode {
        case .still:
            return EtoSpriteGeometry.stillPhases
        case let .running(since, from):
            let dt = max(date.timeIntervalSince(since), 0)
            return zip(from, velocities).map { $0 + $1 * dt }
        case let .stopping(since, from, velocity, landing):
            let dt = max(date.timeIntervalSince(since), 0)
            return from.indices.map { i in
                Self.stoppingPhase(from: from[i], velocity: velocity[i], landing: landing[i], settle: settle, after: dt)
            }
        }
    }

    func pose(at date: Date) -> EtoSpritePose {
        EtoSpriteGeometry.pose(phases: phases(at: date))
    }

    /// False once the sprite holds its still frame (pause the timeline).
    func isAnimating(at date: Date) -> Bool {
        switch mode {
        case .still: return false
        case .running: return true
        case .stopping: return restsAt.map { date < $0 } ?? false
        }
    }
}
