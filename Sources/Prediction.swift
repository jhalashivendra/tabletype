import Foundation
import CoreGraphics

/// The trie is stored in parent-before-child order. One dynamic-programming
/// update per hit scores *all* spellings without enumerating typo variants.
final class Language {
    struct Node {
        let parent: Int32
        let code: UInt8
        let depth: UInt8
        var word: Int32 = -1
    }
    struct Word {
        let spelling: String
        let cost: Float
        let codes: [UInt8]
    }
    private(set) var nodes = [Node(parent:0,code:0,depth:0)]
    private(set) var words = [Word]()
    private(set) var index = [String:Int]()
    private var pairs = [Int:[Int:Float]]()
    static let shared = Language()

    init(folder: URL? = Bundle.main.resourceURL) {
        func resource(_ file:String) -> String {
            guard let dir = folder else { return "" }
            return (try? String(contentsOf:dir.appendingPathComponent(file),encoding:.utf8)) ?? ""
        }
        var children = [Int:Int]()
        children.reserveCapacity(100_000)
        var maximum = 1.0
        let lines = resource("Lexicon.tsv").split(separator:"\n")
        for line in lines {
            let f = line.split(separator:"\t")
            guard f.count >= 2, let count = Double(f[1]), count > 0 else { continue }
            maximum = max(maximum,count)
            let text = String(f[0])
            let bytes = text.utf8
            guard bytes.count <= 24, !bytes.isEmpty, bytes.allSatisfy({ (97...122).contains($0) }),
                  index[text] == nil else { continue }
            var parent = 0
            for byte in bytes {
                let symbol = byte - 97
                let edge = parent*26 + Int(symbol)
                if let child = children[edge] { parent = child; continue }
                let child = nodes.count
                children[edge] = child
                nodes.append(Node(parent:Int32(parent), code:symbol, depth:nodes[parent].depth+1))
                parent = child
            }
            let prior = min(4.5, 0.245 * log(maximum/count))
            index[text] = words.count
            nodes[parent].word = Int32(words.count)
            words.append(Word(spelling:text, cost:Float(prior), codes:bytes.map { $0-97 }))
        }
        // Normalize pair counts per history word. Common fillers get smaller
        // bonuses than collocations that distinguish similar spellings.
        var peak = [Int:Float]()
        for line in resource("Pairs.tsv").split(separator:"\n") {
            let f = line.split { $0 == "\t" || $0 == " " }
            guard f.count >= 3, let a = index[String(f[0])], let b = index[String(f[1])],
                  let n = Float(f[2]), n > 0 else { continue }
            peak[a] = max(peak[a] ?? 0,n)
            pairs[a,default:[:]][b] = n
        }
        for (a,m) in peak {
            guard let counts = pairs[a] else { continue }
            var boosts = [Int:Float]()
            for (b,n) in counts {
                boosts[b] = min(2.65,max(0.12,1.68 + 0.32*log(n/m) + words[b].cost*0.57))
            }
            pairs[a] = boosts
        }
    }
    /// Recover a missed Space only when both halves occur together in
    /// the language table and the entire string is not itself a known word.
    func separated(_ token:String) -> String? {
        guard token.utf8.count >= 5, index[token] == nil else { return nil }
        var best:(String,Float)?
        for cut in 2...(token.count-2) {
            let left = String(token.prefix(cut))
            guard let first = index[left] else { continue }
            let right = String(token.dropFirst(cut))
            guard let second = index[right], let weight = pairs[first]?[second] else { continue }
            let score = weight - 0.22 * (words[first].cost + words[second].cost)
            if score > (best?.1 ?? -Float.infinity) { best = (left+" "+right,score) }
        }
        return best?.0
    }
    /// No pause or thumb event. Find the least costly path through complete
    /// dictionary words. Short fragments and rare words require extra evidence.
    func phrase(_ token:String) -> String? {
        let bytes = Array(token.utf8), n = bytes.count
        guard n >= 9, n <= 24, index[token] == nil else { return nil }
        struct Path {
            var indices: [Int]
            var score: Float
            var links: Int
        }
        var paths = [[Path]](repeating:[],count:n+1)
        paths[0] = [Path(indices:[],score:0,links:0)]
        for end in 1...n {
            for start in 0..<end where !paths[start].isEmpty {
                let fragment = String(decoding:bytes[start..<end],as:UTF8.self)
                guard let id = index[fragment], words[id].cost < 2.85 else { continue }
                let short: Float = end-start < 3 ? 0.52 : 0
                for path in paths[start] where path.indices.count < 6 {
                    let pair = path.indices.last.flatMap { pairs[$0]?[id] } ?? 0
                    let score = path.score + words[id].cost + 1.55 + short - 0.54 * pair
                    paths[end].append(Path(indices:path.indices + [id],score:score,links:path.links+(pair > 0 ? 1 : 0)))
                }
            }
            paths[end].sort { $0.score < $1.score }
            paths[end] = Array(paths[end].prefix(6))
        }
        guard let p = paths[n].first, p.indices.count > 1,
              p.links > 0 || (n >= 12 && p.indices.count >= 3),
              p.score < Float(n)*0.86, n+p.indices.count <= 31 else { return nil }
        return p.indices.map { words[$0].spelling }.joined(separator:" ")
    }
    func neighbors(_ word:String) -> [Int:Float] {
        guard let id = index[word.lowercased()] else { return [:] }
        return pairs[id] ?? [:]
    }
}

