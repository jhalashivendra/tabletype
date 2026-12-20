import Foundation

// A tap is a time reference into the frame stream. Its provisional letter may
// change as the release, the next reach and the resting fingers become visible.
struct FingerTrace {
    let time: Double
    let hand: Int
    let finger: Int
    let point: CGPoint
    let alternatives: [Alternative]
}

struct MotionEvidence {
    let trace: FingerTrace
    let point: CGPoint
    let offset: CGPoint
    let right: Bool
    let reliability: Double
    let fingerWeight: Double
    let knownKeys: [Int:Int]
    let alternatives: [Alternative]
}

// Estimates common hand travel separately from an individual finger's reach.
// Only normalized hand landmarks are retained, never the camera images.
struct IntentWindow {
    private struct Frame {
        let time: Double
        var joints = [Int:HandPoint]()
    }
    static let duration = 2.0
    private var frames = [Frame]()
    private var collecting = true
    private var lastSetupSample = -Double.infinity
    private var anchors = [Int:HandPoint]()
    private var habits = [Int:[Int:Int]]()
    private var poseSamples: [Int:[HandPoint]] = [:]
    private(set) var lastTime = -Double.infinity
    var frameCount: Int { frames.count }
    var span: Double { frames.first.map { lastTime - $0.time } ?? 0 }
    var firstTime: Double { frames.first?.time ?? .infinity }

    // Break trails at gaps in tracking instead of connecting unrelated tips.
    func trail(for p:HandPoint) -> [CGPoint] {
        let key = p.hand*5+p.finger
        var line = [CGPoint]()
        var next = lastTime
        for frame in frames.reversed() {
            guard lastTime-frame.time < 0.38, next-frame.time < 0.1,
                  let joint = frame.joints[key] else { break }
            line.append(joint.tip)
            next = frame.time
        }
        return line
    }

    private static func median(_ a:[Double]) -> Double {
        let v = a.sorted()
        return (v[v.count/2] + v[(v.count-1)/2]) * 0.5
    }
    private static func median(_ a:[CGPoint]) -> CGPoint {
        CGPoint(x:median(a.map { Double($0.x) }),y:median(a.map { Double($0.y) }))
    }
    mutating func clearFrames() {
        frames.removeAll(keepingCapacity:true)
        lastTime = -.infinity
    }
    mutating func observe(_ points:[HandPoint], at time:Double, samplingHome:Bool) {
        guard time.isFinite else { clearFrames(); return }
        if time <= lastTime || time-lastTime > 0.4 {
            clearFrames()
            if samplingHome { poseSamples.removeAll(); anchors.removeAll() }
        }
        lastTime = time
        frames.removeAll { time-$0.time > Self.duration }
        var frame = Frame(time:time)
        for p in points where p.confidence >= 0.35 {
            let id = p.hand*5+p.finger
            frame.joints[id] = p
            if (samplingHome || collecting) && p.finger > 0 {
                poseSamples[id,default:[]].append(p)
                if poseSamples[id]!.count > 12 { poseSamples[id]!.removeFirst() }
            }
        }
        frames.append(frame)
        if !samplingHome && collecting && frames.count >= 8 { finishHome() }
        if frames.count > 300 { frames.removeFirst(frames.count-300) }
    }
    mutating func finishHome() {
        for (id,samples) in poseSamples where samples.count >= 3 {
            let p = samples[0]
            anchors[id] = HandPoint(hand:p.hand,finger:p.finger,tip:Self.median(samples.map(\.tip)),
                                     base:Self.median(samples.map(\.base)),confidence:1)
        }
        collecting = false
        poseSamples.removeAll()
    }

    // The first resting pose can be some distance from where the user
    // eventually types. Use the median observed over the setup phrase as
    // the neutral palm reference for the fitted plane. No frame can become
    // the reference by itself. Limit by elapsed time rather than camera FPS.
    mutating func sampleSetupPose(_ points:[HandPoint], at time:Double) {
        guard time-lastSetupSample >= 0.09 else { return }
        lastSetupSample = time
        for p in points where p.finger > 0 && p.confidence >= 0.45 {
            let id = p.hand*5+p.finger
            poseSamples[id,default:[]].append(p)
            if poseSamples[id]!.count > 96 { poseSamples[id]!.removeFirst() }
        }
    }
    mutating func finishSetupPose() {
        poseSamples = poseSamples.filter { $0.value.count >= 8 }
        finishHome()
    }

