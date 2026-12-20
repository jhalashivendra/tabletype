import Foundation

/// Synthetic trajectories only. No device access, key injection or recordings.
@main struct MotionTest {
    static func main() {
        let size = CGSize(width:1280, height:720)
        let plane = Plane.laptop
        let model = KeyModel()
        let pitch = plane.pitch(in:size)
        let f = Pad.all.first { $0.normal == "f" }!
        let j = Pad.all.first { $0.normal == "j" }!
        let cycle = [-0.36,-0.27,-0.055,0.0,-0.24,-0.36]

        func point(_ y: Double, hand: Int = 0, finger: Int = 1, at key: CGPoint? = nil,
                   x: Double = 0, palm: Double = 0, confidence: Double = 0.91) -> HandPoint {
            let p = plane.transform.screen(key ?? f.center)
            return HandPoint(hand:hand,finger:finger,
                tip:CGPoint(x:p.x+x*pitch/size.width,y:p.y+y*pitch/size.height),
                base:CGPoint(x:p.x+0.02,y:p.y-0.14+palm*pitch/size.height),confidence:confidence)
        }

        func run(_ frames: [[HandPoint]], fps:Double = 30,
                 sounds: [Double]? = nil, sensitivity:Double = 0.5) -> [Contact] {
            var motion = Motion()
            var timed = TimedMotion()
            var pending = sounds ?? []
            var results = [Contact]()
            // Finish the release window even for a very short test gesture.
            var sequence = frames
            if let sound = pending.last, let last = frames.last {
                while Double(sequence.count-1)/fps < sound + 0.13 { sequence.append(last) }
            }
            for (i,points) in sequence.enumerated() {
                let t = Double(i)/fps
                let hit: Contact?
                if sounds != nil {
                    while let first = pending.first, t >= first+0.065 {
                        timed.addImpact(pending.removeFirst())
                    }
                    hit = timed.update(points:points,time:t,size:size,plane:plane,
                                       model:model,sensitivity:sensitivity)
                } else {
                    hit = motion.update(points:points,time:t,size:size,plane:plane,
                                        model:model,method:.tap,sensitivity:sensitivity,delay:0.4)
                }
                if let hit { results.append(hit) }
            }
            return results
        }

        let rest = Array(repeating: [point(-0.36)], count: 9)
        let stroke = cycle.map { [point($0)] }
        for fps in [20.0, 30.0, 60.0] {
            let hits = run(stroke + rest + stroke, fps:fps)
            precondition(hits.map(\.key) == [f.id,f.id])
            precondition(hits.allSatisfy { $0.finger == 1 && $0.hand == 0 })
        }
        let flex = cycle.map { y in [point(y,finger:1),point(y,finger:2),point(y,finger:3)] }
        let restingPeers = cycle.map { y in
            [point(y,hand:1,finger:3,at:j.center), point(0.25*y,hand:1,finger:1),
             point(0.25*y,hand:1,finger:2), point(0.25*y,hand:1,finger:4)]
        }
        let hits = run(restingPeers)
        precondition(hits.count == 1 && hits[0].finger == 3 && hits[0].hand == 1 && hits[0].key == j.id)
        precondition(run(flex).isEmpty)
        precondition(run(cycle.map { [point($0,palm:$0)] }).isEmpty)
        precondition(run(cycle.map { [point(0,x:$0)] }).isEmpty)
        precondition(run(cycle.map { [point($0,confidence:0.2)] }).isEmpty)
        precondition(run(Array(stroke.prefix(4)) + Array(repeating:[],count:6) + rest).isEmpty)
        precondition(run(Array(stroke.prefix(4)) + [[],[]] + rest).isEmpty)
        precondition(run(Array(repeating:stroke.first!,count:3) + Array(repeating:stroke[3],count:8)).isEmpty)
        precondition(run((0..<120).map { [point(sin(Double($0))*0.025)] }, sensitivity:1).isEmpty)
        print("PASS     Deliberate and repeated taps, finger identity, palm translation, drift, jitter and occlusion")

        // Reach twice with one finger, passing through the raised resting pose
        // in between. The wrist and bent finger both reverse at that midpoint.
        let outbound = [0.0,0,0,0.20,0.56,0.92,1.20,1.42]
        let homeward = [1.16,1.0,0.8,0.56,0.20,0.0,0.0]
        let repeatReach = outbound + homeward + Array(outbound.dropFirst(3)) + homeward
        let rebound = repeatReach.map { y -> [HandPoint] in
            let palm = 0.48*y
            var index = point(y, palm:palm)
            index.dip = point(-0.30 + 0.72*y).tip
            index.pip = point(-0.65 + 0.58*y).tip
            return [index] + (2...4).map { point(palm, finger:$0, palm:palm) }
        }
        let doubleReach = run(rebound)
        precondition(doubleReach.count == 2 && doubleReach.allSatisfy { $0.key != f.id },
                     "A wrist return between two reaches produced a false tap")
        precondition(run(stroke + stroke).map(\.key) == [f.id,f.id])
        precondition(run(stroke + cycle.map { [point($0, at:j.center)] }).map(\.key) == [f.id,j.id])
        print("PASS     Wrist returns, quick repeats and successive intentional taps")

        let thumb = cycle.map { [point($0,finger:0,at:CGPoint(x:5.0,y:3.86))] }
        let spaces = run(thumb)
        precondition(spaces.count == 1 && spaces[0].key == Pad.space && spaces[0].finger == 0)
        precondition(run(cycle.map { [point($0,finger:0)] }).isEmpty)
        let quiet = cycle.map { [point($0*0.4)] }
        precondition(run(quiet).isEmpty)
        let sounds = [0.10,0.106]
        precondition(run(quiet + rest,sounds:sounds).map(\.key) == [f.id])
        precondition(run(stroke + rest,sounds:[]).isEmpty)
        precondition(run(rest,sounds:sounds).isEmpty)
        let movingPalm = cycle.map { [point($0,palm:$0)] } + [[point(-0.36,palm:-0.36)]]
        precondition(run(movingPalm,sounds:sounds).isEmpty)
        print("PASS     Thumb space, gentle assisted taps, sound debounce and silence")

        // An overhead view can show a reversal along the desk, with no
        // downward component in the image. Simulate a short pause against
        // the desk and a finger curling independently from its knuckle.
        let pause = [0.45,0.27,0.0,0.0,0.24,0.45,0.45]
        let space = Pad.all[Pad.space].center
        for direction in [-1.0,1.0] {
            // The thumb nearly stays put while the hand rocks over it.
            let pivot = pause.map { amount -> [HandPoint] in
                let v = direction*amount
                let thumb = point(0.14*v,finger:0,at:space,palm:0.34*v)
                return [thumb] + (1...4).map { point(0.14*v,finger:$0,palm:v) }
            }
            for result in [run(pivot),run(pivot,sounds:sounds)] {
                precondition(result.count == 1 && result[0].key == Pad.space && result[0].finger == 0)
            }
        }
        // Moving the entire hand through Space must not insert a word break.
        let sliding = pause.map { v in
            (0...4).map { i -> HandPoint in
                let p = point(v,finger:i,at:i == 0 ? space : f.center,x:v,palm:v)
                return HandPoint(hand:p.hand,finger:i,tip:p.tip,
                                 base:CGPoint(x:p.base.x+v*pitch/size.width,y:p.base.y),
                                 confidence:p.confidence)
            }
        }
        precondition(run(sliding).isEmpty && run(sliding,sounds:sounds).isEmpty)
        let overSpace = pause.map { v in [point(-v,finger:1,at:space)] }
        precondition(run(overSpace).map(\.key) == [Pad.space])
        print("PASS     Thumb pivot, whole-hand slide rejection and deliberate index Space")
        func reach(_ x: Double, _ y: Double, finger: Int = 2) -> HandPoint {
            var p = point(y,hand:1,finger:finger,at:j.center,x:x)
            p.dip = point(-0.25+0.35*y,at:j.center,x:0.35*x).tip
            p.pip = point(-0.70+0.12*y,at:j.center,x:0.12*x).tip
            return p
        }
        for direction in [(-1.0,0.0),(1.0,0.0),(0.0,1.0),(0.0,-1.0)] {
            let path = pause.map { amount in
                [reach(direction.0*amount,direction.1*amount), point(0,finger:3),
                 point(0,hand:1,finger:1),point(0,hand:1,finger:3),point(0,hand:1,finger:4)]
            }
            let audible = run(path,sounds:sounds)
            precondition(audible.count == 1 && audible[0].key == j.id && audible[0].finger == 2)
            let visible = run(path)
            precondition(visible.count == 1 && visible[0].key == j.id && visible[0].finger == 2)
        }
        let common = pause.map { v in [reach(v,0),reach(v,0,finger:3),reach(v,0,finger:4)] }
        precondition(run(common).isEmpty && run(common,sounds:sounds).isEmpty)
        let sweep = (0...6).map { [reach(0.18*Double($0-3),0)] }
        precondition(run(sweep).isEmpty && run(sweep,sounds:sounds).isEmpty)
        let vertical = (0...6).map { [reach(0,0.14*Double($0-3))] }
        precondition(run(vertical).isEmpty && run(vertical,sounds:sounds).isEmpty)
        let competing = pause.map { [reach(0,-$0), point(-0.65*$0)] }
        let selected = run(competing,sounds:sounds)
        precondition(selected.count == 1 && selected[0].key == j.id)
        precondition(selected[0].alternatives.contains {
            $0.penalty > 0 && model.classify($0.point) == f.id
        })
        print("PASS     Overhead reaches, changes of direction, joint movement and competing fingers")

        // The same visible contacts must survive clocks leading or lagging
        // one another. Alternate hands and add slight jitter to the onsets.
        var taps = [[HandPoint]]()
        var onsets = [Double]()
        for i in 0..<6 {
            onsets.append((Double(taps.count)+6)/30 + (i%2 == 0 ? -0.003 : 0.003))
            let path = [0.45,0.45,0.45] + pause + [0.45,0.45]
            for x in path {
                taps.append([point(0,x:i%2 == 0 ? x : 0.45),reach(i%2 == 0 ? 0.45 : x,0)])
            }
        }
        for lag in [-0.060,0,0.060] {
            let hits = run(taps,sounds:onsets.map { $0+lag })
            precondition(hits.map(\.key) == [f.id,j.id,f.id,j.id,f.id,j.id])
            precondition(hits.map(\.finger) == [1,2,1,2,1,2])
        }
        print("PASS     Assisted taps with leading and lagging audio, jitter and alternating hands")

        // Camera calibration moves one key between impact and release.
        let moved = Plane(corners:plane.corners.map { CGPoint(x:$0.x+pitch/size.width,y:$0.y) })
        var delayed = TimedMotion()
        var moving = Motion()
        let trajectory = stroke + rest
        var heard = [Int](), seen = [Int]()
        for (i,points) in trajectory.enumerated() {
            let board = i > 3 ? moved : plane
            let time = Double(i)/30
            if i == 6 { delayed.addImpact(0.1) }
            if let hit = delayed.update(points:points,time:time,size:size,plane:board,model:model,sensitivity:0.5) {
                heard.append(hit.key)
            }
            if let hit = moving.update(points:points,time:time,size:size,plane:board,
                                       model:model,method:.tap,sensitivity:0.5,delay:0.4) {
                seen.append(hit.key)
            }
        }
        precondition(seen == [f.id] && heard == [f.id])
        print("PASS     Contact uses the layout at impact when release or sound arrives later")

        var hold = Motion()
        let held = (0..<36).compactMap { i -> Contact? in
            hold.update(points:[point(0,hand:1,at:j.center)],time:Double(i)/30,
                        size:size,plane:plane,model:model,method:.hold,sensitivity:0.5,delay:0.4)
        }
        precondition(held.count == 1 && held[0].key == j.id && held[0].hand == 1 && held[0].finger == 1)
        print("PASS     Hold fires once and preserves hand identity")
    }
}
