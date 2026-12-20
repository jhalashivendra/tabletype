import Foundation

enum Method: String, CaseIterable {
    case tap = "Tap"
    case hold = "Hold"
}

struct Contact {
    let key: Int
    let location: CGPoint
    let strength: Double
    var finger: Int? = nil
    var hand: Int? = nil
    var alternatives: [Alternative] = []
    var peakTime: Double?
    var outside = false
}

/// Compare fingertips in units of key pitch. Perspective changes the key
/// positions, but the downward direction of a tap stays in camera coordinates.
struct TapHistory {
    private struct Frame {
        let time: Double
        let plane: Plane
        var points: [Int: HandPoint] = [:]
    }

    private var frames: [Frame] = []
    private var lastPeak = -Double.infinity
    private var lastFire = -Double.infinity
    private var previous: Contact?

    mutating func record(_ points: [HandPoint], at time: Double, plane: Plane) {
        guard time.isFinite, plane.valid else { self = TapHistory(); return }
        if let last = frames.last, time <= last.time || time-last.time > 0.17 {
            self = TapHistory()
        }
        frames.removeAll { time - $0.time > 0.55 }
        var frame = Frame(time:time,plane:plane)
        for p in points where p.confidence >= 0.35 {
            frame.points[5*p.hand+p.finger] = p
        }
        frames.append(frame)
    }

    /// Suppress hand translation and simultaneous curling of nearby fingers.
    /// Use only landmarks visible at both ends, so a disappearing thumb cannot
    /// shift the reference point for every other finger.
    private func travel(_ peak: Frame, _ other: Frame, _ p: HandPoint,
                        _ scale: CGSize) -> Double? {
        let id = 5*p.hand+p.finger
        guard let q = other.points[id] else { return nil }
        let dx = (p.tip.x-q.tip.x)*scale.width
        let dy = (p.tip.y-q.tip.y)*scale.height
        let palm = (p.base.y-q.base.y)*scale.height
        guard abs(dx) < 1.15, abs(dy) < 1.4, abs(palm) < 1.1,
              abs(p.base.x-q.base.x)*scale.width < 1.15 else { return nil }

        var peers = [Double]()
        for i in 1...4 where i != p.finger {
            let j = p.hand*5+i
            if let a = peak.points[j], let b = other.points[j] {
                peers.append((a.tip.y-b.tip.y)*scale.height)
            }
        }
        peers.sort()
        let shared = peers.count >= 2 ? (peers[(peers.count-1)/2] + peers[peers.count/2])/2 : palm
        // Measure flexion against the knuckle and isolation from the other
        // fingers. A positive displacement needs actual fingertip movement.
        let isolated = dy - shared
        let bend = dy - palm
        let change = min(0.55*bend + 0.45*isolated, 2*isolated)
        return min(change, max(0, dy)*1.65) - 0.08*abs(dx)
    }

    // At impact the fingertip briefly slows, usually for one exposure.
    // Measure both sides in 2D so a top-down reach or rotated wrist can
    // register even when there is little downward movement in the image.
    private struct Turn {
        let point: HandPoint
        let pause: Double
        let turn: Double
        let flexion: Double
        let joint: Double
        let shorterLeg: Double
        let confidence: Double
        let offset: CGPoint
        let stablePalm: Bool
        let palmIn: CGPoint
        let palmOut: CGPoint

        var sideways: Double { (abs(palmIn.x) + abs(palmOut.x))/2 }
        var rock: Double { (palmIn.y + palmOut.y)/2 }
    }