    // Learn finger use from aligned setup taps and explicit corrections. A
    // non-touch typist is free to use one index finger across several columns.
    mutating func learn(_ pad:Pad, from trace:FingerTrace?) {
        guard pad.letter, let trace, (1...4).contains(trace.finger) else { return }
        let id = 5*trace.hand+trace.finger
        let seen = habits[id]?[pad.id] ?? 0
        habits[id,default:[:]][pad.id] = min(8,seen+1)
    }

    // Estimate the noise floor from motion relative to each finger's
    // knuckle. The median across the hand is insensitive to one active
    // finger or a whole-hand translation. Only lower the detection
    // threshold when a sequence of well tracked frames supports it.
    func detectionInput(_ points:[HandPoint], setting:Double, pitch:Double, size:CGSize) -> ([HandPoint],Double) {
        guard frames.count >= 9, pitch > 0 else { return (points,setting) }
        var residuals = [Double](), joints = [Double]()
        let recent = frames.suffix(15)
        for (a,b) in zip(recent,recent.dropFirst()) where b.time-a.time < 0.095 {
            for (id,p) in b.joints where p.confidence >= 0.65 && p.finger > 0 {
                guard let q = a.joints[id], q.confidence >= 0.65 else { continue }
                let dx = (p.tip.x-p.base.x)-(q.tip.x-q.base.x)
                let dy = (p.tip.y-p.base.y)-(q.tip.y-q.base.y)
                residuals.append(hypot(dx*size.width,dy*size.height)/pitch)
                if let u = p.dip, let v = q.dip {
                    let x = (u.x-p.base.x)-(v.x-q.base.x)
                    let y = (u.y-p.base.y)-(v.y-q.base.y)
                    joints.append(hypot(x*size.width,y*size.height)/pitch)
                }
            }
        }
        guard residuals.count >= 34 else { return (points,setting) }
        let noise = Self.median(residuals)
        let jointNoise = joints.count*4 >= residuals.count*3 ? Self.median(joints) : noise
        let guided = noise > 0.03 && jointNoise < min(0.025,noise*0.52)
        let steady = min(1,max(0,(0.044-(guided ? max(noise*0.42,jointNoise) : noise))/0.022))
        let sensitivity = min(1,setting+steady*min(setting*0.54,(1-setting)*0.63))
        guard guided else { return (points,sensitivity) }
        // When the last joint tracks reliably but the tip flickers, filter
        // only the small residual of the tip relative to that joint. Keep
        // the current joint motion so a shallow strike is not averaged away.
        let filtered = points.map { p -> HandPoint in
            guard let d = p.dip else { return p }
            var offsets = [CGPoint]()
            for frame in frames.suffix(5).reversed() {
                guard lastTime-frame.time <= 0.16, let q = frame.joints[p.hand*5+p.finger],
                      let u = q.dip else { break }
                offsets.append(CGPoint(x:q.tip.x-u.x-0.25*(u.x-q.base.x),
                                       y:q.tip.y-u.y-0.25*(u.y-q.base.y)))
            }
            guard offsets.count >= 3 else { return p }
            let r = Self.median(offsets)
            let aim = CGPoint(x:d.x+0.25*(d.x-p.base.x)+r.x,y:d.y+0.25*(d.y-p.base.y)+r.y)
            let error = p.tip.scaled(size).distance(aim.scaled(size))/pitch
            guard error < 0.20 else { return p }
            return HandPoint(hand:p.hand,finger:p.finger,tip:p.tip.blended(aim,0.70),
                             base:p.base,confidence:p.confidence,dip:p.dip,pip:p.pip)
        }
        return (filtered,sensitivity)
    }

