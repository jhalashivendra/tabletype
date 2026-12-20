import Foundation
import CoreGraphics

/// Estimates a desk plane from the natural spread of two typing hands.
/// Work in pixels until the last step so the camera aspect ratio cannot skew angles.
struct AutoLayout {
    private struct Estimate {
        let plane: Plane
        let bases: [Int: CGPoint] // Negative for the hand at image left.
        let quality: Double

        var center: CGPoint { plane.transform.screen(CGPoint(x: 6.75, y: 2.5)) }
        var reversed: Bool {
            let transform = plane.transform
            return transform.screen(CGPoint(x: 6.75, y: 0)).y > center.y
        }
    }

    private var projection: Estimate?
    private var lastVisible = -Double.infinity
    private var lastFrame = -Double.infinity
    private var lastSize = CGSize.zero
    private var reversedFrames = 0
    private(set) var confidence = 0.0

    mutating func update(points: [HandPoint], time: Double, size: CGSize) -> Plane? {
        guard time.isFinite, size.width > 0, size.height > 0 else { return nil }
        if size != lastSize || time < lastFrame || time - lastVisible > 0.9 {
            self = AutoLayout()
            lastSize = size
        }
        let interval = min(3, max(0.3, 30 * (time - lastFrame)))
        lastFrame = time
        let visible = points.filter { (1...4).contains($0.finger) && $0.confidence >= 0.36 }
        if !visible.isEmpty { lastVisible = time }
        let hands = Dictionary(grouping: visible, by: \.hand).values.sorted {
            medianX($0) < medianX($1)
        }
        guard hands.count == 2, hands.allSatisfy({ $0.count >= 2 }) else {
            // One hand may reach or leave the frame without dragging the keys.
            confidence = (projection?.quality ?? 0) * (visible.isEmpty ? 0.5 : 0.85)
            return projection?.plane
        }
        let fit = Self.estimate(hands, thumbs: points.filter { $0.finger == 0 && $0.confidence >= 0.36 }, size: size)
        guard let last = projection else {
            projection = fit
            confidence = fit?.quality ?? 0
            return fit?.plane
        }
        if let fit, fit.reversed != last.reversed {
            reversedFrames += 1
            if reversedFrames >= 2 {
                reversedFrames = 0
                projection = fit
                confidence = fit.quality
            }
            return projection?.plane
        }
        reversedFrames = 0
        var bases = [Int: CGPoint]()
        for (side, hand) in hands.enumerated() {
            for p in hand {
                bases[side == 0 ? -p.finger : p.finger] = p.base.scaled(size)
            }
        }
        // If the visible subset changed entirely (for example both index
        // fingers were occluded at startup), re-fit instead of staying stuck
        // waiting for those same knuckles to reappear.
        let tracked = Self.follow(last, bases: bases, size: size, interval: interval) ?? fit ?? last
        projection = tracked
        confidence = fit?.quality ?? tracked.quality * 0.85
        return tracked.plane
    }

    private func medianX(_ hand: [HandPoint]) -> Double {
        Self.median(hand.map { Double($0.base.x) })
    }

