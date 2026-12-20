import Foundation

enum TrackpadAction: Equatable {
    case move(Double, Double), scroll(Double, Double), click, down, up
}

/// Measure palm translation from corresponding knuckles. Fingertips can move
/// by dozens of pixels while making a pinch in a completely stationary hand.
private struct PalmMotion {
    private var origins = [Int:CGPoint]()
    private var previous = CGPoint.zero

    mutating func position(_ joints: [Int:CGPoint]) -> CGPoint {
        func median(_ values: [CGFloat]) -> CGFloat {
            let ordered = values.sorted()
            guard !ordered.isEmpty else { return 0 }
            return (ordered[(ordered.count-1)/2]+ordered[ordered.count/2])/2
        }
        let offsets: [CGPoint] = joints.compactMap { id, point in
            guard let first = origins[id] else { return nil }
            return CGPoint(x:point.x-first.x,y:point.y-first.y)
        }
        if !offsets.isEmpty {
            previous = CGPoint(x:median(offsets.map(\.x)),y:median(offsets.map(\.y)))
        }
        // A newly visible finger contributes only from the next frame. Including
        // its absolute position in a centroid would jump the cursor sideways.
        origins = origins.filter { joints[$0.key] != nil }
        for (id,point) in joints where origins[id] == nil {
            origins[id] = CGPoint(x:point.x-previous.x,y:point.y-previous.y)
        }
        return previous
    }
}

/// All distances are measured in image heights, so a pinch has the same
/// threshold in both axes and motion is independent of camera resolution.
struct TrackpadMotion {
    enum Gesture { case waiting, ready, pointing, closing, pinching, dragReady, dragging, scrolling, paused }
    private(set) var gesture: Gesture = .waiting
    private var id: Int?
    private var lastTime = -Double.infinity
    private var base: CGPoint?
    private var lastTip: CGPoint?
    private var scale = 0.0
    private var pinchSince: Double?
    private var confirmedPinch = false
    private var closestGap = Double.infinity
    private var lastClosing = 0.0
    private var armed = false
    private var openDistance = 0.0
    private var settleUntil = -Double.infinity
    private var palm = PalmMotion()
    private var filter: CGPoint?
    private var anchor: CGPoint?
    private var remainder = CGPoint.zero
    private var began = 0.0
    private var lastMove = 0.0
    var steady: Bool {
        gesture == .pointing && armed && lastTime-lastMove >= 0.12 && lastTime >= settleUntil
    }

    mutating func reset() -> [TrackpadAction] {
        let release = gesture == .dragging
        self = TrackpadMotion()
        return release ? [.up] : []
    }

    private mutating func begin(_ next: Gesture, at time: Double) {
        if gesture == next { return }
        gesture = next
        began = time
        lastMove = time
        palm = PalmMotion()
        filter = nil
        anchor = nil
        remainder = .zero
        if next == .pointing { openDistance = 0 }
    }

