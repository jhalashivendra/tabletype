import Foundation
import CoreGraphics

/// Exercise the controller with synthetic frames, without opening any device.
/// Exercise both the contact-level API and a complete 30 fps landmark stream.
@main
struct SessionLockTest {
    static let image = CGContext(data:nil, width:1280, height:720, bitsPerComponent:8,
                                 bytesPerRow:0, space:CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!

    static func hands(front: Bool, dx: Double = 0, dy: Double = 0, angle: Double = 0.08) -> [HandPoint] {
        let depth = front ? -0.56 : 1.0
        var points: [HandPoint] = []
        for hand in 0...1 {
            for finger in 0...4 {
                let x = (hand == 0 ? -1.0 : 1.0) * (Double(finger) + 0.5)
                func project(_ y: Double) -> CGPoint {
                    let px = (590 + dx + 58 * (x*cos(angle) - depth*y*sin(angle))) / 1280
                    let py = (350 + dy + 58 * (x*sin(angle) + depth*y*cos(angle))) / 720
                    return CGPoint(x:front ? 1-px : px, y:py)
                }
                points.append(HandPoint(hand:hand, finger:finger, tip:project(finger == 0 ? 2 : 0),
                                        base:project(3.35), confidence:0.94))
            }
        }
        return points
    }

    // The controller only receives image-space landmarks here. The desk is
    // offset from the initial hand estimate, so a count-only lock would fail.
    static func fingerSequence(language: Language) {
        let app = Controller(test:true, language:language, check:{ fatalError("Unexpected field check") },
                             output:{ _ in fatalError("Unexpected live output") })
        app.running = true
        var frame = 0
        func feed(_ points: [HandPoint]) {
            frame += 1
            app.receive(HandFrame(image:image, points:points, timestamp:Double(frame)/30))
        }
        let home = hands(front:true)
        for _ in 0..<20 { feed(home) }
        guard let seed = app.plane, app.mirror else { fatalError("No laptop setup view") }
        let pitch = seed.pitch(in:app.cameraSize)
        let reference = CGPoint(x:6.75, y:2.5)
        func desk(_ key: CGPoint) -> CGPoint {
            let x = key.x-reference.x, y = key.y-reference.y
            return seed.transform.screen(CGPoint(x:key.x+0.34-0.04*y, y:key.y+0.09+0.04*x))
        }
        var at = desk(reference)
        func sample(_ p: CGPoint, height: Double) {
            let tip = CGPoint(x:1-p.x, y:p.y - height*pitch/720)
            let base = CGPoint(x:1-p.x+0.02, y:p.y-0.14)
            feed([HandPoint(hand:0, finger:1, tip:tip, base:base, confidence:0.96)])
        }
        func tap(_ pad: Pad) {
            let next = desk(pad.center)
            // Move the whole hand between keys with the index finger lifted.
            for step in 1...7 { sample(at.blended(next, Double(step)/7), height:0.36) }
            at = next
            for height in [0.36, 0.36, 0.27, 0.055, 0, 0.24, 0.36, 0.36, 0.36] {
                sample(at, height:height)
            }
        }
        for pad in PhraseFit.targets {
            precondition(!app.layoutLocked && app.plane == seed)
            tap(pad)
            precondition(app.literal.isEmpty && app.practice.isEmpty)
        }
        guard app.layoutLocked, let locked = app.plane else {
            fatalError("A complete frame sequence did not lock after \(app.setupTaps) contacts")
        }
        let expected = desk(reference)
        let before = seed.transform.screen(reference).distance(expected)
        let after = locked.transform.screen(reference).distance(expected)
        precondition(after < before*0.6, "Setup failed to use measured locations")
        // Check the extrapolated endpoints as well as the home-row offset.
        // A translation alone cannot compensate for the synthetic rotation.
        for pad in Pad.all where pad.normal == "1" || pad.normal == "0" {
            let mapped = locked.transform.keyboard(desk(pad.center))!
            precondition(mapped.distance(pad.center) < 0.14, "Number-row angle was not corrected")
        }
        for _ in 0..<15 { sample(at, height:0.36) }
        tap(Pad.all.first { $0.normal == "5" }!)
        precondition(app.plane == locked && app.practice == "5" && app.literal.isEmpty)
        app.stop()
        print("PASS     Camera landmarks through all 17 setup taps and a number, without contact injection")
    }

    static func exercise(front: Bool, language: Language) {
        var sent = [String](), fieldChecks = 0
        let app = Controller(test:true, language:language, check:{
            fieldChecks += 1
            return nil
        }, output:{ sent.append($0); return nil })
        var time = ProcessInfo.processInfo.systemUptime + 1
        let home = hands(front:front)
        var fixed: Plane?
        func verifyLock() {
            guard let fixed else { return }
            precondition(app.layoutLocked && app.plane == fixed, "The calibrated keyboard moved")
            precondition(app.mirror == front, "The session changed camera orientation")
        }
        func feed(_ points: [HandPoint], count: Int) {
            for _ in 0..<count {
                app.receive(HandFrame(image:image, points:points, timestamp:time))
                verifyLock()
                time += 1.0/30
            }
        }
        func strike(_ pad: Pad, at point: CGPoint? = nil) {
            let location = point ?? pad.center
            let key = KeyModel().classify(location)!
            precondition(key == pad.id)
            app.press(Contact(key:key, location:location, strength:1,
                              finger:pad.id == Pad.space ? 0 : 1), time:time)
            time += 0.25
        }

        // Exercise both output destinations. Even a completed setup phrase
        // must leave prior Practice text, the pending word and the field alone.
        app.practice = "existing "
        app.live = front
        app.running = true
        feed([], count:4)
        precondition(!app.layoutLocked && app.plane == nil)
        feed(home, count:20)
        precondition(!app.layoutLocked && app.plane?.valid == true)
        precondition(PhraseFit.phrase == "hey, how are you?")
        precondition(PhraseFit.targets.map(\.normal).joined() == "hey, how are you/")
        // Seventeen arbitrary taps must not enable output by count alone.
        for _ in PhraseFit.targets { strike(PhraseFit.targets[0]) }
        app.finishSetup()
        precondition(!app.layoutLocked && fieldChecks == 0 && sent.isEmpty)
        app.retrySetup()
        feed(home, count:20)
        precondition(!app.layoutLocked && app.plane?.valid == true)
        let seed = app.plane
        for (i,pad) in PhraseFit.targets.enumerated() {
            precondition(!app.layoutLocked && app.plane == seed, "Layout changed before the final tap")
            if front && i == PhraseFit.targets.count-1 {
                strike(Pad.all.first { $0.normal == "⇧" }!)
            }
            strike(pad)
            precondition(app.literal.isEmpty && app.practice == "existing ")
            precondition(fieldChecks == 0 && sent.isEmpty, "Setup escaped into another app")
        }
        if !app.layoutLocked { app.finishSetup() }
        precondition(app.layoutLocked && app.plane?.valid == true)
        precondition(!app.layer.shift && !app.layer.caps)
        fixed = app.plane
        app.retrySetup()
        verifyLock()
        feed(home, count:24)
        precondition(app.practice == "existing " && app.literal.isEmpty && app.choices.isEmpty)
        precondition(fieldChecks == 0 && sent.isEmpty)
        if app.live {
            strike(Pad.all.first { $0.normal == "7" }!)
            precondition(sent == ["7"], "Live output did not resume after setup")
            app.focusChanged()
            verifyLock()
            app.changeLive(false)
        }
        app.clear()
        verifyLock()

        // Move both palms two rows together. The left index should now hold
        // the 4 key. A keyboard that follows both hands would still report F.
        app.method = .hold
        app.delay = 0.4
        let digit = Pad.all.first { $0.normal == "4" }!
        let target = fixed!.transform.screen(digit.center)
        let index = home.first { $0.hand == 0 && $0.finger == 1 }!.tip
        let dx = (target.x - (front ? 1-index.x : index.x)) * 1280
        let dy = (target.y - index.y) * 720
        for step in 1...15 {
            let fraction = Double(step) / 15
            feed(hands(front:front, dx:dx*fraction, dy:dy*fraction), count:1)
        }
        feed(hands(front:front, dx:dx, dy:dy), count:30)
        precondition(app.hovering.contains(digit.id) && app.practice == "4",
                     "A two-hand reach failed to type the number row")
        app.method = .tap
        app.clear()
        verifyLock()

        // Real Tap recognizer, using a fixed base and an approach/release.
        let eight = Pad.all.first { $0.normal == "8" }!
        let spot = fixed!.transform.screen(eight.center)
        let x = front ? 1-spot.x : spot.x
        let pitch = fixed!.pitch(in:app.cameraSize)
        for y in [-0.36, -0.27, -0.055, 0, -0.24, -0.36] {
            let point = HandPoint(hand:1, finger:1,
                                  tip:CGPoint(x:x, y:spot.y + y*pitch/720),
                                  base:CGPoint(x:x+0.02, y:spot.y + (front ? -0.14 : 0.14)),
                                  confidence:0.91)
            feed([point], count:1)
        }
        precondition(app.practice == "8", "A finger tap on the number row failed")
        app.clear()

        // Challenge every digit near the letter-facing edge, with language
        // prediction enabled and a new token for each individual number.
        precondition(app.predictive)
        for char in "1234567890" {
            let pad = Pad.all.first { $0.normal == String(char) }!
            strike(pad, at:CGPoint(x:pad.center.x+0.18, y:0.84))
            strike(Pad.all[Pad.space])
            verifyLock()
        }
        precondition(app.practice == "1 2 3 4 5 6 7 8 9 0 " && app.literal.isEmpty,
                     "Number contacts were changed into letters")

        app.clear()
        for char in "1234567890 " {
            let pad = Pad.all.first { $0.normal == String(char) }!
            let edge = CGPoint(x:pad.center.x+0.32, y:0.91)
            strike(pad,at:char == " " ? pad.center : edge)
        }
        precondition(app.practice == "1234567890 ")
        for char in "test7 " {
            let pad = Pad.all.first { $0.normal == String(char) }!
            strike(pad,at:char == "7" ? CGPoint(x:pad.center.x, y:0.94) : pad.center)
        }
        precondition(app.practice == "1234567890 test7 ")
        feed(home.filter { $0.hand == 1 }, count:16)
        feed([], count:52)
        feed(hands(front:front, dx:160, dy:-40, angle:-0.24), count:38)
        feed([], count:52)
        feed(hands(front:!front), count:25)
        app.stop()
        fixed = nil
        precondition(!app.running && !app.layoutLocked && app.plane == nil)
        app.running = true
        app.clear()
        feed(hands(front:!front), count:20)
        precondition(!app.layoutLocked && app.plane != nil && app.mirror != front)
        for pad in PhraseFit.targets.prefix(4) { strike(pad) }
        app.finishSetup()
        precondition(!app.layoutLocked && app.practice.isEmpty && app.literal.isEmpty)
        app.stop()
    }

    static func retryAndAlternatives(language: Language) {
        let app = Controller(test:true,language:language,check:{ fatalError("Unexpected field check") },
                             output:{ _ in fatalError("Unexpected output") })
        app.running = true
        var time = 0.0
        func acquire() {
            for _ in 0..<16 {
                app.receive(HandFrame(image:image,points:hands(front:true),timestamp:time))
                time += 1/30
            }
        }
        acquire()
        let h = PhraseFit.targets[0]
        for _ in 0..<30 {
            app.press(Contact(key:h.id,location:h.center,strength:1),time:time)
            time += 0.2
        }
        app.finishSetup()
        precondition(!app.layoutLocked && app.settingUp && !app.canFinishSetup && app.practice.isEmpty)
        app.retrySetup()
        precondition(app.plane == nil && app.setupTaps == 0 && app.setupProgress == 0)
        acquire()
        for (i,pad) in PhraseFit.targets.enumerated() {
            // A much stronger neighboring finger may mask the actual tap.
            if [1,5,6,10].contains(i) {
                let other = Pad.all.first { $0.normal == "p" }!
                let second = Alternative(point:pad.center,penalty:0.87)
                app.press(Contact(key:other.id,location:other.center,strength:1,alternatives:[second]),time:time)
            } else {
                app.press(Contact(key:pad.id,location:pad.center,strength:1),time:time)
            }
            time += 0.2
            if i < 16 { precondition(!app.layoutLocked) }
        }
        precondition(app.layoutLocked && app.literal.isEmpty && app.practice.isEmpty)
        let plane = app.plane
        app.retrySetup()
        precondition(app.layoutLocked && app.plane == plane)
        app.stop()
        print("PASS     Invalid setup, retry, measured alternative contacts and protected session lock")
    }

    static func main() {
        let language = Language(folder:URL(fileURLWithPath:"Resources"))
        exercise(front:false, language:language)
        exercise(front:true, language:language)
        print("PASS     Session setup, output isolation, two-hand number reach, all digits, occlusion and restart")
        fingerSequence(language:language)
        retryAndAlternatives(language:language)
    }
}
