import Foundation

// Standalone offline test. Optionally pipe mono f32le PCM to stdin and pass its sample rate.
// No microphone or authorization APIs are called.
@main
struct ImpactTest {
    static func main() throws {
        for rate in [44_100.0, 48_000.0] {
            func detections(_ sample: (Double) -> Double) -> [Double] {
                var detector = ImpactDetector(sampleRate: rate)
                var hits = [Double]()
                for index in 0..<Int(rate) {
                    let t = Double(index) / rate
                    if let impact = detector.process(Float(sample(t)), at: t + 30) {
                        precondition((0.061...0.069).contains(t + 30 - impact))
                        hits.append(impact - 30)
                    }
                }
                return hits
            }
            precondition(detections { _ in 0 }.isEmpty)
            for hz in [80.0, 120, 180, 240, 350, 520, 1000] {
                let tone = detections { t in
                    t < 0.2 ? 0 : 0.03 * sin(2 * .pi * hz * (t - 0.2))
                }
                precondition(tone.isEmpty, "Detected sustained tone at \(hz) Hz: \(tone)")
            }
            let treble = detections { t in
                let x = t - 0.2
                return x < 0 ? 0 : 0.1 * exp(-100 * x) * sin(2 * .pi * 5000 * x)
            }
            precondition(treble.isEmpty)
            let expected = [0.2, 0.3, 0.45, 0.85]
            let hits = detections { t in
                var y = 0.0005 * sin(2 * .pi * 50 * t)
                for onset in expected where t >= onset {
                    let x = t - onset
                    let thump = sin(2 * .pi * 170 * x) + sin(2 * .pi * 370 * x)
                    y += 0.045 * exp(-70 * x) * thump
                }
                return y
            }
            precondition(hits.count == expected.count, "Unexpected impact count: \(hits)")
            for (hit, onset) in zip(hits, expected) { precondition(abs(hit - onset) < 0.020) }
            print("Passed silence, steady tones, treble click and four impacts at \(Int(rate)) Hz.")
        }
        guard CommandLine.arguments.count == 2, let rate = Double(CommandLine.arguments[1]) else { return }
        var detector = ImpactDetector(sampleRate: rate)
        var samples = 0, count = 0
        var chunk = Data()
        while let data = try FileHandle.standardInput.read(upToCount: 4096), !data.isEmpty {
            chunk.append(data)
            let bytes = chunk.count - chunk.count % 4
            chunk.withUnsafeBytes { raw in
                for offset in stride(from: 0, to: bytes, by: 4) {
                    let sample = raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
                    if let t = detector.process(sample, at: Double(samples) / rate) {
                        print(String(format: "%.3f", t), terminator: " ")
                        count += 1
                    }
                    samples += 1
                }
            }
            chunk.removeFirst(bytes)
        }
        precondition(samples > 0 && chunk.isEmpty, "Expected mono f32le samples")
        print("\n\(count) candidates over \(Double(samples) / rate) seconds at \(Int(rate)) Hz.")
    }
}