    // A shallow stroke can be too weak to count as a contact on its own.
    // Search for an isolated reach and return between definite hits. The
    // resulting costs can support one missing letter in a candidate word.
    // This path cannot create taps, spaces, controls or output by itself.
    func omission(after previous:Double?, before current:Double, on plane:Plane) -> [Float]? {
        let start = max(previous ?? firstTime, firstTime)
        let gap = current-start
        guard gap > 0.40, (previous == nil || gap < 1.15), frames.count >= 9 else { return nil }
        let map = plane.transform
        var candidate:FingerTrace?
        var strength = 0.28
        for frame in frames where frame.time > max(start+0.145,current-0.79) && frame.time < current-0.145 {
            guard let a = frames.last(where:{ $0.time <= frame.time-0.132 }),
                  let b = frames.first(where:{ $0.time >= frame.time+0.132 }),
                  frame.time-a.time < 0.198, b.time-frame.time < 0.198 else { continue }
            for id in frame.joints.keys.sorted() {
                guard let p = frame.joints[id], p.finger > 0, p.confidence > 0.55,
                      let q = a.joints[id], let r = b.joints[id],
                      let tip = map.keyboard(p.tip), let base = map.keyboard(p.base),
                      let at = map.keyboard(q.tip), let ab = map.keyboard(q.base),
                      let bt = map.keyboard(r.tip), let bb = map.keyboard(r.base) else { continue }
                let x1 = (tip.x-base.x)-(at.x-ab.x), y1 = (tip.y-base.y)-(at.y-ab.y)
                let x2 = (tip.x-base.x)-(bt.x-bb.x), y2 = (tip.y-base.y)-(bt.y-bb.y)
                let l = hypot(x1,y1), h = hypot(x2,y2)
                guard min(l,h) > 0.20, max(l,h) < 2.15 else { continue }
                let alignment = (x1*x2+y1*y2)/(l*h)
                let score = min(l,h)*alignment*p.confidence
                if score > strength {
                    candidate = FingerTrace(time:frame.time,hand:p.hand,finger:p.finger,point:tip,alternatives:[])
                    strength = score
                }
            }
        }
        guard let candidate, let hit = evidence(candidate,on:plane),
              hit.reliability > 0.5 else { return nil }
        return Pad.letters.map { pad in
            let d = pad.center.distance(hit.point)
            let sidePenalty = (pad.center.x >= 6.85) == hit.right ? 0.0 : 1.1
            return Float(min(2.88,max(0.33,1.49-strength*1.4)+1.65*d*d+sidePenalty))
        }
    }