    private func turns(around i: Int, scale: CGSize) -> [Turn] {
        let frame = frames[i]
        guard i > 1, i+1 < frames.count else { return [] }
        let preceding = frames[i-1]
        let gap = frame.time-preceding.time
        guard gap >= 0.006, gap <= 0.070 else { return [] }
        let center = (frame.time+preceding.time)/2
        let start = frames[..<(i-1)].min { abs($0.time-center+0.083) < abs($1.time-center+0.083) }
        let end = frames[(i+1)...].min { abs($0.time-center-0.083) < abs($1.time-center-0.083) }
        guard let start, let end, (0.045...0.135).contains(center-start.time),
              (0.045...0.135).contains(end.time-center) else { return [] }

        func delta(_ p: CGPoint, _ q: CGPoint) -> CGPoint {
            CGPoint(x: (p.x-q.x)*scale.width, y: (p.y-q.y)*scale.height)
        }
        func length(_ p: CGPoint) -> Double { hypot(p.x,p.y) }
        func offset(_ p: CGPoint, _ q: CGPoint) -> CGPoint { CGPoint(x:p.x-q.x,y:p.y-q.y) }
        let before = 0.083/(center-start.time), after = 0.083/(end.time-center)
        func reversal(_ a: CGPoint,_ b: CGPoint) -> Double {
            // Normalize uneven camera intervals to a common duration.
            let u = CGPoint(x:a.x*before,y:a.y*before)
            let v = CGPoint(x:b.x*after,y:b.y*after)
            // Zero on a steady sweep. A sharp reversal scores higher than
            // a one-sided brake, where the finger may be parking.
            return max(0,hypot(u.x+v.x,u.y+v.y) - 0.5*abs(length(u)-length(v)))
        }
        var result = [Turn]()
        for id in frame.points.keys.sorted() {
            guard let p = frame.points[id], let q = preceding.points[id],
                  let prior = start.points[id], let next = end.points[id] else { continue }
            let tip = q.tip.blended(p.tip,0.5), base = q.base.blended(p.base,0.5)
            let approach = delta(tip,prior.tip), release = delta(tip,next.tip)
            let palmIn = delta(base,prior.base), palmOut = delta(base,next.base)
            let travelIn = length(approach), travelOut = length(release)
            guard max(travelIn,travelOut) < 2.1,
                  max(length(palmIn),length(palmOut)) < 1.45 else { continue }
            let speed = length(delta(p.tip,q.tip)) / gap
            let typical = (travelIn/(center-start.time) + travelOut/(end.time-center)) / 2
            let pause = max(0, 1-speed/max(typical,0.05))
            let turn = reversal(approach, release)
            let flex = reversal(offset(approach,palmIn), offset(release,palmOut))
            // A change of distal joint angle can distinguish a striking
            // finger from a neighbor that simply travels with the hand.
            var joint = 0.0
            if let d = p.dip, let before = prior.dip, let after = next.dip {
                let middle = (q.dip ?? d).blended(d,0.5)
                let bendIn = offset(approach, delta(middle,before))
                let bendOut = offset(release, delta(middle,after))
                joint = min(0.5,reversal(bendIn,bendOut))
            }
            var confidence = (p.confidence + q.confidence)/2
            if p.finger != 0, let d = p.dip, let m = p.pip {
                // The last phalanx tends to look shorter when it points
                // down at the desk. Treat this as weak evidence only.
                let distal = length(delta(p.tip,d))
                let middle = length(delta(d,m))
                if middle > 0.25 {
                    let ratio = distal/middle
                    confidence *= min(1.18,max(0.78,1.28 - 0.48*ratio))
                }
            }
            let translation = CGPoint(x:approach.x+release.x, y:approach.y+release.y)
            let stablePalm = max(length(palmIn),length(palmOut)) < 0.24
            result.append(Turn(point:p,pause:pause,turn:turn,flexion:flex,joint:joint,
                               shorterLeg:min(travelIn,travelOut),
                               confidence:confidence,offset:translation,stablePalm:stablePalm,
                               palmIn:palmIn,palmOut:palmOut))
        }
        return result
    }

