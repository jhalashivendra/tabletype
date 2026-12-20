import Foundation
import CoreGraphics

@main
struct LayoutTest {
    static let size = CGSize(width: 1280, height: 720)
    static let pitch = 58.0
    static let baseline = CommandLine.arguments.contains("--baseline")

    static func center(_ plane: Plane) -> CGPoint {
        plane.transform.screen(CGPoint(x: 6.75, y: 2.5)).scaled(size)
    }

    static func rms(_ values: [Double]) -> Double {
        sqrt(values.reduce(0) { $0 + $1 * $1 } / Double(values.count))
    }

    static func sample(depth: Double = 1, angle: Double = 0.08,
                       dx: Double = 0, dy: Double = 0, jitter: Double = 0) -> [HandPoint] {
        var points: [HandPoint] = []
        for side in [-1.0, 1.0] {
            for finger in 0...4 {
                let offset = side * (Double(finger) + 0.5)
                func project(_ y: Double) -> CGPoint {
                    let x = 590 + pitch * (offset * cos(angle) - depth * y * sin(angle))
                    let y = 350 + pitch * (offset * sin(angle) + depth * y * cos(angle))
                    return CGPoint(x: (x + dx + jitter) / size.width, y: (y + dy - jitter) / size.height)
                }
                // Reverse IDs to exercise mirrored laptop feeds.
                points.append(HandPoint(hand: side < 0 ? 1 : 0, finger: finger,
                                        tip: project(finger == 0 ? 2 : 0),
                                        base: project(3.35), confidence: 0.86))
            }
        }
        return points
    }

    static func exercise(depth: Double, angle: Double) {
        var layout = AutoLayout()
        let initial = sample(depth: depth, angle: angle)
        var time = 0.0
        func feed(_ points: [HandPoint], count: Int = 1) -> Plane? {
            var latest: Plane?
            for _ in 0..<count {
                latest = layout.update(points: points, time: time, size: size)
                precondition((0...1).contains(layout.confidence))
                time += 1 / 30.0
            }
            return latest
        }
        precondition(feed([], count: 4) == nil)
        precondition(feed(initial.filter { $0.hand == 1 }, count: 20) == nil)
        guard let fixed = feed(initial, count: 12) else { fatalError("No initial layout") }
        precondition(fixed.valid && layout.confidence > 0.75)
        for p in initial {
            let xy = fixed.transform.keyboard(p.tip)!
            let offset = (p.hand == 1 ? -1.0 : 1.0) * (Double(p.finger) + 0.5)
            precondition(abs(xy.x - (6.75 + offset)) < 0.15)
            precondition(abs(xy.y - (p.finger == 0 ? 4.5 : 2.5)) < 0.2)
        }
        var tap = initial
        let p = tap[1]
        tap[1] = HandPoint(hand: p.hand, finger: p.finger,
                           tip: CGPoint(x: p.tip.x + 0.1, y: p.tip.y + 0.12), base: p.base, confidence: 1)
        let anchor = center(fixed)
        precondition(center(feed(tap, count: 20)!).distance(anchor) < 0.1)
        let moved = sample(depth: depth, angle: angle, dx: 130, dy: -30)
        let reach = initial.filter { $0.hand == 1 } + moved.filter { $0.hand == 0 }
        precondition(center(feed(reach, count: 24)!).distance(anchor) < 0.1, "Moved with only one hand")
        precondition(center(feed(moved.filter { $0.hand == 0 }, count: 40)!).distance(anchor) < 0.1)
        guard let relocated = feed(moved, count: 20) else { fatalError("Lost track") }
        precondition(center(relocated).distance(CGPoint(x: 720, y: 320)) < 2)
        precondition(feed([], count: 6) == relocated)
        precondition(feed([], count: 28) == nil && layout.confidence == 0)
        precondition(feed(initial.filter { $0.finger != 0 }, count: 12) != nil)
        if !baseline {
            layout = AutoLayout()
            let partial = initial.filter { $0.hand == 1 ? $0.finger <= 2 : $0.finger != 4 }
            precondition(feed(partial) != nil)
            let changed = moved.filter { $0.hand != 1 || $0.finger >= 3 || $0.finger == 0 }
            precondition(center(feed(changed)!).distance(CGPoint(x: 720, y: 320)) < 2)

            // A zoom changes both palm spans by the same factor. Verify that
            // key spacing and the projected row depth scale together.
            layout = AutoLayout()
            _ = feed(initial)
            func zoom(_ point: CGPoint) -> CGPoint {
                CGPoint(x: 0.5 + (point.x - 0.5) * 1.18, y: 0.5 + (point.y - 0.5) * 1.18)
            }
            let closer = initial.map { HandPoint(hand: $0.hand, finger: $0.finger,
                                                tip: zoom($0.tip), base: zoom($0.base), confidence: $0.confidence) }
            let scaled = feed(closer, count: 5)!
            precondition(abs(scaled.pitch(in: size) - pitch * 1.18) < 1)
            for i in fixed.corners.indices {
                precondition(scaled.corners[i].scaled(size).distance(zoom(fixed.corners[i]).scaled(size)) < 3)
            }
        }
    }