    // All measurements are converted with the same plane, including the
    // initial neutral pose. The plane itself never follows the user's hands.
    func evidence(_ trace:FingerTrace, on plane:Plane) -> MotionEvidence? {
        guard trace.time >= firstTime, trace.time <= lastTime+0.001, trace.finger > 0 else { return nil }
        let map = plane.transform
        let id = trace.hand*5+trace.finger
        guard let peak = frames.min(by:{abs($0.time-trace.time) < abs($1.time-trace.time)}),
              abs(peak.time-trace.time) <= 0.055, let finger = peak.joints[id] else { return nil }
        let palm = peak.joints.values.filter { $0.hand == trace.hand && $0.finger > 0 }
        let other = peak.joints.values.filter { $0.hand != trace.hand && $0.finger > 0 }
        let palmX = Self.median(palm.map { $0.base.x })
        let right:Bool
        if !other.isEmpty {
            right = palmX > Self.median(other.map { $0.base.x })
        } else if let center = map.keyboard(finger.base) {
            right = center.x >= 6.75
        } else { return nil }
        let side:Double = right ? 1 : -1
        var rest = [Int:(tip:CGPoint,base:CGPoint)]()
        for f in 1...4 {
            let key = trace.hand*5+f
            if let ref = anchors[key], let tip = map.keyboard(ref.tip), let base = map.keyboard(ref.base) {
                rest[key] = (tip,base)
            }
        }
        // Estimate translation from *other* fingers at each exposure. A
        // single moving fingertip must not pull its own home position along.
        // Weight near frames more, while the full two seconds provide the
        // slow trend and distinguish a transient reach from a resting shift.
        var trajectory = [(time:Double,delta:CGPoint,weight:Double)]()
        var approach = [CGPoint](), release = [CGPoint]()
        var bend = 0.0
        let peakBase = map.keyboard(finger.base) ?? trace.point
        for frame in frames {
            let dt = frame.time-trace.time
            var shifts = [CGPoint]()
            for f in 1...4 where f != trace.finger {
                let key = 5*trace.hand+f
                guard let peer = frame.joints[key], let tip = map.keyboard(peer.tip),
                      let base = map.keyboard(peer.base) else { continue }
                let move:CGPoint
                if let neutral = rest[key] {
                    let knuckle = CGPoint(x:base.x-neutral.base.x,y:base.y-neutral.base.y)
                    let end = CGPoint(x:tip.x-neutral.tip.x,y:tip.y-neutral.tip.y)
                    // Curled or reaching neighbors are poor palm references.
                    move = knuckle.blended(end,knuckle.distance(end) < 0.6 ? 0.32 : 0.05)
                } else {
                    let home = CGPoint(x:6.75+side*(Double(f)+0.5),y:2.5)
                    move = CGPoint(x:tip.x-home.x,y:tip.y-home.y)
                }
                if move.distance(.zero) < 4.8 { shifts.append(move) }
            }
            if shifts.count >= 2 {
                let delta = Self.median(shifts)
                let scatter = Self.median(shifts.map { $0.distance(delta) })
                trajectory.append((dt,delta,1/(1+scatter*scatter*3)))
            }
            if abs(dt) >= 0.035, abs(dt) <= 0.30, let p = frame.joints[id],
               let tip = map.keyboard(p.tip), let base = map.keyboard(p.base) {
                let relative = CGPoint(x:tip.x-base.x+peakBase.x,y:tip.y-base.y+peakBase.y)
                if dt < 0 { approach.append(relative) } else { release.append(relative) }
                if let a = finger.dip, let b = p.dip, let d0 = map.keyboard(a), let d1 = map.keyboard(b) {
                    let d = hypot((trace.point.x-d0.x)-(tip.x-d1.x),(trace.point.y-d0.y)-(tip.y-d1.y))
                    bend = max(bend,min(0.7,d))
                }
            }
        }
        guard trajectory.count >= 4, let first = trajectory.first, let last = trajectory.last,
              last.time-first.time >= 0.09 else { return nil }
        let trend = Self.median(trajectory.map(\.delta))
        var x = 0.0, y = 0.0, denominator = 0.0, coherence = 0.0
        for sample in trajectory {
            let weight = sample.weight * (0.075 + exp(-abs(sample.time)/0.105))
            let d = sample.delta.distance(trend)
            let robust = weight / (1+0.28*d*d)
            x += robust*sample.delta.x; y += robust*sample.delta.y; denominator += robust
            coherence += robust*sample.weight
        }
        guard denominator > 0.001 else { return nil }
        let support = min(1.0,Double(trajectory.count)/9) * min(1,coherence/denominator+0.12)
        let recent = CGPoint(x:x/denominator,y:y/denominator)
        let consistent = recent.distance(trend) < 0.56
        let drift = recent.blended(trend,consistent ? 0.12 : 0.27)
        let amount = support * (consistent ? 0.98 : 0.77)
        let dx = min(2.4,max(-2.4,drift.x))*amount
        let dy = min(1.85,max(-1.85,drift.y))*amount
        var inferred = CGPoint(x:trace.point.x-dx,y:trace.point.y-dy)
        // Measure the direction of the excursion relative to the knuckle,
        // using both the approach and the release. A return toward the same
        // resting pose is stronger evidence than simply crossing a key.
        var isolation = 0.0
        if !approach.isEmpty && !release.isEmpty {
            let a = Self.median(approach), b = Self.median(release)
            let excursion = trace.point.distance(a.blended(b,0.5))
            isolation = min(1,(excursion+bend)/(0.48+a.distance(b)))
            if let neutral = rest[id], neutral.tip.distance(a.blended(b,0.5)) < 0.85 {
                let home = CGPoint(x:6.75+side*(Double(trace.finger)+0.5),y:2.5)
                let reference = a.blended(b,0.5)
                let reach = CGPoint(x:home.x+trace.point.x-reference.x,y:home.y+trace.point.y-reference.y)
                if reach.distance(inferred) < 1.35 {
                    inferred = inferred.blended(reach,0.22*isolation)
                }
            }
        }
        let prior = habits[id] ?? [:]
        let assigned = prior.keys.compactMap { key -> Double? in
            let p = Pad.all[key].center
            return abs(p.x-(6.75+side*(Double(trace.finger)+0.5)))
        }
        let typical = assigned.isEmpty ? 0.75 : max(0.18,1-Self.median(assigned)*0.32)
        let alternatives = trace.alternatives.map { option -> Alternative in
            let same = (option.point.x >= 6.75) == right
            let point = same ? CGPoint(x:option.point.x-dx,y:option.point.y-dy) : option.point
            return Alternative(point:point,penalty:option.penalty*Float(0.70+0.3*isolation))
        }
        return MotionEvidence(trace:trace,point:inferred,offset:CGPoint(x:dx,y:dy),
                              right:right,reliability:support,
                              fingerWeight:typical*support*(0.65+0.35*isolation),knownKeys:prior,
                              alternatives:alternatives)
    }
}
