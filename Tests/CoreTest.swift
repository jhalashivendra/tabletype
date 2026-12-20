import Foundation
import AppKit

@main
struct Tests {
    static func main() throws {
        let base = Plane.laptop
        var flipped = base
        flipped.flipRows()
        let skew = Plane(corners:[CGPoint(x:0.19,y:0.27),CGPoint(x:0.85,y:0.33),CGPoint(x:0.92,y:0.95),CGPoint(x:0.04,y:0.86)])
        let keys = KeyModel()
        for plane in [base, flipped, skew] {
            precondition(plane.valid)
            for pad in Pad.all {
                let p = plane.transform.screen(pad.center)
                let q = plane.transform.keyboard(p)!
                precondition(q.distance(pad.center) < 1e-7 && keys.classify(q) == pad.id)
            }
        }
        precondition(!Plane(corners:[.zero,.zero,.zero,.zero]).valid)
        precondition(keys.classify(CGPoint(x:2, y:5.3)) == nil)
        var model = keys
        let f = Pad.all.first{$0.normal == "f"}!
        let point = CGPoint(x:f.center.x+0.54,y:f.center.y)
        precondition(keys.classify(point) != f.id)
        for _ in 0..<5 { model.observe(key:f,location:point) }
        precondition(model.classify(point) == f.id)
        precondition(Pad.letters.count == 26 && Pad.all[Pad.space].normal == " ")
        precondition(Pad.all.first { $0.normal == "j" }!.center == CGPoint(x:8.25,y:2.5))
        precondition(Pad.all.first { $0.normal == "q" }!.center == CGPoint(x:2,y:1.5))
        print("PASS     Mac layout, projection, inversion, 3 orientations and adaptive offsets")

        let size = CGSize(width:1280,height:720)
        let pitch = base.pitch(in:size)
        func sample(_ y:Double,_ handShift:Double = 0,_ id:Int = f.id) -> HandPoint {
            let p = base.transform.screen(Pad.all[id].center)
            return HandPoint(hand:0,finger:1,tip:CGPoint(x:p.x,y:p.y+y*pitch/size.height),
                             base:CGPoint(x:p.x+0.02,y:p.y-0.14+handShift*pitch/size.height),confidence:0.91)
        }
        var engine = Motion()
        func step(_ points:[HandPoint],_ t:Double, _ mode:Method = .tap) -> Int? {
            engine.update(points:points,time:t,size:size,plane:base,model:keys,method:mode,sensitivity:0.5,delay:0.36)?.key
        }
        for i in 0...18 { precondition(step([sample(-0.15)],Double(i)*0.033) == nil) }
        let cycle = [-0.36, -0.27, -0.055, 0, -0.24, -0.36]
        let hits = cycle.enumerated().compactMap { step([sample($0.element)],1+Double($0.offset)*0.033) }
        precondition(hits == [f.id])
        let palm = cycle.enumerated().compactMap { step([sample($0.element,$0.element)],2+Double($0.offset)*0.033) }
        precondition(palm.isEmpty)
        precondition(step([sample(-0.4)],3) == nil)
        precondition(step([sample(0)],3.03) == nil)
        precondition(step([],3.06) == nil)
        precondition(step([sample(-0.3)],3.32) == nil)
        engine.reset()
        let holds = (0...40).compactMap { step([sample(0)],Double($0)*0.03,.hold) }
        precondition(holds == [f.id])
        precondition(step([],1.23,.hold) == nil)
        precondition(step([sample(0)],1.26,.hold) == nil)
        precondition(step([],1.6,.hold) == nil)
        let second = (0...26).compactMap { step([sample(0)],2+Double($0)*0.03,.hold) }
        precondition(second == [f.id])
        print("PASS     Tap, release, missed frames, stationary hand, palm translation and hold rearming")

        func assisted(_ withMotion:Bool,_ withSound:Bool) -> [Int] {
            var assist = TimedMotion()
            return (0...24).compactMap { i in
                let t = Double(i)/30
                if withSound && i == 14 { assist.addImpact(10.0/30) }
                let p = sample(withMotion ? -min(0.32,abs(Double(i-10))*0.15) : 0)
                return assist.update(points:[p],time:t,size:size,plane:base,model:keys,sensitivity:0.5)?.key
            }
        }
        precondition(assisted(true,true) == [f.id])
        precondition(assisted(false,true).isEmpty && assisted(true,false).isEmpty)
        print("PASS     Sound assist requires both a timed impact and a moving finger")

        let vocabulary = Language(folder:URL(fileURLWithPath:"Resources"))
        precondition(vocabulary.words.count == 37524)
        precondition(vocabulary.neighbors("hello")[vocabulary.index["world"]!] != nil)
        let alternate = Predictor(vocabulary)
        for char in "wxrld" {
            let pad = Pad.all.first { $0.normal == String(char) }!
            let extra = Alternative(point:Pad.all.first { $0.normal == "o" }!.center,penalty:0.95)
            alternate.append(Strike(raw:String(char),point:pad.center,finger:nil,
                                    alternatives:char == "x" ? [extra] : []),model:keys)
        }
        precondition(alternate.best == "world" && alternate.options.contains("wxrld"))
        print("PASS     Competing finger hypotheses and exact spelling fallback")
        var posted = [String]()
        var blocked = false
        let c = Controller(test:true,language:vocabulary,check:{ blocked ? "Blocked" : nil },output:{ s in
            posted.append(s)
            return nil
        })
        func hit(_ s:String,_ time:Double = 5) {
            let pad = Pad.all.first { $0.normal == s }!
            c.press(Contact(key:pad.id,location:pad.center,strength:1),time:time)
        }
        func type(_ s:String) { for key in s { hit(String(key)) } }
        precondition(!c.running && !c.live && !c.sound && c.predictive)
        hit("a")
        c.running = true
        hit("b")
        precondition(c.practice.isEmpty && c.literal.isEmpty)
        c.useTestLayout(base)
        type("⇧hi ⇧1")
        precondition(c.practice == "Hi !")
        hit("⌫")
        precondition(c.practice == "Hi ")
        type("wprld")
        precondition(c.candidate == "world" && c.choices.contains("wprld"))
        hit("⇥")
        precondition(c.candidate == "wprld")
        hit("←")
        hit(" ")
        precondition(c.practice == "Hi world ")
        type("teh ")
        precondition(c.practice.hasSuffix("the "))
        type("tesring")
        precondition(c.candidate == "testing")
        c.pick(c.choices.firstIndex(of:"tesring")!)
        precondition(c.practice.hasSuffix("tesring"))
        c.clear()
        type("goodmorning")
        precondition(c.candidate == "good morning" && c.choices.contains("goodmorning"))
        hit(" ")
        precondition(c.practice == "good morning ")
        c.clear()
        type("a⌫")
        precondition(c.literal.isEmpty && c.practice.isEmpty && posted.isEmpty)
        c.live = true
        type("wprld")
        precondition(posted.isEmpty)
        hit(" ")
        precondition(posted == ["world "])
        type("abc")
        c.focusChanged()
        precondition(c.literal.isEmpty && posted.count == 1)
        type("⇧hello")
        blocked = true
        hit(" ")
        precondition(c.tip == "Blocked" && c.literal.isEmpty && posted.count == 1)
        blocked = false
        c.predictive = false
        type("⇧1")
        precondition(posted.last == "!")
        type("⌘⌃"); hit("fn"); hit("↩")
        precondition(posted.count == 2)
        c.stop()
        hit("b")
        precondition(posted.count == 2 && c.image == nil && c.plane == nil)
        print("PASS     Practice, corrections, alternative selection, context, output gating and focus changes")
        c.live = false; c.predictive = true; c.running = true; c.useTestLayout(base)
        c.clear()
        type("marin")
        c.beginCorrection()
        precondition(c.correctionVisible && c.canCorrect)
        c.correction = "wrong word!"
        precondition(!c.validCorrection)
        hit("z")
        precondition(c.literal == "marin")
        c.correction = "Narin"
        precondition(c.validCorrection)
        c.applyCorrection()
        precondition(!c.correctionVisible && c.practice == "Narin" && c.literal.isEmpty)
        hit(" ")
        type("marin")
        precondition(c.candidate == "Narin" && c.choices.contains("marin"))
        hit(" ")
        precondition(c.practice == "Narin Narin ")
        c.beginCorrection()
        c.correction = "Narine"
        c.applyCorrection()
        precondition(c.practice == "Narin Narine ")
        type("marin")
        precondition(c.candidate == "Narine")
        c.stop()
        c.running = true; c.useTestLayout(base)
        type("marin")
        precondition(c.candidate != "Narine")
        c.clear()
        print("PASS     Corrections, session word templates, protected editing and forgetting on stop")

        func timedLetters(_ text:String,_ time:Double) {
            for (i,x) in text.enumerated() {
                let p = Pad.all.first { $0.normal == String(x) }!
                c.press(Contact(key:p.id,location:p.center,strength:1,finger:2),time:time+0.15*Double(i))
            }
        }
        timedLetters("summer",10)
        timedLetters("evening",12)
        precondition(c.practice.isEmpty && c.candidate == "summer evening")
        precondition(c.choices.contains("summerevening"))
        hit("⌫")
        timedLetters("g",13.2)
        precondition(c.candidate == "summer evening")
        c.clear()
        timedLetters("foot",20); timedLetters("ball",22)
        precondition(c.candidate == "football")
        print("PASS     Pause hypotheses, exact letters, backspacing, and preserving known compounds")
    }
}