    /// Match actual knuckles to their projected positions. The same rigid
    /// transform moves the reference knuckles and the board, so jitter and
    /// occasional missed landmarks don't accumulate as motion.
    private static func follow(_ last: Estimate, bases: [Int: CGPoint], size: CGSize,
                               interval: Double) -> Estimate? {
        let pitch = last.plane.pitch(in: size)
        let origin = last.center.scaled(size)
        let ids = bases.keys.filter { last.bases[$0] != nil }.sorted()
        let left = ids.filter { $0 < 0 }, right = ids.filter { $0 > 0 }
        guard left.count >= 2, right.count >= 2 else { return nil }
        func offset(_ p: CGPoint, _ q: CGPoint) -> CGPoint {
            CGPoint(x: p.x - q.x, y: p.y - q.y)
        }
        func displacement(_ hand: [Int]) -> CGPoint {
            middle(hand.map { offset(bases[$0]!, last.bases[$0]!) })
        }
        let l = displacement(left), r = displacement(right)
        let small = min(l.distance(.zero), r.distance(.zero)) / pitch
        let large = max(l.distance(.zero), r.distance(.zero)) / pitch
        // Noise on a resting hand must not turn a sustained one-handed reach
        // into a slow drift of the whole board.
        guard small > 0.005, small > 0.09 || small > 0.45 * large else { return last }

        // Measure rotation and zoom across the hands, validating them against
        // within-palm spans. A reach changes the apparent distance between the
        // hands much more than it changes either palm's width.
        var angles = [Double](), scales = [Double](), palmAngles = [Double](), palmScales = [Double]()
        for i in ids {
            for j in ids where j > i {
                let prev = offset(last.bases[j]!, last.bases[i]!)
                let now = offset(bases[j]!, bases[i]!)
                let length = prev.distance(.zero)
                guard length > pitch * 0.9 else { continue }
                let angle = atan2(prev.x * now.y - prev.y * now.x, prev.x * now.x + prev.y * now.y)
                let scale = now.distance(.zero) / length
                if i < 0 && j > 0 {
                    angles.append(angle); scales.append(scale)
                } else {
                    palmAngles.append(angle); palmScales.append(scale)
                }
            }
        }
        guard !angles.isEmpty else { return last }
        let turn = median(angles), zoom = median(scales)
        let localTurn = palmAngles.isEmpty ? 0 : median(palmAngles)
        let localZoom = palmScales.isEmpty ? 1 : median(palmScales)
        let angle = abs(turn - localTurn) < max(0.046, abs(turn) * 0.5) ? turn : 0
        let scale = abs(zoom - localZoom) < max(0.025, abs(zoom - 1) * 0.5)
            && (0.6...1.6).contains(zoom) ? zoom : 1

        func mapped(_ p: CGPoint, _ center: CGPoint, _ a: Double, _ s: Double) -> CGPoint {
            let v = offset(p,origin)
            return CGPoint(x: center.x + s * (v.x * cos(a) - v.y * sin(a)),
                           y: center.y + s * (v.x * sin(a) + v.y * cos(a)))
        }
        func translation(_ hand: [Int]) -> CGPoint {
            middle(hand.map { offset(bases[$0]!, mapped(last.bases[$0]!, origin, angle, scale)) })
        }
        let shift = translation(left).blended(translation(right), 0.5)
        // Gain rises with coherent motion and adapts to the capture interval.
        // A large movement should be visible on its very first frame.
        let agreement = min(1, 2 * small / large)
        let speed = min(1, max(0, (small - 0.04) / 0.26))
        let alpha = 1 - pow(1 - agreement * (0.17 + 0.81 * speed), interval)
        let center = CGPoint(x: origin.x + alpha * shift.x, y: origin.y + alpha * shift.y)
        let rotation = angle * alpha
        let ratio = 1 + (scale - 1) * alpha
        let corners = last.plane.corners.map { p -> CGPoint in
            let q = mapped(p.scaled(size), center, rotation, ratio)
            return CGPoint(x: q.x / size.width, y: q.y / size.height)
        }
        let plane = Plane(corners: corners)
        guard plane.valid else { return last }
        var anchors = last.bases.mapValues { mapped($0, center, rotation, ratio) }
        for (key, point) in bases where anchors[key] == nil { anchors[key] = point }
        return Estimate(plane: plane, bases: anchors, quality: last.quality)
    }

    private static func median(_ values: [Double]) -> Double {
        let v = values.sorted(), i = v.count / 2
        return (v[i] + v[(v.count - 1) / 2]) / 2
    }

    private static func middle(_ points: [CGPoint]) -> CGPoint {
        CGPoint(x: median(points.map { Double($0.x) }), y: median(points.map { Double($0.y) }))
    }