struct Strike {
    let raw: String
    var point: CGPoint
    let finger: Int?
    var alternatives: [Alternative] = []
    var pause: Double = 0
    var motion: MotionEvidence?
    var precedingOmission: [Float]?
}

/// Weighted edit alignment on possible letter sequences. Each observation
/// contributes a probability for all 26 letters, with low costs for nearby
/// locations and a weak prior for the finger that made the contact.
final class Predictor {
    private let language: Language
    private var older = [Float]()
    private var prior = [Float]()
    private var scratch = [Float]()
    private var lastCost = [Float]()
    private var lastCount = 0
    private var next = [Int:Float]()
    private var familiar = [String:Float]()
    private var prefix = ""
    private var suffix: Predictor?
    private var observations = [[Float]]()
    private var exemplars: [(spelling:String,taps:[Strike])] = []
    private(set) var boundaryLikely = false
    private(set) var personalized = false
    func forgetExamples() { exemplars.removeAll() }
    // Examples are supplied by the user, never harvested from other windows.
    // Keep only a bounded set for this session, including out-of-vocabulary names.
    func teach(_ word: String, from taps: [Strike]) {
        guard (2...24).contains(taps.count), (2...24).contains(word.utf8.count),
              word.lowercased().utf8.allSatisfy({ (97...122).contains($0) }),
              abs(taps.count-word.utf8.count) <= 2 else { return }
        exemplars.removeAll { $0.taps.map(\.raw) == taps.map(\.raw) }
        exemplars.append((word,taps))
        if exemplars.count > 64 { exemplars.removeFirst() }
    }
    // Dynamic time warping tolerates a missing tap or accidental repeat.
    // Only promote close, unambiguous matches. Keep alternatives for the rest.
    private func matchExample(_ literalIsWord:Bool) -> (String,Bool)? {
        guard input.count > 1, !exemplars.isEmpty else { return nil }
        var candidates = [String:Double]()
        for example in exemplars where abs(input.count-example.taps.count) <= (input.count >= 5 ? 1 : 0) {
            var row = (0...example.taps.count).map { Double($0)*0.94 }
            for a in input {
                var diagonal = row[0]
                row[0] += 0.94
                for (j,b) in example.taps.enumerated() {
                    let d = a.point.distance(b.point)
                    let finger = a.finger == nil || a.finger == b.finger ? 0.0 : 0.09
                    let exchange = min(1.65, d*d) + finger
                    let above = row[j+1]
                    row[j+1] = min(diagonal+exchange,above+0.94,row[j]+0.94)
                    diagonal = above
                }
            }
            let cost = row.last! / Double(max(example.taps.count,input.count))
            candidates[example.spelling] = min(cost,candidates[example.spelling] ?? .infinity)
        }
        let sorted = candidates.sorted { $0.value < $1.value }
        guard let best = sorted.first, best.value < 0.61 else { return nil }
        let distinct = sorted.count == 1 || sorted[1].value-best.value > 0.085
        let gate:Double = input.count <= 2 ? 0.085 : (literalIsWord ? 0.145 : 0.34)
        return (best.key,distinct && best.value < gate)
    }

