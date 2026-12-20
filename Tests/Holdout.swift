import Foundation
import CoreGraphics

// Selected independently, before reading any dictionary data or running scores.
private let testSentences = [
    "Please put the blue cup on the shelf",
    "Can you grab some milk on your way home",
    "I forgot to charge my phone last night",
    "The kids want to visit the park tomorrow",
    "Dinner will be ready in about twenty minutes",
    "We should leave early to avoid the traffic",
    "Did anyone see where I left my keys",
    "Thanks for helping me move those heavy boxes",
    "It might rain later so bring your jacket"
]

private struct Generator {
    var state: UInt64
    mutating func uniform() -> Double {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return (Double(z >> 12) + 0.5) / 4503599627370496.0
    }
    mutating func jitter(_ center: CGPoint, sigma: Double) -> CGPoint {
        let r = sigma * sqrt(-2 * log(uniform()))
        let angle = uniform() * 2 * Double.pi
        return CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
    }
}

private struct Score {
    var total = 0, hits = 0, raw = 0, best = 0, fixed = 0, spoiled = 0
    var dropped = 0, duplicated = 0
    mutating func evaluate(_ label: String, raw input:String, output:String) {
        total += 1
        if input == label { raw += 1 }
        if output == label { best += 1 }
        if input != label && output == label { fixed += 1 }
        if input == label && output != label { spoiled += 1 }
    }
    func report(_ name: String) {
        print("\(name) | words \(total), raw \(raw), predicted \(best), recovered \(fixed), spoiled \(spoiled), original hits \(hits), missed \(dropped), duplicated \(duplicated)")
    }
}

@main struct Holdout {
    static func main() {
        let folder = URL(fileURLWithPath:CommandLine.arguments[1])
        let language = Language(folder:folder)
        precondition(!language.words.isEmpty)
        let letters = Dictionary(uniqueKeysWithValues:Pad.letters.map { ($0.normal, $0.center) })
        precondition(letters.count == 26)
        let model = KeyModel()
        func run(_ name: String, sigma: Double, errors: Bool = false, count: Int = 1) {
            var score = Score()
            var timings = [Double]()
            for trial in 0..<count {
                let pred = Predictor(language)
                var random = Generator(state: 0x345234 + UInt64(trial))
                var noise = Generator(state: 0x7F66 + UInt64(trial))
                for text in testSentences {
                    pred.reset(clearHistory:true)
                    for word in text.lowercased().split(separator:" ").map(String.init) {
                        var raw = ""
                        for letter in word {
                            score.hits += 1
                            let xy = random.jitter(letters[String(letter)]!,sigma:sigma)
                            let e = noise.uniform()
                            if errors && e < 0.025 { score.dropped += 1; continue }
                            let duplicates = errors && e < 0.05
                            if duplicates { score.duplicated += 1 }
                            let nearest = Pad.letters.min { $0.center.distance(xy) < $1.center.distance(xy) }!
                            for _ in 0..<(duplicates ? 2 : 1) {
                                raw += nearest.normal
                                let start = ProcessInfo.processInfo.systemUptime
                                pred.append(Strike(raw:nearest.normal,point:xy,finger:nil),model:model)
                                timings.append((ProcessInfo.processInfo.systemUptime-start)*1000)
                            }
                        }
                        let output = pred.best
                        score.evaluate(word,raw:raw,output:output)
                        pred.remember(output)
                        pred.reset()
                    }
                }
            }
            score.report(name)
            if count > 1 {
                timings.sort()
                print(String(format:"Decoder only, %.3f ms median, %.3f ms p95",timings[timings.count/2],timings[timings.count*95/100]))
            }
        }
        // Exercise the actual full keyboard as well. Character noise may
        // hit numbers, punctuation, Space or modifiers, just as it can live.
        func fullBoard(_ predict: Bool) {
            let c = Controller(test:true,language:language)
            c.running = true; c.predictive = predict
            var hits = 0, total = 0
            for trial in 0..<3 {
                var random = Generator(state: 0x54321 + UInt64(trial))
                for sentence in testSentences {
                    c.clear(); c.useTestLayout(.laptop); c.layer = Layer()
                    for word in sentence.lowercased().split(separator:" ") {
                        let before = c.practice
                        for ch in word {
                            let xy = random.jitter(letters[String(ch)]!,sigma:0.38)
                            guard let key = model.classify(xy) else { continue }
                            c.press(Contact(key:key,location:xy,strength:1,finger:1),time:1)
                        }
                        c.press(Contact(key:Pad.space,location:Pad.all[Pad.space].center,strength:1,finger:0),time:2)
                        if c.practice == before + String(word) + " " { hits += 1 }
                        total += 1
                    }
                }
            }
            print("Full keyboard, noisy letters, correct thumb spaces, prediction",predict,"exact",hits,"of",total)
        }
        run("Clean",sigma:0)
        run("Gaussian 0.38",sigma:0.38)
        run("Gaussian 0.38 + errors",sigma:0.38,errors:true)
        if CommandLine.arguments.contains("--repeat") {
            fullBoard(false)
            fullBoard(true)
            run("Gaussian 0.38, 10 seeds",sigma:0.38,count:10)
            run("Gaussian 0.38 + errors, 10 seeds",sigma:0.38,errors:true,count:10)
        }
    }
}
