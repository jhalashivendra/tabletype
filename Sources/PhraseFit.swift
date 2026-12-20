import Foundation
import CoreGraphics

/// Map the known phrase into one fixed, hand-derived reference plane. No
/// frame after setup participates in this fit. All distances are key pitches.
struct PhraseFit {
    static let phrase = "hey, how are you?"
    static let targets: [Pad] = phrase.map { letter in
        let name = letter == "?" ? "/" : String(letter)
        return Pad.all.first { $0.normal == name }!
    }
    let plane: Plane
    let matches: Int
    let coverage: Int
    let alignmentPairs: [(target: Int, observation: Int)]

    /// Correct the seed in desk coordinates. Composing with the original
    /// projection preserves its perspective, including a reversed camera view.
    private struct Map {
        var origin = CGPoint(x: 7.5, y: 2.5)
        var across = CGPoint(x: 1, y: 0)
        var down = CGPoint(x: 0, y: 1)

        func apply(_ p: CGPoint) -> CGPoint {
            let x = p.x - 7.5, y = p.y - 2.5
            return CGPoint(x: origin.x + x * across.x + y * down.x,
                           y: origin.y + x * across.y + y * down.y)
        }

        var plausible: Bool {
            let area = across.x * down.y - across.y * down.x
            return (0.5...1.75).contains(across.x) && (0.4...1.9).contains(down.y)
                && abs(across.y) < across.x * 0.65 && abs(down.x) < down.y * 0.85
                && area > 0.28 && area < 2.7
        }

        func anchor(_ i: Int, near hit: CGPoint) -> CGPoint {
            let pad = targets[i]
            guard pad.id == Pad.space else { return pad.center }
            // Any point along the spacebar is a legitimate thumb contact.
            let c = apply(pad.center)
            let along = ((hit.x - c.x) * across.x + (hit.y - c.y) * across.y)
                / (across.x * across.x + across.y * across.y)
            return CGPoint(x: min(pad.rect.maxX, max(pad.rect.minX, pad.center.x + along)), y: pad.center.y)
        }
    }

    private struct Pair {
        let index: Int
        let observed: Int
        let target: CGPoint
        let hit: CGPoint
        let error: Double
    }

    /// A sequence alignment can discard a duplicate event or skip a missed
    /// contact without shifting every subsequent letter. Leave the untyped
    /// tail free so the same algorithm gives progress while typing.
    private static func align(_ contacts: [CGPoint], using map: Map, radius: Double) -> [Pair] {
        let width = targets.count + 1
        var steps = Array(repeating: UInt8(0), count: width * (contacts.count + 1))
        var costs = (0..<width).map { Double($0) * 0.80 }
        for (j, p) in contacts.enumerated() {
            var previous = costs[0]
            costs[0] += 1
            for i in 1..<width {
                let anchor = map.anchor(i - 1, near: p)
                let distance = map.apply(anchor).distance(p) / radius
                let match = previous + distance * distance
                let miss = costs[i - 1] + 0.80
                let extra = costs[i] + 1
                previous = costs[i]
                costs[i] = min(match, miss, extra)
                steps[(j + 1) * width + i] = costs[i] == match ? 1 : (costs[i] == miss ? 2 : 3)
            }
        }
        var i = costs.indices.min { costs[$0] < costs[$1] }!
        var j = contacts.count
        var result = [Pair]()
        while i > 0 && j > 0 {
            switch steps[j * width + i] {
            case 1:
                i -= 1
                j -= 1
                let p = contacts[j], target = map.anchor(i, near: p)
                result.append(Pair(index: i, observed: j, target: target, hit: p, error: map.apply(target).distance(p)))
            case 2: i -= 1
            default: j -= 1
            }
        }
        return result.reversed()
    }

    /// Centered, robust least squares for the two pitch vectors. The seed
    /// acts as a weak prior, especially on row depth (no numbers in the phrase).
    private static func refine(_ pairs: [Pair]) -> Map? {
        guard pairs.count >= 4 else { return nil }
        var sum = 0.0, u = 0.0, v = 0.0, x = 0.0, y = 0.0
        var uu = 0.0, uv = 0.0, vv = 0.0, ux = 0.0, vx = 0.0, uy = 0.0, vy = 0.0
        for pair in pairs {
            let weight = min(1, 0.56 / max(0.01, pair.error))
            let p = pair.target, q = pair.hit
            sum += weight
            u += weight * p.x
            v += weight * p.y
            x += weight * q.x
            y += weight * q.y
            uu += weight * p.x * p.x
            uv += weight * p.x * p.y
            vv += weight * p.y * p.y
            ux += weight * p.x * q.x
            vx += weight * p.y * q.x
            uy += weight * p.x * q.y
            vy += weight * p.y * q.y
        }
        let prior = 1.4
        uu += prior - u * u / sum
        vv += prior - v * v / sum
        uv -= u * v / sum
        ux += prior - u * x / sum
        vy += prior - v * y / sum
        vx -= v * x / sum
        uy -= u * y / sum
        let determinant = uu * vv - uv * uv
        guard determinant > 0 else { return nil }
        var map = Map()
        map.across = CGPoint(x: (ux * vv - vx * uv) / determinant, y: (uy * vv - vy * uv) / determinant)
        map.down = CGPoint(x: (vx * uu - ux * uv) / determinant, y: (vy * uu - uy * uv) / determinant)
        let predicted = map.apply(CGPoint(x: u / sum, y: v / sum))
        map.origin.x += x / sum - predicted.x
        map.origin.y += y / sum - predicted.y
        return map.plausible ? map : nil
    }