    private(set) var history = ""
    private(set) var input = [Strike]()
    private(set) var raw = ""
    private(set) var options = [String]()
    private(set) var confident = false
    var best: String { options.first ?? raw }
    init(_ language:Language = .shared) {
        self.language = language
        let n = language.nodes.count
        older = [Float](repeating:0,count:n)
        scratch = older; prior = older
        reset()
    }
    func reset(clearHistory: Bool = false) {
        raw = ""; options = []; input = []; confident = false
        lastCount = 0; boundaryLikely = false; personalized = false
        observations.removeAll(keepingCapacity:true)
        prefix = ""; suffix = nil
        if clearHistory { history = ""; next = [:]; familiar = [:] }
    }
    func remember(_ word:String, explicit:Bool = false) {
        history = String(word.lowercased().split(separator:" ").last ?? "")
        next = language.neighbors(history)
        if explicit {
            if familiar.count >= 32 { familiar.removeAll(keepingCapacity:true) }
            familiar[history] = 1.5
        }
    }
    func backspace(model:KeyModel) {
        let remaining = Array(input.dropLast())
        reset()
        for (i,stroke) in remaining.enumerated() {
            append(stroke,model:model,rank:i == remaining.count-1 || stroke.pause >= 0.72 || remaining[i+1].pause >= 0.72)
        }
    }

    /// Re-evaluate only the uncommitted sequence. Each new release provides
    /// evidence about the resting pose at the previous hits. Rebuild the trie
    /// scores once per update if the motion estimate has changed materially.
    func revise(using window:IntentWindow, plane:Plane, model:KeyModel) -> Bool {
        guard !input.isEmpty else { return false }
        var strokes = input
        var changed = false
        for i in strokes.indices {
            guard let old = strokes[i].motion, old.trace.time >= window.firstTime,
                  let new = window.evidence(old.trace,on:plane) else { continue }
            if new.point.distance(old.point) > 0.055 || abs(new.fingerWeight-old.fingerWeight) > 0.10 {
                strokes[i].point = new.point
                strokes[i].motion = new
                strokes[i].alternatives = new.alternatives
                changed = true
            }
        }
        guard changed else { return false }
        reset()
        for (i,stroke) in strokes.enumerated() {
            let rank = i == strokes.count-1 || stroke.pause >= 0.72 || strokes[i+1].pause >= 0.72
            append(stroke,model:model,rank:rank)
        }
        return true
    }

    private func costs(_ stroke:Strike, _ model:KeyModel) -> [Float] {
        var results = [Float]()
        let expected = [4,1,2,2,2,1,1,1,2,1,2,3,1,1,3,4,4,1,3,1,1,1,3,3,1,4]
        for (i,key) in Pad.letters.enumerated() {
            let center = model.center(key)
            let x = center.x-stroke.point.x, y = center.y-stroke.point.y
            var value = 1.83*x*x + 1.50*y*y
            if let motion = stroke.motion {
                // The observed finger, hand and relative reach all give soft
                // evidence. A missed key does not veto a plausible word.
                let mismatch = min(2,abs(motion.trace.finger-expected[i]))
                let wrongSide = (center.x >= 6.85) != motion.right
                let penalty = Double(mismatch)*0.92 + (wrongSide ? 1.18 : 0)
                let absolute = motion.trace.point.distance(center)
                let fallback = 1.50*absolute*absolute + 0.62 + motion.offset.distance(.zero)*0.94
                // A known finger/key pairing from the phrase or a correction
                // takes precedence over conventional touch-typing technique.
                let seen = Double(motion.knownKeys[key.id] ?? 0)
                let learned = min(0.45,seen*0.18) * motion.reliability
                value = min(value,fallback) + penalty*motion.fingerWeight/(1+2*seen) - learned
            } else if let f = stroke.finger, f != 0 {
                value += 0.13 * Double(min(2,abs(f-expected[i])))
            }
            // Competing contacts are separate modes, never averaged into a
            // phantom point between two hands.
            for guess in stroke.alternatives {
                let dx = center.x - guess.point.x, dy = center.y - guess.point.y
                value = min(value,Double(guess.penalty) + 1.83*dx*dx + 1.50*dy*dy)
            }
            results.append(Float(min(5.0,value)))
        }
        let baseline = results.min() ?? 0
        return results.map { $0-baseline }
    }

