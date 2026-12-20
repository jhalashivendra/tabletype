import Foundation

/// Replay a moving index and thumb, measuring cursor displacement from the
/// target in screen points. No camera, event posting or recorded hand data.
@main struct TrackpadPrecisionTest {
    private static let size = CGSize(width:1280,height:720)

    // Coordinates are relative to the index knuckle in open index lengths.
    // The hand trembles slightly and recoils a little while closing.
    private static func hand(_ t: Double, length: Double, bend: Double, pinch: Double,
                             shift: Double, side: Double) -> [HandPoint] {
        let x = 640 + shift + sin(t*31)*0.65 + pinch*1.3
        let y = 400 + cos(t*23)*0.55 + pinch*1.5
        func joint(_ u: Double, _ v: Double, noise: Double = 0) -> CGPoint {
            CGPoint(x:(x + side*length*u + noise*sin(47*t))/size.width,
                    y:(y + length*v + noise*cos(37*t))/size.height)
        }
        let ix = -bend*pinch, iy = -1 + 1.3*bend*pinch
        let thumb = joint(-0.78,-0.50).blended(joint(-bend-0.04,-0.98+1.3*bend),pinch)
        var points = [
            HandPoint(hand:0,finger:0,tip:thumb,base:joint(-0.44,-0.03),confidence:0.94),
            HandPoint(hand:0,finger:1,tip:joint(ix,iy,noise:0.7),base:joint(0,0),confidence:0.95,
                      dip:joint(ix*0.67,-0.7+0.5*bend*pinch),pip:joint(ix*0.27,-0.43))
        ]
        for finger in 2...4 {
            let u = Double(finger-1)*0.24
            points.append(HandPoint(hand:0,finger:finger,tip:joint(u,-0.2),base:joint(u,0.02),confidence:0.9))
        }
        return points
    }

    private enum Trial { case click, drag, abort, adjust, approach, relaxed }
    private struct Trace {
        var cursor = CGPoint.zero
        var buttons = [TrackpadAction]()
        var pressError = 0.0, peak = 0.0, afterRelease = 0.0
    }

    private static func replay(_ trial: Trial, fps: Double, length: Double, bend: Double,
                               duration: Double, speed: Double) -> Trace {
        var motion = TrackpadMotion(), result = Trace()
        let opening = duration + (trial == .drag ? 0.96 : 0.105)
        let release = opening + duration
        func ease(_ fraction: Double) -> Double {
            let u = min(1,max(0,fraction))
            return u*u*(3-2*u)
        }
        for i in 0...Int((release+0.95)*fps) {
            let t = Double(i)/fps - 0.5
            let closure = ease(t/duration) - ease((t-opening)/duration)
            let pinch = trial == .relaxed ? 0.30*ease((t-0.1)/0.38)
                      : trial == .adjust ? 0 : trial == .abort ? 0.56*closure : closure
            let shift: Double
            switch trial {
            case .drag: shift = 35*ease((t-duration-0.48)/0.28)
            case .adjust: shift = 7*ease(t/0.35)
            case .approach: shift = 65*ease((t+0.39)/0.32)
            case .relaxed: shift = 72*ease(t/0.82)
            default: shift = 0
            }
            let points = hand(t,length:length,bend:bend,pinch:pinch,shift:shift,side:bend < 0.2 ? -1 : 1)
            let events = motion.update(points,time:t+1,size:size,mirror:false,invertY:false,speed:speed)
            for action in events {
                if case let .move(dx,dy) = action {
                    result.cursor.x += dx
                    result.cursor.y += dy
                    if result.buttons.last == .up { result.afterRelease += hypot(dx,dy) }
                } else {
                    result.buttons.append(action)
                    if action == .click || action == .down { result.pressError = result.cursor.distance(.zero) }
                }
            }
            if t < 0 { result.cursor = .zero }
            result.peak = max(result.peak,result.cursor.distance(.zero))
        }
        return result
    }

    static func main() {
        var errors = [Double](), peaks = [Double](), missed = 0, falsePresses = 0, failedDrags = 0
        for fps in [15.0,24,30,60] {
            for length in [74.0,134] {
                for bend in [0.10,0.27] {
                    for duration in [0.13,0.27] {
                        for speed in [0.6,1.0,1.8] {
                            let trace = replay(.click,fps:fps,length:length,bend:bend,duration:duration,speed:speed)
                            if trace.buttons == [.click] { errors.append(trace.pressError) } else { missed += 1 }
                            peaks.append(trace.peak)
                        }
                        let aborted = replay(.abort,fps:fps,length:length,bend:bend,duration:duration,speed:1)
                        if !aborted.buttons.isEmpty { falsePresses += 1 }
                        let drag = replay(.drag,fps:fps,length:length,bend:bend,duration:duration,speed:1)
                        if drag.buttons != [.down,.up] || drag.pressError > 6 || drag.cursor.x < 40 || drag.afterRelease > 6 {
                            failedDrags += 1
                        }
                    }
                }
            }
            for duration in [0.15,0.40,0.60,0.85] {
                let aimed = replay(.approach,fps:fps,length:108,bend:0.22,duration:duration,speed:1)
                precondition(aimed.buttons == [.click] && aimed.peak <= 6, "Click after moving at \(fps) fps")
            }
            let relaxed = replay(.relaxed,fps:fps,length:100,bend:0.20,duration:0.4,speed:1)
            precondition(relaxed.buttons.isEmpty && relaxed.cursor.x > 100, "Relaxed grip at \(fps) fps")
            let fine = replay(.adjust,fps:fps,length:100,bend:0.2,duration:0.2,speed:1)
            precondition(fine.buttons.isEmpty && fine.cursor.x > 2 && abs(fine.cursor.y) < 6, "Fine movement at \(fps) fps")
        }
        errors.sort()
        let hits = errors.filter { $0 <= 6 }.count
        let median = errors.isEmpty ? Double.nan : (errors[(errors.count-1)/2] + errors[errors.count/2])/2
        print(String(format:"12-point target: %d/%d hits, %d missing or extra clicks, median error %.2f pt, worst %.2f pt, max travel %.2f pt",
                     hits,peaks.count,missed,median,errors.last ?? 0,peaks.max() ?? 0))
        print("Unwanted presses on cancelled pinches: \(falsePresses). Failed drag checks: \(failedDrags).")
        precondition(hits == peaks.count && (peaks.max() ?? 0) <= 6 && falsePresses == 0 && failedDrags == 0)
    }
}