    private static func estimate(_ hands: [[HandPoint]], thumbs: [HandPoint], size: CGSize) -> Estimate? {
        let count = hands[0].count + hands[1].count
        guard count >= 5 else { return nil }

        // Signed column offsets about the midpoint of F and J. Hand IDs are
        // intentionally ignored here because the preview may have been mirrored.
        var offsets: [Double] = [], tips: [CGPoint] = [], bases: [CGPoint] = []
        for (index, hand) in hands.enumerated() {
            for point in hand {
                offsets.append((index == 0 ? -1 : 1) * (Double(point.finger) + 0.5))
                tips.append(point.tip.scaled(size))
                bases.append(point.base.scaled(size))
            }
        }

        // Fit both sets of landmarks. Reweight by distance from the fitted row
        // to limit the influence of a stretched finger or a misplaced joint.
        func slope(_ marks: [CGPoint]) -> CGPoint {
            var weights = Array(repeating: 1.0, count: marks.count)
            var axis = CGPoint.zero
            for pass in 0...1 {
                let sum = weights.reduce(0, +)
                let mean = offsets.indices.reduce(0.0) { $0 + offsets[$1] * weights[$1] } / sum
                var dx = 0.0, dy = 0.0, norm = 0.0
                for i in offsets.indices {
                    let t = (offsets[i] - mean) * weights[i]
                    dx += t * marks[i].x
                    dy += t * marks[i].y
                    norm += t * (offsets[i] - mean)
                }
                axis = CGPoint(x: dx / norm, y: dy / norm)
                if pass == 1 { break }
                let origins = marks.indices.map { i in
                    CGPoint(x: marks[i].x - axis.x * offsets[i], y: marks[i].y - axis.y * offsets[i])
                }
                let center = middle(origins)
                let radius = max(1, 0.95 * hypot(axis.x, axis.y))
                weights = origins.map { 1 / (1 + pow($0.distance(center) / radius, 2)) }
            }
            return axis
        }
        let fingers = slope(tips), palms = slope(bases)
        guard fingers.x > 0, palms.x > 0 else { return nil }
        let axis = fingers.blended(palms, 0.26)
        let pitch = hypot(axis.x, axis.y)
        guard pitch >= max(8, size.width / 72), pitch < size.width / 7,
              abs(axis.y) < 2.25 * axis.x, fingers.distance(palms) < pitch * 1.1 else { return nil }
        let origins = tips.indices.map { i in
            CGPoint(x: tips[i].x - axis.x * offsets[i], y: tips[i].y - axis.y * offsets[i])
        }
        let home = middle(origins)
        let scatter = median(origins.map { $0.distance(home) }) / pitch
        guard scatter < 1.35 else { return nil }

        // The direction from tips to knuckles points toward Space. It flips
        // between a front-facing laptop camera and an overhead view.
        let normal = CGPoint(x: -axis.y / pitch, y: axis.x / pitch)
        func depth(_ a: CGPoint, _ b: CGPoint) -> Double {
            ((a.x - b.x) * normal.x + (a.y - b.y) * normal.y) / pitch
        }
        let depths = bases.indices.map { depth(bases[$0], tips[$0]) }
        let reach = median(depths)
        guard abs(reach) > 0.33,
              depths.filter({ $0 * reach > 0 }).count * 3 >= depths.count * 2 else { return nil }
        let sign = reach > 0 ? 1.0 : -1.0
        // A curled finger projects roughly three key widths from its knuckle.
        // Visible thumbs give a second depth estimate, two rows from home.
        var ratio = min(1, abs(reach) / 3.35)
        let thumbScale = thumbs.map { sign * depth($0.tip.scaled(size), home) / 2 }
            .filter { (0.25...1.45).contains($0) }
        if !thumbScale.isEmpty {
            let weight = thumbScale.count == 2 ? 0.65 : 0.4
            ratio += (median(thumbScale) - ratio) * weight
        }
        ratio = max(0.32, min(1, ratio))
        // Perspective scales the near and far rows around the home row.
        let taper = -sign * min(0.055, pitch / size.width * sqrt(1 - ratio * ratio))
        func corner(_ x: Double, _ row: Double) -> CGPoint {
            let scale = 1 / (1 + taper * row)
            let y = sign * pitch * ratio * row
            let px = home.x + scale * ((x - 6.75) * axis.x + y * normal.x)
            let py = home.y + scale * ((x - 6.75) * axis.y + y * normal.y)
            return CGPoint(x: px / size.width, y: py / size.height)
        }
        let plane = Plane(corners: [corner(0,-2.5), corner(15,-2.5), corner(15,2.5), corner(0,2.5)])
        guard plane.valid else { return nil }
        var knuckles: [Int: CGPoint] = [:]
        for i in bases.indices { knuckles[Int(offsets[i])] = bases[i] }
        let quality = min(1, 0.55 + Double(count) * 0.055 - scatter * 0.22)
        return Estimate(plane: plane, bases: knuckles, quality: quality)
    }
}