    /// Use the two outer quartiles to estimate offset and scale independently
    /// of exact correspondences. This also works when the first tap was stray.
    private static func spread(_ contacts: [CGPoint]) -> Map {
        let source = targets.prefix(contacts.count).map(\.center)
        func limits(_ samples: [Double]) -> (Double, Double) {
            let sorted = samples.sorted(), n = max(1, samples.count / 4)
            return (sorted.prefix(n).reduce(0, +) / Double(n),
                    sorted.suffix(n).reduce(0, +) / Double(n))
        }
        func axis(_ a: [Double], _ b: [Double]) -> (scale: Double, offset: Double) {
            let (u, v) = limits(a), (x, y) = limits(b)
            let scale = min(1.5, max(0.65, (y - x) / max(0.1, v - u)))
            return (scale, (x + y - scale * (v + u)) / 2)
        }
        let x = axis(source.map { Double($0.x) }, contacts.map { Double($0.x) })
        let y = axis(source.map { Double($0.y) }, contacts.map { Double($0.y) })
        let center = CGPoint(x: x.offset + 7.5 * x.scale, y: y.offset + 2.5 * y.scale)
        return Map(origin: center, across: CGPoint(x: x.scale, y: 0),
                   down: CGPoint(x: 0, y: y.scale))
    }

    /// Compare three initial hypotheses in the seed coordinate system. Each
    /// estimate is refined against the whole sequence independently.
    private static func alignment(_ contacts: [CGPoint]) -> (Map, [Pair]) {
        let first = targets[0].center
        let shift = CGPoint(x: 7.5 + contacts[0].x - first.x, y: 2.5 + contacts[0].y - first.y)
        var starts = [Map(), Map(origin: shift)]
        if contacts.count >= 5 { starts.append(spread(contacts)) }
        var result = (Map(), [Pair]())
        var best = -Double.infinity
        for start in starts {
            var map = start
            var pairs = align(contacts, using: map, radius: 1.8)
            for radius in [1.5, 1.25, 1.1, 1.05, 1.05] {
                guard let next = refine(pairs) else { break }
                map = next
                pairs = align(contacts, using: map, radius: radius)
            }
            // A large offset or rotation can give plausible local matches
            // even if the combined geometry is unsupported.
            if contacts.count >= 15, refine(pairs) == nil { continue }
            let length = (pairs.last?.index ?? -1) + 1
            let score = pairs.reduce(-0.8 * Double(length)) { $0 + 1.8 - $1.error * $1.error }
            if score > best {
                best = score
                result = (map, pairs)
            }
        }
        return result
    }

    static func progress(contacts: [CGPoint]) -> Int {
        guard !contacts.isEmpty, contacts.count <= 40,
              contacts.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return 0 }
        // Relative reaches distinguish H → E → Y even far from the seed.
        if contacts.count < 4 {
            guard contacts.count > 1, contacts[0].x - contacts[1].x > 1 else { return 1 }
            return contacts.count == 3 && contacts[2].x - contacts[1].x > 1 ? 3 : 2
        }
        let pairs = alignment(contacts).1
        if let good = consensus(pairs, count: contacts.count), let last = good.last {
            return last.index + 1
        }
        let seen = (pairs.last?.index ?? -1) + 1
        return min(targets.count - 1, contacts.count + 2, seen)
    }

    private static func consensus(_ pairs: [Pair], count: Int) -> [Pair]? {
        guard count >= 15 else { return nil }
        let good = pairs.filter { $0.error <= 1.04 }
        // Only the last observation can finish the phrase. Missing punctuation
        // is eligible for manual confirmation if all of "you" was present.
        guard let last = good.last, last.observed == count - 1,
              last.index >= targets.count - 2, last.error <= 0.95,
              good.count >= 12, good.count * 3 >= count * 2,
              good.filter({ (0...2).contains($0.index) }).count >= 2,
              good.filter({ (5...7).contains($0.index) }).count >= 2,
              good.filter({ (9...11).contains($0.index) }).count >= 2,
              good.filter({ (13...16).contains($0.index) }).count >= 3,
              good.filter({ $0.target.y >= 3.5 }).count >= 2,
              good.filter({ $0.target.x <= 5 }).count >= 2,
              good.filter({ $0.target.x >= 8 }).count >= 2,
              good.map(\.error).sorted()[good.count / 2] <= 0.65 else { return nil }
        return good
    }

    static func estimate(seed: Plane, contacts: [CGPoint]) -> PhraseFit? {
        guard seed.valid, (15...40).contains(contacts.count),
              contacts.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let (map, pairs) = alignment(contacts)
        guard let good = consensus(pairs, count: contacts.count), let last = good.last else { return nil }
        let transform = seed.transform
        let corners = [CGPoint.zero, CGPoint(x: 15, y: 0), CGPoint(x: 15, y: 5), CGPoint(x: 0, y: 5)]
        let plane = Plane(corners: corners.map { transform.screen(map.apply($0)) })
        guard plane.valid else { return nil }
        return PhraseFit(plane: plane, matches: good.count, coverage: last.index + 1,
                         alignmentPairs: good.map { ($0.index, $0.observed) })
    }
}
