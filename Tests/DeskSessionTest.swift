import Foundation
import CoreGraphics

/// A fixed desk seen by a laptop camera. All motion is generated independently
/// of the fitted layout, output and suggestions. No camera or live app access.
@main
struct DeskSessionTest {
    static let desk = Plane(corners:[CGPoint(x:0.105,y:0.87), CGPoint(x:0.924,y:0.827),
                                     CGPoint(x:0.85,y:0.515), CGPoint(x:0.16,y:0.548)])
    static let screen = desk.transform
    static let pitch = desk.pitch(in:CGSize(width:1280,height:720))
    static let columns = [" ", "rfvtgb", "edc", "wsx", "qaz", " ", "yhnujm", "ik,", "ol.", "p/"]
    static let restX = [6.15,5.25,4.25,3.25,2.25,7.62,8.25,9.25,10.25,11.25]
    static let restY = [4.42,2.5,2.34,2.45,2.63]
    static let image = CGContext(data:nil,width:1280,height:720,bitsPerComponent:8,bytesPerRow:0,
                                 space:CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!

    static func smooth(_ t:Double) -> Double {
        let x = min(1,max(0,t))
        return x*x*(3-2*x)
    }

    static func run(_ language:Language, drift:Double) {
        let app = Controller(test:true, language:language, check:{ fatalError("Live field lookup") },
                             output:{ _ in fatalError("External typing") })
        app.running = true
        let trace = CommandLine.arguments.contains("--trace")
        var frame = 0, attempted = 0, reachedQuestion = false
        var used = Set<Int>(), raw = ""
        var locked:Plane?
        app.onContact = { hit,_ in raw += Pad.all[hit.key].normal }
        // A palm moves partway toward the target. Its neighbors move with it,
        // while the striking finger bends independently at the knuckles.
        func observe(slot:Int = -1, delta:CGPoint = .zero, reach:Double = 0,
                     press:Double = 0, slide:Double = 0) {
            let t = Double(frame)/30
            var points = [HandPoint]()
            for i in 0..<10 {
                let finger = i%5, side = i/5
                let active = slot >= 0 && slot/5 == side
                let fraction = active ? 0.24*reach : 0
                let palmX = restX[i] + fraction*delta.x + slide + 0.036*cos(2*t+Double(side))
                let palmY = fraction*delta.y + 0.15*slide + 0.027*sin(3*t+Double(side))
                let flex = i == slot ? 0.76*reach : 0
                let lowering = i == slot ? 0.38 : (active && abs(slot-i) == 1 ? 0.052 : 0)
                let h = 0.38 - lowering*press
                let phase = 12*t+Double(i)*1.75
                func project(_ x:Double, _ y:Double, _ height:Double) -> CGPoint {
                    let p = screen.screen(CGPoint(x:x,y:y))
                    return CGPoint(x:1-p.x,y:p.y-pitch*height/720)
                }
                let tip = project(palmX+flex*delta.x+0.012*cos(phase),
                                  restY[finger]+palmY+flex*delta.y+0.012*sin(phase),h)
                let base = project(palmX+(side == 0 ? -1.0 : 1.0)*(finger == 0 ? 0.8 : 0.04),
                                   5.55-0.09*Double(finger)+palmY,0.47)
                func joint(_ ratio:Double) -> CGPoint {
                    let p = base.blended(tip,ratio)
                    let bend = (finger == 0 ? 0.05 : 0.22)*sin(.pi*ratio)
                    return CGPoint(x:p.x,y:p.y-bend*pitch/720)
                }
                points.append(HandPoint(hand:1-side,finger:finger,tip:tip,base:base,
                                        confidence:0.91+0.04*cos(phase),dip:joint(0.74),pip:joint(0.41)))
            }
            app.receive(HandFrame(image:image,points:points,timestamp:t))
            frame += 1
            if let locked { precondition(app.layoutLocked && app.plane == locked) }
            else {
                precondition(raw.isEmpty && app.practice.isEmpty && app.literal.isEmpty && app.contacts == 0)
                if !reachedQuestion { precondition(!app.layoutLocked, "Locked before the final tap") }
            }
        }
        func tap(_ character:Character, slide:Double) {
            let name = character == "?" ? "/" : String(character)
            let pad = Pad.all.first { $0.normal == name }!
            let slot = name == " " ? (attempted == 8 ? 5 : 0) : columns.firstIndex { $0.contains(name) }!
            used.insert(slot)
            attempted += 1
            let x = name == " " ? restX[slot] : pad.center.x
            let delta = CGPoint(x:x-restX[slot]+0.14*sin(2.7*Double(attempted)),
                                y:pad.center.y-restY[slot%5]+0.12*cos(1.6*Double(attempted)))
            for offset in -6...6 {
                let time = abs(Double(offset))/30
                let reach = smooth((0.20-time)/0.14)
                let press = smooth((0.107-time)/0.092)
                if character == "?" && offset == 0 { reachedQuestion = true }
                observe(slot:slot,delta:delta,reach:reach,press:press,slide:slide)
            }
            if trace { print(character,app.setupTaps,app.setupProgress,app.layoutLocked,raw,app.practice,app.candidate) }
        }
        // Start at rest slightly to one side, then settle over the desk.
        for _ in 0..<30 { observe(slide:-0.65) }
        for step in 1...16 { observe(slide:-0.65*smooth(1-Double(step)/16)) }
        precondition(!app.layoutLocked && app.mirror && app.setupTaps == 0)
        for character in "hey, how are you?" { tap(character,slide:0) }
        for _ in 0..<15 { observe() }
        precondition(used.count == 10)
        guard app.layoutLocked, let fixed = app.plane else {
            fatalError("Failed setup after \(app.setupTaps) observations at \(app.setupProgress)")
        }
        locked = fixed
        for step in 1...26 { observe(slide:drift*smooth(Double(step)/26)) }
        precondition(raw.isEmpty && app.practice.isEmpty)
        for character in "garden " { tap(character,slide:drift) }
        for _ in 0..<18 { observe(slide:drift) }
        // Verify actual reconsideration rather than a good nearest-key guess.
        precondition(raw != "garden " && app.contacts == 7, "Unexpected physical hits: \(raw)")
        precondition(app.practice == "garden " && app.literal.isEmpty,
                     "Expected garden, received \(app.practice + app.candidate) from \(raw)")
        print("PASS     Ten-finger phrase, stable layout, slide",drift,"keys,",raw.debugDescription,"→",app.practice.debugDescription)
        app.stop()
        precondition(!app.layoutLocked && app.plane == nil)
    }

    static func main() {
        let folder = URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Resources")
        let language = Language(folder:folder)
        for drift in [0.75,-0.75] { run(language,drift:drift) }
    }
}