    /// Some typists rock the hand around the thumb when pressing Space.
    /// Look for a simultaneous reversal at the knuckles with less travel
    /// at the thumb. A sideways reach or the whole hand sliding is different.
    private func thumbPivot(_ thumb: Turn, peers: [Turn]) -> Double {
        guard peers.count >= 3, thumb.point.finger == 0,
              max(thumb.flexion,thumb.joint) > 0.10 else { return 0 }
        func median(_ numbers: [Double]) -> Double {
            let v = numbers.sorted(), n = v.count
            return (v[n/2] + v[(n-1)/2])/2
        }
        let approach = median(peers.map { $0.palmIn.y })
        let release = median(peers.map { $0.palmOut.y })
        let amplitude = abs(approach + release)/2
        guard approach * release > 0, min(abs(approach),abs(release)) > 0.14,
              amplitude > 0.26, abs(thumb.rock) < 0.64*amplitude,
              max(thumb.sideways, median(peers.map { $0.sideways })) < amplitude*0.55,
              abs(median(peers.map { $0.offset.y }))/2 < 0.80*amplitude else { return 0 }
        return min(1,2*amplitude-abs(thumb.rock)) * (0.65 + 0.35*thumb.confidence)
    }

    private func contact(_ p: HandPoint, _ location: CGPoint, _ model: KeyModel,
                         _ strength: Double, free: Bool) -> Contact? {
        let key: Int
        if p.finger == 0 {
            // The thumb tip sits beyond the pad that strikes Space.
            // Allow a small overhang, never an accidental letter or modifier.
            let space = Pad.all[Pad.space].rect
            guard space.insetBy(dx:-0.45, dy:-0.48).contains(location) ||
                (free && (1...14).contains(location.x) && (1.5...7.5).contains(location.y)) else { return nil }
            key = Pad.space
        } else {
            if let id = model.classify(location) { key = id }
            else {
                // Never turn out-of-plane motion into a control or Delete.
                // Retain it as a possible calibration/word observation.
                guard free, (-4...19).contains(location.x), (-3...8).contains(location.y),
                      let nearest = Pad.letters.min(by:{ $0.center.distance(location) < $1.center.distance(location) }) else { return nil }
                return Contact(key:nearest.id,location:location,strength:strength,
                               finger:p.finger,hand:p.hand,outside:true)
            }
        }
        return Contact(key:key,location:location,strength:strength,finger:p.finger,hand:p.hand)
    }

