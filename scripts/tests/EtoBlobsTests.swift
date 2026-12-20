// Run scripts/eto-blobs.sh --test on macOS.
import Foundation
import CoreGraphics

@main
enum EtoBlobsTests {
    static func main() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var clock = EtoBlobClock(.idle, at: start)
        var lastPhase = 0.0
        for frame in 0...300 {
            // Rapid transitions should preserve the exact rendered pose.
            let now = start.addingTimeInterval(Double(frame) / 30)
            let before = clock.sample(at: now)
            if frame % 7 == 0 {
                clock.change(to: EtoActivity.allCases[(frame / 7) % EtoActivity.allCases.count], at: now)
            }
            let after = clock.sample(at: now)
            precondition(after.phase >= lastPhase && after.phase == before.phase)
            for blob in EtoBlob.all {
                precondition(blob.path(phase: before.phase, motion: before.motion)
                          == blob.path(phase: after.phase, motion: after.motion))
            }
            lastPhase = after.phase
        }

        let canvas = CGRect(x: 0, y: 0, width: 100, height: 100)
        for activity in EtoActivity.allCases {
            var clock = EtoBlobClock(.idle, at: start)
            clock.change(to: activity, at: start)
            let settled = clock.sample(at: start.addingTimeInterval(1))
            let next = clock.sample(at: start.addingTimeInterval(2))
            precondition(abs(next.phase - settled.phase - activity.motion.rate) < 1e-9)
            for blob in EtoBlob.all {
                for i in 0...2000 {
                    let shape = blob.path(phase: Double(i) * 0.08, motion: activity.motion)
                    precondition(canvas.contains(shape.boundingBoxOfPath), "\(activity) clips \(blob.name)")
                    checkOrb(shape, motion: activity.motion)
                }
            }
        }
        // The tap animation spreads and turns the colours inside a fixed sphere.
        for frame in 0...100 {
            let wave = pow(sin(.pi * Double(frame) / 100), 2)
            let motion = EtoMotion(rate: 1, spread: 1 + 0.44 * wave, pulse: 0.04 + wave * 0.11, turn: 0.09)
            for blob in EtoBlob.all {
                for phase in stride(from: 0.0, to: 40, by: 0.35) {
                    checkOrb(blob.path(phase: phase, motion: motion), motion: motion)
                }
            }
        }
        print("Eto motion continuity, tempo, canvas and glass orb bounds passed")
    }

    // Each cubic is contained in its control polygon. Rotation preserves the
    // distance to the centre, so this also covers the entire welcome spin.
    static func checkOrb(_ shape: CGPath, motion: EtoMotion) {
        shape.applyWithBlock { element in
            guard element.pointee.type == .addCurveToPoint else { return }
            for i in 0..<3 {
                let point = element.pointee.points[i]
                precondition(hypot(point.x - 50, point.y - 50) * motion.orbScale < 49)
            }
        }
    }
}
