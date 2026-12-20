import Foundation
import CoreGraphics

// Chosen before looking up vocabulary or scoring either implementation.
// These are synthetic observations after hand tracking. A displayed prediction
// never changes the next movement, and the only input to receive is a frame.
private let light = CommandLine.arguments.contains("--light")
private let sentences = light ? [
    "can we stop here", "watch the bright moon", "time to make dinner",
    "open my new file", "turn off the lights", "get some more tea",
    "they arrived very early", "write down your ideas"
] : [
    "meet outside after lunch", "send another quick email",
    "water the garden today", "check my shopping list",
    "coffee sounds good now", "bring fresh fruit along",
    "close both bedroom windows", "take your dog walking"
]

private enum Trial: String, CaseIterable {
    case clean, drift, variableReach, digits, quiet, slide
    var negative: Bool { self == .quiet || self == .slide }
}

private struct Random {
    var state: UInt64
    mutating func unit() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 12) / 4503599627370496.0
    }
    mutating func signed() -> Double { 2*unit()-1 }
    mutating func noise() -> Double { signed()+signed()+signed() }
}

// Both hands are observed continuously. Each reach has two components, a
// translation of that palm and flexion of the finger relative to the palm.
// The fingertip also moves down toward the table followed by a release.
private struct Stroke {
    let slot: Int   // five fingers per hand, thumb first
    let peak: Double
    let dx, dy, palmFraction, duration, height: Double
}

private struct Clip {
    static let plane = Plane(corners:[CGPoint(x:0.089,y:0.86),CGPoint(x:0.914,y:0.89),
                                      CGPoint(x:0.842,y:0.58),CGPoint(x:0.153,y:0.55)])
    static let screen = plane.transform
    static let pitch = plane.pitch(in:CGSize(width:1280,height:720))
    static let columns = ["", "rfvtgb45", "edc3", "wsx2", "qaz1", "",
                          "yhnujm67", "ik8", "ol9", "p0"]
    static let rests = [6.10,5.25,4.25,3.25,2.25,7.45,8.25,9.25,10.25,11.25]
    static let rows = [4.43,2.50,2.37,2.46,2.64]
    private let strokes: [Stroke]
    private let trial: Trial
    private let phase, direction: Double
    private var noise: Random
    let frameCount: Int

    init(_ trial: Trial, text: String, seed: UInt64) {
        self.trial = trial
        // Independent streams keep timing and movement paired between trials.
        var rng = Random(state:seed)
        noise = Random(state:seed ^ 0xC03BD99)
        phase = 2 * .pi * rng.unit()
        direction = seed.isMultiple(of:2) ? 1 : -1
        let variable = trial == .variableReach
        let scale = (0..<10).map { _ in 1 + 0.23*rng.signed() }
        var list = [Stroke]()
        var t = 1.25 + rng.unit()*0.18
        for letter in text {
            let pad = Pad.all.first { $0.normal == String(letter) }!
            let slot = letter == " " ? (rng.unit() < 0.5 ? 0 : 5)
                                      : Self.columns.firstIndex { $0.contains(letter) }!
            let x = letter == " " ? Self.rests[slot] + 0.18*rng.signed() : pad.center.x
            let ratio = variable ? scale[slot] : 1
            let error = variable ? 0.28 : 0.05
            let dx = (x-Self.rests[slot])*ratio + error*rng.noise()
            let dy = (pad.center.y-Self.rows[slot%5])*ratio + error*rng.noise()
            let palm = (trial == .digits ? 0.48 : 0.26) + (variable ? 0.21 : 0.07)*rng.signed()
            list.append(Stroke(slot:slot, peak:t, dx:dx, dy:dy, palmFraction:palm,
                               duration:0.205+0.02*rng.signed(), height:light ? 0.22+0.05*rng.signed() : 0.37+0.07*rng.signed()))
            t += 0.285 + 0.115*rng.unit() + (letter == " " ? 0.065 : 0)
        }
        strokes = list
        frameCount = Int(ceil(30 * (trial.negative ? 8.0 : t+0.40)))
    }

    private func ease(_ x: Double) -> Double {
        let u = max(0, min(1,x))
        return u*u*(3-2*u)
    }