    /// Find the strongest downstroke and release. An optional microphone
    /// impulse narrows the time search and lets shallow movements qualify.
    mutating func detect(at time: Double, impact: Double? = nil, size: CGSize,
                         plane: Plane, model: KeyModel, sensitivity: Double, free: Bool = false) -> Contact? {
        guard frames.count >= 3, size.width > 0, size.height > 0, plane.valid else { return nil }
        let assisted = impact != nil
        guard assisted || time - lastFire > 0.070 else { return nil }
        let threshold = (assisted ? 0.115 - 0.075*sensitivity : 0.285 - 0.178*sensitivity)
        var competing = [Int:(hit:Contact, time:Double)]()
        var best: Contact?
        var bestTime = 0.0

        for i in 1..<(frames.count-1) {
            let peak = frames[i]
            let delta = abs(peak.time - (impact ?? time))
            guard delta <= (assisted ? 0.055 : 0.125),
                  peak.time-lastPeak >= 0.074 else { continue }
            // The projected board can move between contact and release.
            // Use the layout visible when this fingertip reached the desk.
            let pitch = peak.plane.pitch(in:size)
            let scale = CGSize(width:size.width/pitch, height:size.height/pitch)
            let map = peak.plane.transform
            let motions = turns(around:i,scale:scale)
            var brakes: [Int:Double] = [:]
            for hand in 0...1 {
                let peers = motions.filter { $0.point.hand == hand && $0.point.finger != 0 }
                let values = peers.map { min(1,$0.turn)*$0.pause }
                brakes[hand] = values.reduce(0,+) / Double(max(2,values.count))
            }
            for id in peak.points.keys.sorted() {
                guard let p = peak.points[id], p.confidence >= (assisted ? 0.38 : 0.45),
                      assisted || frames.last?.points[id] != nil else { continue }
                var down = 0.0, up = 0.0, recentDown = 0.0
                var before = false, after = false
                for j in frames.indices where i != j {
                    let dt = frames[j].time-peak.time
                    guard dt >= -0.175, dt <= 0.125, abs(dt) >= 0.015,
                          let travel = travel(peak, frames[j], p, scale) else { continue }
                    // Favor a quick change over slow drift of equal magnitude.
                    let value = travel * min(1, 0.105/abs(dt))
                    if dt < 0 {
                        if dt >= -0.09 {
                            before = true
                            recentDown = max(recentDown,value)
                        }
                        down = max(down,value)
                    } else {
                        if dt <= 0.09 { after = true }
                        up = max(up,value)
                    }
                }
                // Never interpret a landmark vanishing and reappearing as
                // the downstroke or release of a tap.
                guard before, after else { continue }
                guard let location = map.keyboard(p.tip) else { continue }
                let vertical = (0.48*down + 0.24*up + 0.42*min(down,up)) * p.confidence
                var score = 0.0
                if assisted {
                    if max(down,up) >= threshold {
                        score = min(0.25,vertical) * (1 - delta*10)
                    }
                } else if down >= threshold && recentDown >= threshold*0.45 && up >= threshold*0.80 {
                    // A distant approach followed by jitter while the finger
                    // rests can look like a fresh tap. Require recent travel.
                    score = vertical
                }

                if let turn = motions.first(where: { $0.point.hand == p.hand && $0.point.finger == p.finger }) {
                    let support = brakes[p.hand] ?? 0
                    let peers = motions.filter {
                        $0.point.hand == p.hand && $0.point.finger != 0 && $0.point.finger != p.finger
                    }
                    let separation = peers.map { $0.offset.distance(turn.offset) }.sorted()
                    let isolation = separation.count >= 2 ? separation[separation.count/2] : turn.flexion
                    let bend = min(0.8,turn.flexion) + 0.3*turn.joint
                    let confidence = min(1.1,turn.confidence + 0.18)
                    let reversal = min(1.1,turn.turn)
                    let energy = (0.42*reversal + 0.23*bend)*turn.pause + 0.35*support
                    let timing = assisted ? max(0, 1 - delta*19) : 1
                    if assisted {
                        // The impulse identifies the stop. A reach can be
                        // lateral or upward in the lens, even for a firm tap.
                        if turn.pause < 0.05, reversal < threshold { continue }
                        if bend > threshold, reversal > threshold, isolation > threshold, turn.pause > 0.12 {
                            score += timing * confidence * energy
                        }
                    } else if turn.pause > 0.64, turn.shorterLeg > threshold*0.65,
                              bend > threshold, reversal > threshold*2, isolation > threshold {
                        // Returning to a raised resting pose between two reaches
                        // produces a sharp reversal in both the tip and wrist.
                        // Reject that reversal only if the same finger just hit
                        // the desk, and it lacks an independent tap trajectory.
                        if let old = previous, old.hand == p.hand, old.finger == p.finger,
                           peak.time-lastPeak < 0.30, min(down,up) < threshold*0.35,
                           turn.palmIn.y < -threshold*0.35, turn.palmOut.y < -threshold*0.35 {
                            continue
                        }
                        // A single flexing finger over a planted palm needs
                        // no braking evidence from the rest of that hand.
                        let independent = turn.stablePalm && isolation > reversal*0.5 && turn.joint > 0.16
                        let supported = support > 0.20 && (turn.joint > 0.12 || min(up,down) > threshold*0.35)
                        if independent || supported {
                            score = max(score,confidence*energy*0.48)
                        }
                    }
                    if p.finger == 0 {
                        // A thumb travelling sideways with the hand can pass
                        // over Space even as a different finger hits a letter.
                        if turn.sideways > 0.25, abs(turn.offset.x) > abs(turn.offset.y) {
                            score *= 0.28
                        }
                        if min(down,up) < threshold*0.35 { score *= 0.54 }
                        score = max(score,timing*thumbPivot(turn,peers:peers))
                    } else if Pad.all[Pad.space].rect.contains(location), !turn.stablePalm {
                        // Keep deliberate finger strikes, but prefer a nearby
                        // letter to an incidental crossing of the bottom row.
                        if min(down,up) < threshold*0.5 { score *= 0.58 }
                    }
                }
                guard score > 0, let hit = contact(p,location,model,score,free:free) else { continue }
                // Resting thumbs are often partly hidden behind the index
                // fingers. A weak, unconfirmed excursion should not end a word.
                if !assisted, hit.key == Pad.space, score < 0.16-0.04*sensitivity { continue }
                if !assisted, let old = previous {
                    if hit.key == old.key && peak.time-lastPeak < 0.15 { continue }
                    if p.hand == old.hand && peak.time-lastPeak < 0.105 { continue }
                }
                if Pad.all[hit.key].letter, score > (competing[hit.key]?.hit.strength ?? 0) {
                    competing[hit.key] = (hit, peak.time)
                }
                if score > (best?.strength ?? 0) {
                    best = hit
                    bestTime = peak.time
                }
            }
        }
        if var winner = best {
            // With several visible fingers, compare a short release window
            // before committing. One frame can favor the first finger to move.
            if !assisted, (frames.last?.points.count ?? 0) >= 4, time-bestTime < 0.045 { return nil }
            let candidates = competing.values.filter {
                $0.hit.key != winner.key && abs($0.time-bestTime) <= 0.058 &&
                $0.hit.strength > winner.strength*0.32
            }.sorted { $0.hit.strength > $1.hit.strength }
            for candidate in candidates.prefix(3) {
                let ratio = candidate.hit.strength/winner.strength
                let penalty = Float(0.50 - 1.1*log(ratio) + 3*abs(candidate.time-bestTime))
                winner.alternatives.append(Alternative(point:candidate.hit.location,penalty:penalty))
            }
            winner.peakTime = bestTime
            previous = winner
            best = winner
            lastPeak = bestTime
            lastFire = time
            if !assisted { frames.removeAll { $0.time <= bestTime } }
        }
        return best
    }
}

