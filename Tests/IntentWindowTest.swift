import Foundation

@main struct IntentWindowTest {
    static let plane = Plane.laptop
    static func hand(_ dx:Double, target:CGPoint? = nil) -> [HandPoint] {
        let t = plane.transform
        return (1...4).map { f in
            let x = 6.25 - Double(f) + dx
            let tip = (f == 1 ? target : nil) ?? CGPoint(x:x,y:2.5)
            return HandPoint(hand:0,finger:f,tip:t.screen(tip),
                             base:t.screen(CGPoint(x:x,y:4.8)),confidence:0.95)
        }
    }

    static func main() {
        let language = Language(folder:URL(fileURLWithPath:CommandLine.arguments[1]))
        let model = KeyModel()
        var window = IntentWindow()
        for i in 0...74 {
            window.observe(hand(0),at:Double(i)/30,samplingHome:i<10)
        }
        precondition(window.frameCount == 61 && abs(window.span-2)<0.0001)
        // A reach between two detected contacts can inform a missing
        // letter. An equal duration with no finger movement cannot.
        precondition(window.omission(after:1.65,before:2.40,on:plane) == nil)
        var shallow = window
        let r = Pad.letters.first { $0.normal == "r" }!
        for i in 75...95 {
            let p = abs(i-84) <= 1 ? r.center : nil
            shallow.observe(hand(0,target:p),at:Double(i)/30,samplingHome:false)
        }
        let hint = shallow.omission(after:2.48,before:3.13,on:plane)
        let least = hint?.enumerated().min(by:{ $0.element < $1.element })
        precondition(least.map { Pad.letters[$0.offset].id } == r.id)
        let lost = FingerTrace(time:0.35, hand:0, finger:1, point:.zero, alternatives:[])
        precondition(window.evidence(lost,on:plane) == nil)
        // An ambiguous R/T at the end of a word. Only the following
        // resting frames disambiguate an intentional reach from hand drift.
        let prefix = "sta"
        do {
            var observed = window
            let location = CGPoint(x:5.15,y:1.5)
            let trace = FingerTrace(time:2.5,hand:0,finger:1,point:location,alternatives:[])
            observed.observe(hand(0.45,target:location),at:2.5,samplingHome:false)
            observed.observe(hand(0.60,target:location),at:2.53,samplingHome:false)
            guard let e = observed.evidence(trace,on:plane) else { fatalError("Missing contact evidence") }
            let d = Predictor(language)
            for letter in prefix {
                let key = Pad.all.first { $0.normal == String(letter) }!
                d.append(Strike(raw:key.normal,point:key.center,finger:nil),model:model)
            }
            d.append(Strike(raw:"t",point:e.point,finger:1,motion:e),model:model)
            let before = d.best
            for i in 77...85 {
                observed.observe(hand(0.97),at:Double(i)/30,samplingHome:false)
            }
            precondition(d.revise(using:observed,plane:plane,model:model))
            precondition(before == "stat" && d.best == "star" && d.raw == "stat")
            precondition(!d.revise(using:observed,plane:plane,model:model))
            for i in 86...150 {
                observed.observe(hand(-1.1),at:Double(i)/30,samplingHome:false)
            }
            precondition(!d.revise(using:observed,plane:plane,model:model) && d.best == "star")
        }
        window.observe(hand(0.6),at:3.5,samplingHome:false)
        precondition(window.frameCount == 1 && window.span == 0)
        window.clearFrames()
        precondition(window.frameCount == 0 && window.span == 0)
        print("PASS     Two-second landmark window, delayed release, dropped frames and reset")
    }
}
