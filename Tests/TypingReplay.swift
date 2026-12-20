import AVFoundation
import Vision

private struct ReplayError: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

private struct Options {
    var video: URL?
    var rotation = 0.0
    var csv: URL?, times: URL?, impacts: URL?
    var width = 1280, height = 720
    var sensitivity: Double?
    var trace = false
    var seedOnly = false
    var reference: String?

    init(_ args: ArraySlice<String>) throws {
        var args = args.makeIterator()
        while let flag = args.next() {
            func value() throws -> String {
                guard let next = args.next() else { throw ReplayError("Missing value for \(flag)") }
                return next
            }
            switch flag {
            case "--rotate":
                switch try value() {
                case "left": rotation = -.pi / 2
                case "right": rotation = .pi / 2
                case "180": rotation = .pi
                default: throw ReplayError("Expected --rotate left, right or 180.")
                }
            case "--landmarks": csv = URL(fileURLWithPath: try value())
            case "--times": times = URL(fileURLWithPath: try value())
            case "--impacts": impacts = URL(fileURLWithPath: try value())
            case "--size":
                let size = try value().split(separator: "x")
                guard size.count == 2, let w = Int(size[0]), let h = Int(size[1]),
                      (1...8192).contains(w), (1...8192).contains(h) else {
                    throw ReplayError("Expected WIDTHxHEIGHT in pixels.")
                }
                width = w; height = h
            case "--reference": reference = try value()
            case "--trace": trace = true
            case "--seed-only": seedOnly = true
            case "--sensitivity":
                guard let s = Double(try value()), (0...1).contains(s) else {
                    throw ReplayError("Sensitivity must be between 0 and 1.")
                }
                sensitivity = s
            default:
                guard !flag.hasPrefix("-"), video == nil else { throw ReplayError("Unexpected option \(flag)") }
                video = URL(fileURLWithPath: flag)
            }
        }
        if video != nil {
            guard csv == nil, times == nil, impacts == nil else {
                throw ReplayError("Use either a movie or cached tracking data.")
            }
        } else if csv == nil || times == nil || rotation != 0 {
            throw ReplayError("Specify a movie, or --landmarks and --times. Rotate only movies.")
        }
    }
}

private struct Impact {
    let time: Double
    let available: Double
}

private func number(_ x: Double) -> String { String(format: "%.3f", x) }

// Decode the asset tracks independently. Both use the original PTS timeline.
// Keep only candidate timestamps after processing audio, including the instant
// at which the detector made each decision to avoid giving it future evidence.
private func reader(_ asset: AVAsset, track: AVAssetTrack, settings: [String: Any]) throws
    -> (AVAssetReader, AVAssetReaderTrackOutput) {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw ReplayError("Unsupported media format.") }
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? ReplayError("Cannot start media reader.") }
    return (reader, output)
}

private func audio(_ asset: AVAsset, track: AVAssetTrack) throws -> [Impact] {
    let (reader, output) = try reader(asset, track: track, settings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false
    ])
    var result = [Impact]()
    var detector: ImpactDetector?
    var rate = 0.0, next = -Double.infinity
    while let buffer = output.copyNextSampleBuffer() {
        guard buffer.numSamples > 0 else { continue }
        try autoreleasepool {
            let start = buffer.presentationTimeStamp.seconds
            guard start.isFinite, let block = buffer.dataBuffer, let desc = buffer.formatDescription,
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee,
                  format.mSampleRate >= 8000, format.mChannelsPerFrame > 0 else {
                throw ReplayError("Invalid audio stream.")
            }
            if rate != format.mSampleRate || abs(next - start) > 0.025 {
                rate = format.mSampleRate
                detector = ImpactDetector(sampleRate: rate)
            }
            let channels = Int(format.mChannelsPerFrame)
            let count = buffer.numSamples * channels
            var pcm = [Float](repeating: 0, count: count)
            let status = pcm.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            guard status == noErr else { throw ReplayError("Cannot decode audio samples.") }
            for i in 0..<buffer.numSamples {
                let t = start + Double(i) / rate
                // Match ImpactSensor's first input channel, including for stereo recordings.
                if let hit = detector?.process(pcm[i * channels], at: t) {
                    result.append(Impact(time: hit, available: t))
                }
            }
            next = start + Double(buffer.numSamples) / rate
        }
    }
    guard reader.status == .completed else { throw reader.error ?? ReplayError("Audio decode failed.") }
    print("Audio channel 1 at \(Int(rate)) Hz")
    return result
}

// Track matrices are in top-left coordinates. Compose any requested rotation
// with the file orientation before giving each original pixel buffer to Vision.
private func orientation(_ transform: CGAffineTransform) -> CGImagePropertyOrientation {
    let mirrored = transform.a * transform.d < transform.b * transform.c
    let quarter = Int((atan2(transform.b, transform.a) * 2 / .pi).rounded())
    let normal: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
    let flipped: [CGImagePropertyOrientation] = [.downMirrored, .leftMirrored, .upMirrored, .rightMirrored]
    return (mirrored ? flipped : normal)[(quarter + 4) % 4]
}