    mutating func points(at time: Double) -> [HandPoint] {
        // Drift builds after the hands have been resting in view. Slide is a
        // no-contact control. Its displacement exceeds that of most keystrokes.
        let amount: Double = trial == .slide ? 1.34 : (trial == .drift ? 0.78 : 0.045)
        let ramp = ease((time-0.75)/0.9)
        let commonX = ramp*amount*direction*(0.74 + 0.32*sin(2.06*time+phase))
        let commonY = ramp*amount*0.74*cos(1.76*time+phase)
        let varied = trial == .variableReach
        let active = strokes.filter { abs(time-$0.peak) < $0.duration }
        var result = [HandPoint]()
        for side in 0...1 {
            let bias = phase + Double(side)*1.9
            let sway = varied ? 0.23 : 0.025
            var hx = commonX + sway*sin(2.5*time+bias)
            var hy = commonY + sway*cos(1.9*time+bias)
            for s in active where s.slot/5 == side {
                let reach = ease((s.duration-abs(time-s.peak))/(s.duration-0.052))
                hx += s.palmFraction*s.dx*reach
                hy += s.palmFraction*s.dy*reach
            }
            for finger in 0...4 {
                let slot = side*5+finger
                var x = Self.rests[slot]+hx, y = Self.rows[finger]+hy
                var lift = 0.33
                for s in active where s.slot/5 == side {
                    let dt = abs(time-s.peak)
                    let reach = ease((s.duration-dt)/(s.duration-0.052))
                    let press = ease((0.105-dt)/0.091)
                    if s.slot == slot {
                        x += (1-s.palmFraction)*s.dx*reach
                        y += (1-s.palmFraction)*s.dy*reach
                        lift += (s.height-0.33)*reach - s.height*press
                    } else if abs(s.slot-slot) == 1 {
                        lift -= 0.045*press
                    }
                }
                // The front camera is mirrored by Controller. Project knuckles
                // and bent joints separately so the entire hand moves smoothly.
                func project(_ u: Double, _ v: Double, _ h: Double) -> CGPoint {
                    let p = Self.screen.screen(CGPoint(x:u,y:v))
                    return CGPoint(x:1-p.x,y:p.y-h*Self.pitch/720)
                }
                let baseX = Self.rests[slot]+hx + (side == 0 ? -1.0 : 1.0)*(finger == 0 ? 0.88 : 0.05)
                let baseY = (finger == 0 ? 5.24 : 5.50-0.10*Double(finger))+hy
                let base = project(baseX,baseY,0.49)
                let tip = project(x,y,lift)
                let arc = finger == 0 ? 0.04 : 0.25
                func joint(_ t: Double) -> CGPoint {
                    let p = base.blended(tip,t)
                    return CGPoint(x:p.x, y:p.y-arc*sin(t * .pi)*Self.pitch/720)
                }
                let pip = joint(0.43), dip = joint(0.76)
                let jitter = varied ? 0.04 : 0.008
                let ex = noise.noise(), ey = noise.noise()
                let measured = CGPoint(x:tip.x+ex*jitter*Self.pitch/1280,
                                       y:tip.y+ey*jitter*Self.pitch/720)
                let palm = CGPoint(x:base.x+noise.noise()*0.0005, y:base.y+noise.noise()*0.001)
                result.append(HandPoint(hand:1-side, finger:finger, tip:measured, base:palm,
                                        confidence:0.91+0.07*noise.signed(), dip:dip, pip:pip))
            }
        }
        return result
    }
}

private func edits<T: Equatable>(_ expected: [T], _ actual: [T]) -> Int {
    var d = Array(0...actual.count)
    for (i,a) in expected.enumerated() {
        let old = d
        d[0] = i+1
        for (j,b) in actual.enumerated() {
            d[j+1] = min(old[j+1]+1,d[j]+1,old[j]+(a == b ? 0 : 1))
        }
    }
    return d[actual.count]
}

@main struct IntentReplayTest {
    static func main() {
        let folder = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Resources")
        let language = Language(folder:folder)
        precondition(!language.words.isEmpty)
        let image = CGContext(data:nil, width:1280, height:720, bitsPerComponent:8, bytesPerRow:0,
                              space:CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let seeds: [UInt64] = light ? [0x7217,0x1619,0x6716] : [0x1B31,0x6734,0x936A]
        let trace = CommandLine.arguments.contains("--trace")
        var times = [Double]()
        print("Synthetic camera landmarks, 30 fps, two hands, three seeds, fixed pose, prediction on")
        if light { print("Shallow tap trial with independent sentences and random seeds") }
        for trial in Trial.allCases {
            let texts = trial.negative ? [""] : (trial == .digits ? ["1234567890"] : sentences.map { $0+" " })
            var chars = 0, raw = 0, errors = 0, wordCount = 0, wordErrors = 0
            var received = 0, frames = 0, exact = 0
            for seed in seeds {
                for (i,text) in texts.enumerated() {
                    let c = Controller(test:true,language:language,check:{ fatalError("Live field check") },
                                       output:{ _ in fatalError("Live output") })
                    c.running = true
                    c.useTestLayout(Clip.plane)
                    precondition(c.predictive && c.mirror && !c.live && !c.sound)
                    var keys = ""
                    c.onContact = { e,_ in keys += Pad.all[e.key].normal }
                    var clip = Clip(trial,text:text,seed:seed+UInt64(359*i))
                    for j in 0..<clip.frameCount {
                        let t = Double(j)/30
                        let sample = HandFrame(image:image,points:clip.points(at:t),timestamp:t)
                        let start = ProcessInfo.processInfo.systemUptime
                        c.receive(sample)
                        times.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                        precondition(c.plane == Clip.plane && c.layoutLocked)
                    }
                    let output = c.practice + c.candidate
                    if trace { print("  \(text.debugDescription) -> \(keys.debugDescription) -> \(output.debugDescription)") }
                    let words = text.split(separator:" ")
                    frames += clip.frameCount
                    received += c.contacts
                    chars += text.count
                    raw += edits(Array(text),Array(keys))
                    errors += edits(Array(text),Array(output))
                    wordCount += words.count
                    wordErrors += edits(words,output.split(separator:" "))
                    if output == text { exact += 1 }
                    c.stop()
                }
            }
            if trial.negative {
                print("\(trial.rawValue) | \(received) unintended contacts in \(frames) frames")
            } else {
                print("\(trial.rawValue) | \(received) contacts for \(chars) intended, \(raw) raw edits, \(errors) final character edits, \(wordErrors)/\(wordCount) word edits, \(exact)/\(texts.count*seeds.count) exact clips")
            }
        }
        times.sort()
        print(String(format:"Controller.receive for %d frames, %.3f ms median, %.3f ms p95, %.3f ms p99",
                     times.count, times[times.count/2], times[times.count*95/100], times[times.count*99/100]))
    }
}