struct Motion {
    private var history = TapHistory()
    private var holdID: Int?
    private var holdKey: Int?
    private var holdStart = 0.0
    private var lastHold = -Double.infinity
    private(set) var progress = 0.0

    mutating func reset() { self = Motion() }

    mutating func update(points: [HandPoint], time: Double, size: CGSize,
                         plane: Plane, model: KeyModel, method: Method,
                         sensitivity: Double, delay: Double, free: Bool = false) -> Contact? {
        guard size.width > 0, size.height > 0, plane.valid else { reset(); return nil }
        if method == .tap {
            history.record(points,at:time,plane:plane)
            return history.detect(at:time,size:size,plane:plane,model:model,sensitivity:sensitivity,free:free)
        }

        let transform = plane.transform
        let choices = points.compactMap { p -> (Int,Int,CGPoint)? in
            guard p.finger == 1, p.confidence >= 0.42,
                  let point = transform.keyboard(p.tip), let key = model.classify(point) else { return nil }
            return (p.hand,key,point)
        }
        guard let choice = choices.first(where: { $0.0 == holdID }) ?? choices.first else {
            if time - lastHold > 0.14 { holdKey = nil; holdID = nil; progress = 0 }
            return nil
        }
        if choice.0 != holdID || choice.1 != holdKey || time - lastHold > 0.17 || time < lastHold {
            holdID = choice.0; holdKey = choice.1; holdStart = time
            progress = 0
        }
        lastHold = time
        guard progress < 1 else { return nil }
        progress = min(1, max(0,(time - holdStart)/delay))
        if progress >= 1 {
            return Contact(key:choice.1, location:choice.2, strength:1, finger:1, hand:choice.0)
        }
        return nil
    }
}
