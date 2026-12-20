import Foundation

/// An impact supplies a possible contact time. A moving finger must still
/// identify a key. The detector never stores audio.
struct TimedMotion {
    private var history = TapHistory()
    private var impulses: [Double] = []
    private var previous = -Double.infinity
    private var frames: [Double] = []
    private var offsets: [Double] = []

    mutating func addImpact(_ time: Double) {
        if time.isFinite, time > previous + 0.084 && time > (impulses.last ?? -Double.infinity) + 0.084 {
            impulses.append(time)
            if impulses.count > 6 { impulses.removeFirst() }
        }
    }

    mutating func update(points: [HandPoint], time: Double, size: CGSize, plane: Plane,
                         model: KeyModel, sensitivity: Double, free: Bool = false) -> Contact? {
        guard time.isFinite else { self = TimedMotion(); return nil }
        if let last = frames.last, time <= last || time - last > 0.5 {
            frames.removeAll()
            offsets.removeAll()
            previous = -Double.infinity
        }
        frames.removeAll { time - $0 > 0.5 }
        frames.append(time)
        history.record(points,at:time,plane:plane)
        impulses.removeAll { $0 < time - 0.32 || $0 > time + 0.5 }
        // Allow up to two frames of audio lead plus a visible release.
        guard let t = impulses.first, time >= t + 0.130 else { return nil }
        impulses.removeFirst()
        guard !points.isEmpty else { return nil }

        // Audio and video may have different capture or presentation delays.
        // Sample the motion score on the actual exposure times. Only the final
        // decision advances the detector's refractory period.
        var strongest = 0.0, offset = 0.0
        for at in frames where abs(at - t) <= 0.075 {
            var probe = history
            if let event = probe.detect(at:time,impact:at,size:size,plane:plane,model:model,
                                        sensitivity:sensitivity,free:free), event.strength > strongest {
                strongest = event.strength
                offset = at - t
            }
        }
        // Learn from distinct stops, avoiding drift from weak movements.
        // A rolling median resists neighboring taps and individual bad frames.
        if strongest >= 0.25 {
            offsets.append(offset)
            if offsets.count > 11 { offsets.removeFirst() }
        }
        let sorted = offsets.sorted()
        let count = sorted.count
        let delay = count == 0 ? 0 : (sorted[(count-1)/2] + sorted[count/2])/2
        let hit = history.detect(at:time,impact:t+delay,size:size,plane:plane,model:model,sensitivity:sensitivity,free:free)
        if hit != nil { previous = t }
        return hit
    }
}