    func append(_ stroke: Strike, model: KeyModel, rank: Bool = true) {
        // Never issue output or insert a trailing space on a timer. Keep a
        // second hypothesis across a pause and compare both once more taps arrive.
        if stroke.pause >= 0.72, boundaryLikely, input.count >= 1, rank,
           !best.contains(" ") || suffix != nil {
            prefix = best
            let part = Predictor(language)
            part.remember(best)
            part.exemplars = exemplars
            suffix = part
        }
        if let suffix {
            var joined = stroke
            joined.pause = 0
            suffix.append(joined,model:model,rank:rank)
        }
        input.append(stroke)
        raw += stroke.raw
        let n = input.count
        let literal = raw.lowercased()
        let current = costs(stroke,model)
        observations.append(current)
        let nodes = language.nodes
        if lastCount == 0 {
            for i in nodes.indices { prior[i] = Float(nodes[i].depth)*2.88 }
        }
        let extra: Float = n >= 2 && input[n-2].raw == stroke.raw ? 1.95 : 2.95
        scratch[0] = prior[0]+extra
        var winners = [(Int,Float)]()
        var limit: Float = 11.8
        let literalID = language.index[literal]
        let hasMotion = input.contains { $0.motion != nil }
        let centers = Pad.letters.map { model.center($0) }
        // Integrate out a small common translation for each hand. Reaching
        // consistently to the right is likelier than several independent misses.
        // On well-aligned text the original edit path always remains available.
        func translatedCost(_ codes: [UInt8], cutoff:Float) -> Float {
            var leftX = 0.0, leftY = 0.0, rightX = 0.0, rightY = 0.0
            var left = 0.0, right = 0.0, total: Float = 0
            for j in 0..<n {
                let k = Int(codes[j]), c = centers[k], p = input[j].point
                let x = p.x-c.x, y = p.y-c.y
                let v = observations[j][k]
                total += v
                if total > cutoff + Float(n)*1.4 { return .infinity }
                // A better competing contact or a missing letter should not
                // bias the estimate for the rest of this hand.
                if x*x+y*y > 2.35 || 1.83*x*x+1.5*y*y > Double(v)+1.0 { continue }
                if c.x < 6.85 { leftX += x; leftY += y; left += 1 }
                else { rightX += x; rightY += y; right += 1 }
            }
            if hasMotion, n >= 2 {
                // Compare the observed path between contacts to the proposed
                // word, independent of where that word began on the table.
                var pathError = 0.0
                for j in 1..<n {
                    guard let a = input[j-1].motion, let b = input[j].motion,
                          b.trace.time-a.trace.time < 0.66 else { continue }
                    let prev = centers[Int(codes[j-1])], curr = centers[Int(codes[j])]
                    let dx = (b.point.x-a.point.x)-(curr.x-prev.x)
                    let dy = (b.point.y-a.point.y)-(curr.y-prev.y)
                    let d = min(2,dx*dx+dy*dy)
                    pathError += min(a.reliability,b.reliability)*(d-0.82)
                }
                total += Float(pathError*0.42)
            }
            let a = left > 1 ? (1.83*leftX*leftX + 1.50*leftY*leftY)/(left+1.65) : 0
            let b = right > 1 ? (1.83*rightX*rightX + 1.50*rightY*rightY)/(right+1.65) : 0
            return total - Float(a+b)
        }
        let mixedCase = raw.dropFirst().contains(where:\.isUppercase) && raw.uppercased() != raw
        for i in 1..<nodes.count {
            let node = nodes[i]
            let m = Int(node.depth)
            let parent = Int(node.parent)
            let code = Int(node.code)
            if m > n+3 || n > m+3 { scratch[i] = 90; continue }
            let missing:Float = code == Int(nodes[parent].code) && parent > 0 ? 2.08 : 2.88
            var score = min(prior[parent]+current[code],prior[i]+extra,scratch[parent]+missing)
            if let costs = stroke.precedingOmission, parent != 0 {
                let previous = nodes[parent]
                score = min(score, prior[Int(previous.parent)] + costs[Int(previous.code)] + current[code])
            }
            if n >= 2 && parent != 0 {
                let previous = nodes[parent]
                score = min(score,older[Int(previous.parent)] + lastCost[code] + current[Int(previous.code)] + 1.48)
            }
            scratch[i] = score
            guard rank, node.word >= 0, abs(n-m) <= 2 else { continue }
            let ordinal = Int(node.word)
            let word = language.words[ordinal]
            if m == n, n >= 2, score < limit+Float(n)*1.35+3.0 {
                score = min(score,translatedCost(word.codes,cutoff:limit+3))
            }
            if score >= limit+5 { continue }
            // A short word carries very little geometry. Temper corpus
            // frequency so rarer short words still have a chance.
            score += n <= 2 && m == n ? min(1.3,word.cost*0.68) : word.cost
            score -= next[ordinal] ?? 0
            if !familiar.isEmpty { score -= familiar[word.spelling] ?? 0 }
            if literalID == ordinal { score -= hasMotion ? 0.68 : 1.08 }
            if score >= limit { continue }
            let j = winners.firstIndex(where: { score < $0.1 }) ?? winners.count
            winners.insert((ordinal,score),at:j)
            if winners.count > 4 { winners.removeLast() }
            if winners.count == 4 { limit = winners[3].1 }
        }
        swap(&older,&prior); swap(&prior,&scratch)
        lastCost = current
        lastCount = n
        guard rank else { return }
        // Never substitute letters for a numeric token or a number added
        // to a known word. Digits are retained in the literal alternative.
        if raw.last?.isNumber == true {
            let stem = String(literal.dropLast())
            let relativeLetter = stroke.motion.map { $0.point.y >= 1.05 && $0.reliability > 0.55 } ?? false
            if stem.isEmpty || stem.allSatisfy({ $0.isNumber }) ||
                (!relativeLetter && (language.index[stem] != nil || stem.last?.isNumber == true)) {
                options = [raw]
                confident = false; personalized = false; boundaryLikely = false
                return
            }
        }
        let ceiling:Float = (n <= 2 ? 2.65 : min(8.0,3.65 + Float(n)*0.43)) + (hasMotion ? 0.7 : 0)
        let margin = winners.count > 1 ? winners[1].1-winners[0].1 : Float.infinity
        let first = winners.first
        let keepLiteral = mixedCase || n < 2 || (first?.1 ?? 100) > ceiling ||
            (literalID != nil && first?.0 != literalID && (margin < 0.68 || (next[first?.0 ?? -1] == nil && (!hasMotion || margin < 1.4)))) ||
            (literalID == nil && margin < 0.13 && (first?.1 ?? 100) > 3.6)
        func styled(_ word:String) -> String {
            if raw.uppercased() == raw && raw.contains(where: { $0.isUppercase }) { return word.uppercased() }
            if raw.first?.isUppercase == true { return word.prefix(1).uppercased()+word.dropFirst() }
            return word
        }
        let separated = mixedCase ? nil : language.separated(literal).map(styled)
        let phrase = !mixedCase && keepLiteral ? language.phrase(literal).map(styled) : nil
        let single = keepLiteral ? raw : (first.map { styled(language.words[$0.0].spelling) } ?? raw)
        let example = mixedCase ? nil : matchExample(literalID != nil)
        let split: String?
        if let suffix, suffix.boundaryLikely, !mixedCase, literalID == nil,
           !prefix.isEmpty, prefix.count + suffix.best.count < 29,
           (single == raw || language.index[single.lowercased()] == nil ||
               (first?.1 ?? 100) > 2.65 || suffix.input.count > 2) {
            split = prefix + " " + suffix.best
        } else { split = nil }
        let winner = (example?.1 == true ? example?.0 : nil) ?? split ?? separated ?? phrase ?? single
        personalized = example?.1 == true
        boundaryLikely = !mixedCase && (literalID != nil || personalized || separated != nil || split != nil || phrase != nil ||
            (first != nil && !keepLiteral && margin >= 0.45 && (first?.1 ?? 100) <= ceiling-0.25))
        confident = boundaryLikely && first != nil && (margin >= 0.8 || winner == raw && literalID != nil) && !mixedCase
        options = [winner]
        if winner != raw { options.append(raw) }
        if let option = example?.0, !options.contains(option) { options.append(option) }
        if !options.contains(single), options.count < 3 { options.append(single) }
        for item in winners where options.count < 3 && item.1 < ceiling+1.2 && n >= 2 {
            let text = styled(language.words[item.0].spelling)
            if !options.contains(text) { options.append(text) }
        }
    }
}
