import Foundation

/// Synthetic landmarks at 25 fps. No capture session or system events.
@main struct TrackpadMotionTest {
    private struct Frames {
        var motion = TrackpadMotion()
        var mirror = false, invertY = false
        var time = 0.0

        mutating func feed(_ points: [HandPoint], _ count: Int = 1, step: Double = 0.04,
                           size: CGSize = CGSize(width:1280,height:720)) -> [TrackpadAction] {
            var actions = [TrackpadAction]()
            for _ in 0..<count {
                time += step
                actions += motion.update(points,time:time,size:size,mirror:mirror,invertY:invertY,speed:1)
            }
            return actions
        }
    }

    static func main() {
        func hand(_ x: Double = 0, _ y: Double = 0, fingers: Int = 1, gap: Double = 0.08,
                  id: Int = 0, confidence: Double = 0.95, reach: Double = 0) -> [HandPoint] {
            (0...4).map { i in
                let base = CGPoint(x:0.4+x+Double(i-1)*0.025,y:0.6+y)
                let tip = i == 0 ? CGPoint(x:0.4+x-gap,y:0.44+y) :
                    CGPoint(x:base.x+(i == 1 ? reach : 0),y:base.y-(i <= fingers ? 0.16 : 0.02))
                return HandPoint(hand:id,finger:i,tip:tip,base:base,confidence:confidence)
            }
        }
        let point = hand(), pinch = hand(gap:0.01)
        for mirror in [false,true] {
            for invert in [false,true] {
                var pad = Frames(mirror:mirror,invertY:invert)
                precondition(pad.feed(point,5).isEmpty)
                for i in 0..<40 {
                    let jitter = i.isMultiple(of:2) ? 0.001 : -0.001
                    precondition(pad.feed(hand(jitter,jitter)).isEmpty)
                }
                let actions = pad.feed(hand(0.03,0.02))
                guard actions.count == 1, case let .move(x,y) = actions[0] else { fatalError("Missing move") }
                precondition((mirror ? -x : x) > 0 && (invert ? -y : y) > 0)
            }
        }

        var armed = Frames()
        precondition(armed.feed(point,5).isEmpty && armed.motion.gesture == .pointing)
        var pad = armed
        precondition(pad.feed(pinch,step:0.08).isEmpty && pad.feed(point,step:0.08).isEmpty)
        pad = armed
        for fingers in [0,4] {
            precondition(pad.feed(hand(0.04,fingers:fingers),5).isEmpty && pad.motion.gesture == .paused)
            precondition(pad.feed(point,5).isEmpty)
        }
        precondition(pad.feed(hand(fingers:2),5).isEmpty && pad.motion.gesture == .scrolling)
        let scroll = pad.feed(hand(0,0.05,fingers:2))
        guard scroll.count == 1, case let .scroll(x,y) = scroll[0] else { fatalError("Missing scroll") }
        precondition(abs(x) < 0.001 && y > 0)
        precondition(pad.feed(point,5).isEmpty && pad.motion.gesture == .pointing)

        pad = Frames()
        precondition(pad.feed(pinch,15).isEmpty && pad.feed(point,5).isEmpty) // Starts closed
        precondition(pad.feed(pinch).isEmpty && pad.feed(point,5).isEmpty)   // Too brief
        precondition(pad.feed(hand(0.02,gap:0.035)).isEmpty) // Freeze while closing
        precondition(pad.feed(pinch,3).isEmpty && pad.feed(point,5) == [.click])
        precondition(pad.feed(pinch,3).isEmpty && pad.feed([]).isEmpty && pad.feed(point,5).isEmpty)

        // Holding without translating the palm must remain a single click.
        var held = armed
        precondition(held.motion.steady && held.feed(pinch,15).isEmpty && held.motion.gesture == .dragReady)
        precondition(held.feed(hand(0.002,gap:0.01),3).isEmpty)
        var drag = held
        precondition(held.feed(point,5) == [.click])
        let movement = drag.feed(hand(0.02,gap:0.01))
        guard movement.count == 2, movement[0] == .down, case let .move(dx,_) = movement[1],
              dx > 0, drag.motion.gesture == .dragging else { fatalError("Missing drag") }
        pad = drag
        precondition(pad.feed(point,5) == [.up] && pad.motion.reset().isEmpty)
        pad = drag
        precondition(pad.motion.reset() == [.up] && pad.motion.reset().isEmpty)

        for bad in [[],point + hand(id:1),hand(id:1),Array(point.dropFirst()),hand(confidence:0.1),
                    hand(.nan),hand(0.9),hand(0.2)] {
            pad = drag
            precondition(pad.feed(bad) == [.up] && pad.motion.gesture == .waiting)
            precondition(pad.feed(pinch,15).isEmpty && pad.feed(point,5).isEmpty)
        }
        for step in [0,-0.04,0.5,Double.nan] {
            pad = drag
            precondition(pad.feed(pinch,step:step) == [.up])
        }
        precondition(drag.feed(pinch,size:.zero) == [.up])

        // No cursor catch-up on release, despite the palm shifting during a click.
        pad = armed
        precondition(pad.feed(hand(0.006,gap:0.067)).isEmpty && pad.motion.gesture == .closing)
        precondition(pad.feed(hand(0.012,gap:0.01),4).isEmpty)
        precondition(pad.feed(hand(0.014,gap:0.055)) == [.click])
        precondition(pad.feed(hand(0.008)).isEmpty && pad.feed(point,10).isEmpty)
        precondition(!pad.feed(hand(-0.02)).isEmpty)

        // One displaced index knuckle must not override three steady ones.
        pad = armed
        var noisy = point
        noisy[1] = hand(0.018)[1]
        precondition(pad.feed(noisy,5).isEmpty && pad.motion.steady)

        // A changing set of visible joints must not introduce a reverse jump.
        let few = Array(point.prefix(2))
        let shifted = hand(0.05)
        pad = Frames()
        precondition(pad.feed(few,6).isEmpty)
        precondition(!pad.feed(Array(shifted.prefix(2)),12).isEmpty)
        let fallback = CGPoint(x:shifted[1].base.x,y:0.54)
        var occluded = shifted
        occluded[1] = HandPoint(hand:0,finger:1,tip:shifted[1].tip,base:fallback,confidence:1,pip:fallback)
        precondition(pad.feed(occluded,5).isEmpty)
        precondition(pad.feed(Array(occluded.prefix(2)),3).isEmpty)
        precondition(pad.feed(shifted,5).isEmpty)
        precondition(!pad.feed(hand(0.065)).isEmpty)

        precondition(armed.feed(hand(reach:0.13)).isEmpty && armed.motion.gesture == .waiting)
        print("PASS     Trackpad motion, orientation, jitter, pause, scroll, click, drag and tracking loss")
    }
}