// Controller uses only the preview dimensions. Avoid retaining or rendering
// decoded pixels once the same HandTracker used by the camera has read them.
private func blank(_ width: Int, _ height: Int) throws -> CGImage {
    guard let image = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)?.makeImage()
    else { throw ReplayError("Invalid image dimensions.") }
    return image
}

@MainActor private func video(_ asset: AVAsset, track: AVAssetTrack, rotation: Double, replay: Replay) async throws {
    let transform = try await track.load(.preferredTransform)
    let angle = orientation(transform.concatenating(CGAffineTransform(rotationAngle: rotation)))
    let (reader, output) = try reader(asset, track: track, settings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ])
    let tracker = HandTracker()
    var image: CGImage?
    while let buffer = output.copyNextSampleBuffer() {
        try autoreleasepool {
            let time = buffer.presentationTimeStamp.seconds
            guard let pixel = buffer.imageBuffer else { throw ReplayError("Could not decode a video frame.") }
            let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
            let (width, height) = angle.rawValue >= 5 ? (h,w) : (w,h)
            if image?.width != width || image?.height != height {
                image = try blank(width, height)
            }
            let handler = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: angle)
            let points = try tracker.detect(handler, at: time)
            try replay.feed(HandFrame(image: image!, points: points, timestamp: time))
        }
    }
    guard reader.status == .completed else { throw reader.error ?? ReplayError("Video decode failed.") }
}

private func lines(_ url: URL) throws -> [Substring] {
    try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
}

private func impactFile(_ url: URL) throws -> [Impact] {
    // Accept plain timestamps and the numeric line of the standalone ImpactTest report.
    var values = [Double]()
    for row in try lines(url) {
        let fields = row.split(whereSeparator: \.isWhitespace)
        let times = fields.compactMap { Double($0) }
        if times.count == fields.count { values += times }
        else if !row.hasPrefix("Passed ") && !row.contains(" candidates over ") {
            throw ReplayError("Expected numeric timestamps in the impacts file.")
        }
    }
    guard values.allSatisfy(\.isFinite), values == values.sorted() else {
        throw ReplayError("Impact timestamps must be finite and ordered.")
    }
    return values.map { Impact(time: $0, available: $0 + 0.065) }
}

private func cached(_ options: Options, replay: Replay) throws {
    let times = try lines(options.times!)
    let rows = try lines(options.csv!)
    guard times.count == rows.count else { throw ReplayError("Frame and timestamp counts differ.") }
    let image = try blank(options.width, options.height)
    for (index, row) in rows.enumerated() {
        let fields = row.split(separator: ",", omittingEmptySubsequences: false)
        let step = (fields.count - 1).isMultiple(of: 11) ? 11 : 7
        let values = fields.compactMap { Double($0) }
        let invalid = ReplayError("Invalid data at frame \(index).")
        guard let time = Double(times[index]), values.count == fields.count,
              values.allSatisfy(\.isFinite), values.first == Double(index),
              (fields.count - 1).isMultiple(of: step), fields.count <= 1 + step * 10 else { throw invalid }
        func point(_ j: Int) -> CGPoint {
            CGPoint(x: values[j], y: values[j+1])
        }
        func optional(_ j: Int) -> CGPoint? {
            step == 11 && values[j] >= 0 && values[j+1] >= 0 ? point(j) : nil
        }
        var points = [HandPoint]()
        for i in stride(from: 1, to: values.count, by: step) {
            guard let hand = Int(exactly: values[i]), let finger = Int(exactly: values[i+1]),
                  (0...1).contains(hand), (0...4).contains(finger),
                  values[(i+2)...(i+6)].allSatisfy({ (0...1).contains($0) }) else { throw invalid }
            points.append(HandPoint(hand: hand, finger: finger, tip: point(i+2), base: point(i+4),
                                    confidence: values[i+6], dip: optional(i+7), pip: optional(i+9)))
        }
        try replay.feed(HandFrame(image: image, points: points, timestamp: time))
    }
}

private func distance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
    var row = Array(0...b.count)
    for (i, u) in a.enumerated() {
        var diagonal = row[0]
        row[0] = i + 1
        for (j, v) in b.enumerated() {
            let above = row[j+1]
            row[j+1] = min(row[j] + 1, above + 1, diagonal + (u == v ? 0 : 1))
            diagonal = above
        }
    }
    return row[b.count]
}

