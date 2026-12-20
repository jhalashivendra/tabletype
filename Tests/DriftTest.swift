import Foundation

// Synthetic contacts, downstream of camera and tap detection. Every mode gets
// the same positions and timestamps, with fresh state for each sentence.
@main struct DriftTest {
    private static let sentences = [
        "bring the fresh bread", "turn down the radio",
        "please open the window", "pack a warm coat",
        "meet me after lunch", "save the last page",
        "send a short note", "finish your coffee first"
    ]
    private enum Trial: String, CaseIterable {
        case clean, lateral, vertical, bothAxes, substitutions
        case missingSpace, noSpaces, noSpacesFast, insideWordPause
    }
    private static let fingers = ["rfvtgb", "edc", "wsx", "qaz", "yhnujm", "ik", "ol", "p"]

    private static func replay(_ text: String, _ trial: Trial, _ prediction: Bool,
                               _ language: Language, _ seed: Int) -> String {
        let c = Controller(test: true, language: language, check: { fatalError("Live check") },
                           output: { _ in fatalError("Live output") })
        c.running = true
        c.useTestLayout(.laptop)
        c.predictive = prediction
        let model = KeyModel()
        var t = 10.0, number = 0
        let words = text.split(separator: " ")
        for (index, word) in words.enumerated() {
            for (position, letter) in word.enumerated() {
                let slot = fingers.firstIndex { $0.contains(letter) }!
                let hand = slot / 4, finger = 1 + slot % 4
                let key = Pad.letters.first { $0.normal == String(letter) }!
                var point = key.center
                // Opposed hand offsets in key widths. Alternate directions by
                // sentence and add a small, deterministic, bounded wobble.
                let side = (hand + seed).isMultiple(of: 2) ? 1.0 : -1.0
                let phase = Double(number + seed * 31)
                if trial == .lateral || trial == .bothAxes {
                    point.x += 0.44 * side + 0.13 * sin(phase * 1.7)
                }
                if trial == .vertical || trial == .bothAxes {
                    point.y += 0.44 * side + 0.13 * cos(phase * 2.3)
                }
                if trial == .substitutions && (number + seed) % 9 == 3 {
                    // Replace one in nine contacts with a real adjacent letter.
                    let delta = hand == 0 ? 1.0 : -1.0
                    point.x += delta
                    precondition(Pad.letters.contains { $0.center == point })
                }
                if position > 0 {
                    t += trial == .insideWordPause && word.count >= 5 && position == word.count / 2
                        ? 0.90 : 0.15
                }
                let id = model.classify(point)!
                c.press(Contact(key: id, location: point, strength: 1, finger: finger, hand: hand), time: t)
                number += 1
            }
            let last = index == words.count - 1
            let omit = trial == .noSpaces || trial == .noSpacesFast || (trial == .missingSpace && index == 0)
            // One final Space commits the last word in every condition.
            if !omit || last {
                c.press(Contact(key: Pad.space, location: Pad.all[Pad.space].center, strength: 1,
                                finger: 0, hand: 1), time: t + 0.15)
            }
            t += trial == .noSpacesFast ? 0.15 : 0.90
        }
        precondition(!c.live && !c.sound && c.literal.isEmpty)
        return c.practice.hasSuffix(" ") ? String(c.practice.dropLast()) : c.practice
    }

    private static func edits<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            let old = row
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                row[j+1] = min(old[j+1] + 1, row[j] + 1, old[j] + (x == y ? 0 : 1))
            }
        }
        return row[b.count]
    }

    static func main() {
        let language = Language(folder: URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources"))
        precondition(!language.words.isEmpty, "Pass the Resources directory as the first argument")
        let letters = sentences.reduce(0) { $0 + $1.count }
        let words = sentences.reduce(0) { $0 + $1.split(separator: " ").count }
        print("Synthetic Practice contacts, 150 ms letter spacing, 900 ms word gaps unless fast")
        print("Condition | raw then predictive | exact sentences, character edits, word edits")
        for trial in Trial.allCases {
            var scores = [String]()
            for prediction in [false, true] {
                var exact = 0, chars = 0, tokens = 0
                for (seed, label) in sentences.enumerated() {
                    let result = replay(label, trial, prediction, language, seed)
                    if result == label { exact += 1 }
                    chars += edits(Array(label), Array(result))
                    tokens += edits(label.split(separator: " "), result.split(separator: " "))
                    if CommandLine.arguments.contains("--trace"), prediction && result != label {
                        print("  \(trial.rawValue) \(label.debugDescription) -> \(result.debugDescription)")
                    }
                }
                if !prediction {
                    if trial == .clean || trial == .insideWordPause { precondition(chars == 0) }
                    if trial == .missingSpace { precondition(chars == sentences.count) }
                    if trial == .noSpaces || trial == .noSpacesFast { precondition(chars == words - sentences.count) }
                }
                scores.append("\(exact)/\(sentences.count), \(chars)/\(letters), \(tokens)/\(words)")
            }
            print("\(trial.rawValue) | \(scores.joined(separator: " | "))")
        }
    }
}