    // Use exactly the same 30 fps inputs for every implementation. Each section
    // begins with 20 settled frames and uses the true home row as its reference.
    // With v0.2 AutoLayout.swift and --baseline, startup was 8 frames, drift
    // RMS 30.52 px, step settling 17 frames, and rotation RMS 8.10 degrees.
    // The old fixed board had zero jitter. Allow up to 4 px for live tracking.
    static func trajectory(depth: Double) {
        for name in ["drift", "step", "rotation", "one hand", "noisy reach", "jitter"] {
            var layout = AutoLayout()
            var start = -1, settle = -1, errors: [Double] = [], angleErrors: [Double] = []
            var spacing: [Double] = []
            for frame in -20..<100 {
                let t = Double(max(0, frame + 1))
                var dx = 0.0, dy = 0.0, angle = 0.08
                if name == "drift" { dx = 1.25 * t; dy = 24 * sin(t / 20) }
                if name == "step" && t > 0 { dx = 130; dy = -30 }
                if name == "rotation" { angle += 0.24 * sin(t / 22) }
                let jitter = name == "jitter" ? 5 * sin(t) : 0
                var points = sample(depth: depth, angle: angle, dx: dx, dy: dy, jitter: jitter)
                if name == "noisy reach" {
                    let n = 1.8 * sin(t / 3)
                    let moved = sample(depth: depth, angle: angle, dx: 105 * min(1,t/16), dy: -36 * min(1,t/16))
                    let still = sample(depth: depth, angle: angle, jitter: n)
                    points = still.filter { $0.hand == 1 } + moved.filter { $0.hand == 0 }
                } else if name == "one hand" {
                    let moved = sample(depth: depth, angle: angle, dx: 84 * sin(t / 15), dy: -40 * sin(t / 9))
                    points = points.filter { $0.hand == 1 } + moved.filter { $0.hand == 0 }
                }
                guard let plane = layout.update(points: points, time: Double(frame + 20)/30, size: size) else {
                    precondition(frame < 0)
                    continue
                }
                if start == -1 { start = frame + 20 }
                guard frame >= 0 else { continue }
                let error = center(plane).distance(CGPoint(x: 590 + dx, y: 350 + dy))
                errors.append(error)
                if settle == -1 && error < 0.1 * pitch { settle = frame }
                let l = plane.corners[0].scaled(size), r = plane.corners[1].scaled(size)
                angleErrors.append(abs(atan2(r.y-l.y, r.x-l.x) - angle) * 180 / .pi)
                spacing.append(plane.pitch(in: size) / pitch - 1)
            }
            let latency = name == "step" ? ", settle \(settle) frames" : ""
            print(String(format: "%@ depth %.2f, startup %d frames, center RMS %.2f px, angle RMS %.2f°, spacing RMS %.2f%%",
                         name, depth, start, rms(errors), rms(angleErrors), rms(spacing) * 100) + latency)
            if !baseline {
                precondition(start <= 1)
                precondition(rms(errors) < (name == "one hand" ? 0.5 : 4))
                precondition(rms(angleErrors) < 1.5 && rms(spacing) < 0.02)
                if name == "step" { precondition((0...1).contains(settle)) }
            }
        }
    }

    static func main() throws {
        trajectory(depth: 1)
        trajectory(depth: -0.56)
        exercise(depth: -0.56, angle: -0.12)
        exercise(depth: 1, angle: 0.16)
        if !baseline {
            exercise(depth: -0.45, angle: 0.91)
            exercise(depth: 0.75, angle: -0.85)
        }
        print("Automatic layout tests passed")
        if let file = CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) { try replay(file) }
    }

    // Optional landmark CSV replay. Each row starts with a frame number,
    // then hand, finger, tip x/y, base x/y and confidence for each detection.
    private static func replay(_ file: String) throws {
        var tracker = AutoLayout(), shifted = AutoLayout()
        var visible = 0, start = -1
        var errors: [Double] = []
        let csv = try String(contentsOfFile: file, encoding: .utf8)
        for line in csv.split(separator: "\n") {
            let row = line.split(separator: ",").compactMap { Double($0) }
            guard let index = row.first, row.count % 7 == 1 else { continue }
            var points: [HandPoint] = []
            for j in stride(from: 1, to: row.count, by: 7) {
                points.append(HandPoint(hand: Int(row[j]), finger: Int(row[j+1]),
                                        tip: CGPoint(x: row[j+2], y: row[j+3]),
                                        base: CGPoint(x: row[j+4], y: row[j+5]), confidence: row[j+6]))
            }
            // Compare two identical sets of real landmarks under a known change
            // in camera position. This measures tracking rather than text accuracy.
            let t = max(0, index - 20)
            let dx = 65 * sin(t/24), dy = 26 * sin(t/17)
            func move(_ p: CGPoint) -> CGPoint { CGPoint(x:p.x + dx/size.width, y:p.y + dy/size.height) }
            let shiftedPoints = points.map { HandPoint(hand:$0.hand, finger:$0.finger, tip:move($0.tip),
                                                       base:move($0.base), confidence:$0.confidence) }
            let other = shifted.update(points:shiftedPoints, time:index / 29.97, size:size)
            if let plane = tracker.update(points: points, time: index / 29.97, size: size) {
                precondition(plane.valid)
                if start < 0 { start = Int(index) }
                visible += 1
                if let other, index > 20, Set(points.map(\.hand)).count == 2 {
                    let a = center(plane), b = center(other)
                    errors.append(hypot(a.x + dx - b.x, a.y + dy - b.y))
                }
            }
        }
        print("Frames with layout", visible, "first frame", start,
              "matched samples", errors.count, "imposed translation RMS (px)", rms(errors))
        precondition(visible > 0)
    }
}