private func normalized(_ text: String) -> String {
    text.lowercased().filter { $0.isLetter || $0.isNumber || $0.isWhitespace }
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private func report(_ output: String, against reference: String) {
    func score<T: Equatable>(_ expected: [T], _ actual: [T]) -> String {
        let edits = distance(expected, actual)
        guard !expected.isEmpty else { return "\(edits) edits against empty input" }
        let percent = String(format: "%.1f%%", 100 * Double(edits) / Double(expected.count))
        return "\(edits)/\(expected.count) (\(percent))"
    }
    let a = normalized(reference), b = normalized(output)
    print("  Character errors \(score(Array(reference), Array(output)))")
    print("  Normalized character errors \(score(Array(a), Array(b)))")
    print("  Normalized word errors \(score(a.split(separator: " "), b.split(separator: " ")))")
}

private final class Run {
    let controller: Controller
    var events = [(Contact, Double)]()
    var locked: Double?

    init(sound: Bool, predictive: Bool, language: Language, sensitivity: Double?) {
        controller = Controller(test: true, language: language,
            check: { fatalError("Replay must never request a live field.") },
            output: { _ in fatalError("Replay must never post text.") })
        // Only feed recorded frames. toggle(), setSound() and changeLive()
        // start real services and must never be called from the replay.
        controller.running = true
        controller.sound = sound
        controller.predictive = predictive
        if let sensitivity { controller.sensitivity = sensitivity }
        controller.onContact = { [weak self] in self?.events.append(($0, $1)) }
    }

    func show(_ options: Options) {
        let c = controller
        let name = (c.sound ? "Sound + motion" : "Motion") + (c.predictive ? ", predictive" : ", raw")
        let times = events.map { e, t in number(t) + " " + Pad.all[e.key].caption }
        print("\n\(name) • \(c.contacts) contacts • layout at \(locked.map(number) ?? "unavailable")")
        print("  Detected at frame times \(times.joined(separator: " | "))")
        if options.trace {
            for (event, t) in events {
                print("  \(number(t)) hand \(event.hand ?? -1) finger \(event.finger ?? -1) " +
                      "x \(number(event.location.x)) y \(number(event.location.y)) " +
                      "strength \(number(event.strength)) \(Pad.all[event.key].caption)")
            }
        }
        // Never inject a final Space or select a suggestion using the reference.
        if !c.layoutLocked {
            print("  No setup lock. Include the setup phrase or pass --seed-only for older recordings.")
            return
        }
        let visible = c.practice + c.candidate
        print("  Practice \(c.practice.debugDescription) • pending \(c.candidate.debugDescription)")
        if let reference = options.reference { report(visible, against: reference) }
    }
}

private final class Replay {
    let hits: [Impact]
    var next = 0, count = 0, hands = 0
    var previous = -Double.infinity
    let runs: [Run]
    let seedOnly: Bool

    init(language: Language, hits: [Impact]?, options: Options) {
        seedOnly = options.seedOnly
        self.hits = hits ?? []
        runs = (hits == nil ? [false] : [false, true]).flatMap { sound in
            [false, true].map { Run(sound: sound, predictive: $0, language: language, sensitivity: options.sensitivity) }
        }
    }

    func feed(_ frame: HandFrame) throws {
        guard frame.timestamp.isFinite, frame.timestamp > previous else {
            throw ReplayError("Expected strictly increasing frame times at frame \(count).")
        }
        if count == 0 { print("Image size \(frame.image.width)x\(frame.image.height)") }
        previous = frame.timestamp
        count += 1
        if !frame.points.isEmpty { hands += 1 }
        while next < hits.count && hits[next].available <= frame.timestamp {
            for run in runs where run.controller.sound { run.controller.feedImpact(hits[next].time) }
            next += 1
        }
        for run in runs {
            run.controller.receive(frame)
            if seedOnly && !run.controller.layoutLocked, let plane = run.controller.plane {
                run.controller.useTestLayout(plane)
            }
            if run.locked == nil, run.controller.layoutLocked { run.locked = frame.timestamp }
        }
    }

    func finish(_ options: Options) throws {
        guard count > 0 else { throw ReplayError("No video frames.") }
        if seedOnly { print("Historical replay only. The initial hand estimate is frozen without a setup phrase.") }
        let first = runs[0].controller
        print("\(count) frames, hands in \(hands), mirrored \(first.mirror), sensitivity \(first.sensitivity)")
        if runs.count > 2 {
            print("\(hits.count) acoustic candidates, \(next) available by last frame")
            print(hits.map { number($0.time) }.joined(separator: " "))
        } else { print("No audio supplied. Evaluating motion only.") }
        if options.reference != nil {
            print("Scoring practice plus pending suggestion. Normalization lowercases letters, keeps digits,")
            print("drops punctuation and symbols, and collapses whitespace. All scores use Levenshtein distance.")
        }
        for run in runs { run.show(options) }
    }
}

@main struct TypingReplay {
    @MainActor static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count >= 3 else { throw ReplayError("Use ./replay.sh --help for usage.") }
            let options = try Options(args.dropFirst(2))
            let language = Language(folder: URL(fileURLWithPath: args[1]))
            guard !language.words.isEmpty else { throw ReplayError("Missing language resources.") }
            let replay: Replay
            if let url = options.video {
                let asset = AVURLAsset(url: url)
                guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                    throw ReplayError("No video track.")
                }
                let sound = try await asset.loadTracks(withMediaType: .audio).first
                let hits = try sound.map { try audio(asset, track: $0) }
                replay = Replay(language: language, hits: hits, options: options)
                try await video(asset, track: track, rotation: options.rotation, replay: replay)
            } else {
                replay = Replay(language: language, hits: try options.impacts.map(impactFile), options: options)
                try cached(options, replay: replay)
            }
            try replay.finish(options)
        } catch {
            print("Replay failed. \(error)")
            exit(1)
        }
    }
}