    mutating func update(_ points: [HandPoint], time: Double, size: CGSize,
                         mirror: Bool, invertY: Bool, speed: Double) -> [TrackpadAction] {
        guard time.isFinite, size.width > 0, size.height > 0 else { return reset() }
        let valid = points.filter {
            $0.confidence >= 0.45 && (0...1).contains($0.tip.x) && (0...1).contains($0.tip.y)
                && (0...1).contains($0.base.x) && (0...1).contains($0.base.y)
        }
        guard let index = valid.first(where: { $0.finger == 1 }),
              valid.allSatisfy({ $0.hand == index.hand }),
              let thumb = valid.first(where: { $0.finger == 0 }) else { return reset() }

        let aspect = size.width / size.height
        func position(_ p: CGPoint) -> CGPoint {
            CGPoint(x:(mirror ? 1-p.x : p.x)*aspect, y:invertY ? 1-p.y : p.y)
        }
        let tip = position(index.tip), knuckle = position(index.base)
        let dt = time - lastTime
        if let id, id != index.hand || dt <= 0 || dt > 0.24 ||
            (base?.distance(knuckle) ?? 0) > 0.17 { return reset() }
        let tipJump = (lastTip?.distance(tip) ?? 0) > 0.18
        lastTime = time
        id = index.hand
        base = knuckle
        lastTip = tip

        let length = tip.distance(knuckle)
        let span = valid.first(where: { $0.finger == 4 }).map { knuckle.distance(position($0.base)) } ?? 0
        let observed = max(length, span)
        guard max(observed,scale) >= 0.055 else { return reset() }
        // Keep the hand scale fixed from the start of closing through release.
        if pinchSince == nil && gesture != .closing {
            scale = max(observed, scale * exp(-min(dt,0.1)*0.7))
        }
        let distance = tip.distance(position(thumb.tip))
        let gap = distance / scale
        // When Vision supplies the PIP as a fallback, only the outer part of
        // the index is visible. Keep tracking the remaining palm landmarks.
        let extended = length > scale * (index.pip == index.base ? 0.42 : 0.61)
        func raised(_ finger: Int) -> Bool {
            guard let p = valid.first(where: { $0.finger == finger }) else { return false }
            let v = position(p.tip), b = position(p.base)
            let dot = (v.x-b.x)*(tip.x-knuckle.x) + (v.y-b.y)*(tip.y-knuckle.y)
            return dot > length * scale * 0.66
        }
        var joints = [Int:CGPoint]()
        for p in valid where p.finger > 0 {
            // Vision can fall back to the next finger joint when the actual
            // knuckle is occluded. A bending joint is a poor palm reference.
            if p.pip != p.base { joints[p.finger] = position(p.base) }
        }

        if let start = pinchSince {
            if length < scale*0.28 { return reset() }
            if gap >= 0.43 {
                let click = gesture != .dragging && confirmedPinch && time-start >= 0.055
                let actions = reset()
                // Opening is still part of the click. Discard palm recoil and
                // start the next movement from where the hand finishes opening.
                settleUntil = time + 0.16
                return click ? [.click] : actions
            }
            // At low frame rates a single bad landmark can last longer
            // than the click threshold. Require a second closed sample.
            if gap < 0.32 { confirmedPinch = true }
            closestGap = min(closestGap,gap)
            // A slow click may stay closed for longer than the drag delay.
            // Send mouse-down only when the closed hand deliberately travels.
            if gesture == .pinching && time-start >= 0.35 {
                guard confirmedPinch else { return reset() }
                begin(.dragReady,at:time)
            }
            guard gesture == .dragReady || gesture == .dragging else { return [] }
            if gap > min(0.32,closestGap+0.14) {
                // Ignore opening recoil, including a partial release.
                palm = PalmMotion()
                filter = nil
                anchor = nil
                return []
            }
            let pos = palm.position(joints)
            if gesture == .dragging { return travel(pos,dt:dt,speed:speed) }
            guard pos.distance(.zero) > 0.008 else { return [] }
            guard pos.distance(.zero) < 0.17 else { return reset() }
            gesture = .dragging
            anchor = .zero
            filter = .zero
            return [.down] + travel(pos,dt:dt,speed:speed)
        }

        if gap < 0.25 && armed && length >= scale*0.36 {
            pinchSince = time
            closestGap = gap
            begin(.pinching,at:time)
            return []
        }
        // Compare with the user's open pose, not just the final contact gap.
        // Freeze before applying this frame's movement, even for a slow pinch.
        // The thumb naturally relaxes as the hand moves across the camera.
        // Adapt quickly in motion, slowly when the pointer has settled.
        if gesture == .pointing { openDistance -= scale*dt*(steady ? 0.12 : 1.15) }
        let contraction = openDistance - distance
        if gesture == .closing {
            if time-began > 1.0 { armed = false }
            if gap < closestGap-0.035 {
                closestGap = gap
                lastClosing = time
            }
            // A relaxed thumb can settle into a different open pose. Don't
            // require the user to return to the old span to resume steering.
            if gap < 0.53 || (time-lastClosing < 0.16 && contraction > max(0.004,scale*0.035)) { return [] }
        } else if armed && (gap < 0.53 || contraction > max(0.008,scale*0.09)) {
            closestGap = gap
            lastClosing = time
            begin(.closing,at:time)
            return []
        }
        if gap < 0.53 {
            begin(.ready,at:time)
            return []
        }
        guard extended, !raised(3), !raised(4) else {
            armed = false
            begin(.paused,at:time)
            return []
        }
        if tipJump && gesture == .pointing { return reset() }
        let scroll = raised(2)
        begin(scroll ? .scrolling : .pointing,at:time)
        armed = !scroll && time-began >= 0.10
        let pos: CGPoint
        if scroll, let middle = valid.first(where:{ $0.finger == 2 }) {
            pos = tip.blended(position(middle.tip),0.5)
        } else {
            openDistance = max(distance,openDistance)
            pos = palm.position(joints)
        }
        // Re-anchor when changing pose, without replaying suppressed motion.
        if time-began < 0.075 || time < settleUntil {
            anchor = pos
            filter = pos
            return []
        }
        return travel(pos,dt:dt,speed:speed)
    }

    private mutating func travel(_ point: CGPoint, dt: Double, speed: Double) -> [TrackpadAction] {
        guard let last = filter, let origin = anchor else {
            filter = point
            anchor = point
            return []
        }
        if last.distance(point) > 0.18 { return reset() }
        let scroll = gesture == .scrolling
        // Limit smoothing lag as the hand arrives at a target, then reject
        // more jitter while the hand is at rest.
        let smoothing = scroll ? 0.048 : (steady ? 0.032 : 0.013)
        let alpha = 1 - exp(-dt / smoothing)
        let smoothed = last.blended(point,alpha)
        filter = smoothed
        let distance = origin.distance(smoothed)
        let jitter = scroll ? 0.005 : 0.003
        // Break out of a stationary hold with a deliberate hand movement.
        // Measure total displacement so a slow fine adjustment still works.
        guard distance > (steady ? 0.0055 : jitter) else { return [] }
        let new = origin.blended(smoothed,1-jitter/distance)
        anchor = new
        // Low gain near small targets, full reach for quick hand sweeps.
        let velocity = smoothed.distance(last)/dt
        let precision = min(1,0.25 + max(0,velocity-0.06)*2.5)
        let gain = min(2,max(0.4,speed)) * (scroll ? 1550 : 3150*precision)
        let dx = (new.x-origin.x)*gain, dy = (new.y-origin.y)*gain
        if scroll { return [.scroll(dx,dy)] }
        // Retain fractional steps so a slow correction can move a single point.
        let x = dx+remainder.x, y = dy+remainder.y
        remainder = CGPoint(x:x-x.rounded(),y:y-y.rounded())
        guard x.rounded() != 0 || y.rounded() != 0 else { return [] }
        lastMove = lastTime
        return [.move(x.rounded(),y.rounded())]
    }
}
