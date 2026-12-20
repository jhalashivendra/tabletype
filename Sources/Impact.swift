import AVFoundation

/// Streaming detector. Only filter state and 85 ms of energy totals survive a sample.
/// The result is a possible desk impact, never a key on its own.
struct ImpactDetector {
    private struct Filter {
        let b0, b1, a1, a2: Double
        private var z1 = 0.0, z2 = 0.0

        // Second-order Butterworth section, direct form II transposed.
        init(_ hz: Double, rate: Double, highPass: Bool) {
            let k = tan(.pi * hz / rate)
            let d = 1 + sqrt(2.0) * k + k * k
            b0 = (highPass ? 1 : k * k) / d
            b1 = (highPass ? -2 : 2) * b0
            a1 = 2 * (k * k - 1) / d
            a2 = (1 - sqrt(2.0) * k + k * k) / d
        }

        mutating func apply(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b0 * x - a2 * y
            return y
        }
    }

    private struct Energy {
        var full = 0.0, desk = 0.0, attack = 0.0
    }

    private var rumbleCut, trebleCut, attackCut: Filter
    private let hop: Int
    private let seconds: Double
    private var history = Array(repeating: Energy(), count: 17)
    private var partial = Energy()
    private var count = 0, windows = 0, cursor = 0
    private var last = -Double.infinity

    init(sampleRate: Double) {
        precondition(sampleRate.isFinite && sampleRate >= 8000)
        hop = Int((sampleRate * 0.005).rounded())
        seconds = Double(hop) / sampleRate
        rumbleCut = Filter(80, rate: sampleRate, highPass: true)
        trebleCut = Filter(620, rate: sampleRate, highPass: false)
        attackCut = Filter(250, rate: sampleRate, highPass: true)
    }

    /// Supply consecutive mono PCM samples and their times in seconds.
    mutating func process(_ sample: Float, at time: Double) -> Double? {
        let x = sample.isFinite ? Double(sample) : 0
        let desk = trebleCut.apply(rumbleCut.apply(x))
        let attack = attackCut.apply(desk)
        partial.full += x * x
        partial.desk += desk * desk
        partial.attack += attack * attack
        count += 1
        guard count == hop else { return nil }
        history[cursor] = partial
        cursor = (cursor + 1) % history.count
        windows += 1
        count = 0
        partial = Energy()

        // Check a 10 ms attack against the 20 ms preceding it and its decay.
        // Report the estimated contact, about 10 ms before the resonant peak.
        let timestamp = time - 13 * seconds
        guard windows >= history.count, timestamp - last >= 0.070 else { return nil }
        func window(_ i: Int) -> Energy { history[(cursor + i) % history.count] }
        func pair(_ i: Int) -> Double { window(i).attack + window(i + 1).attack }
        let peak = pair(6)
        guard peak > Double(hop * 2) * 0.0006 * 0.0006,
              pair(0) + pair(2) < peak * 0.76,
              pair(13) + pair(15) < peak * 0.98 else { return nil }
        for i in 3...9 where pair(i) > peak { return nil }

        // Reject treble clicks and require an audible low-frequency thump.
        var low = 0.0, total = 0.0
        for i in 5...8 {
            low += window(i).desk
            total += window(i).full
        }
        guard low > Double(hop * 4) * 0.0013 * 0.0013,
              low > total * 0.36, peak > low * 0.03 else { return nil }
        last = timestamp
        return timestamp
    }
}

/// Idle until start() is explicitly called. All public calls and callbacks are on main.
final class ImpactSensor {
    var onImpact: ((Double) -> Void)?
    var onError: ((String) -> Void)?
    private let queue = DispatchQueue(label: "TableType.impact", qos: .userInitiated)
    private var active: MicrophoneRun?

    func start() {
        precondition(Thread.isMainThread)
        guard active == nil else { return }
        let run = MicrophoneRun()
        active = run
        run.impact = { [weak self, weak run] time in
            guard let self, let run, self.active === run else { return }
            self.onImpact?(time)
        }
        run.failure = { [weak self, weak run] message in
            guard let self, let run, self.active === run else { return }
            self.stop()
            self.onError?(message)
        }
        let begin: (Bool) -> Void = { [weak self, weak run] granted in
            guard let self, let run, self.active === run else { return }
            guard granted else {
                run.failure("Allow microphone access in System Settings → Privacy & Security → Microphone to use desk sounds.")
                return
            }
            self.queue.async { run.open() }
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: begin(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { begin(granted) }
            }
        default: begin(false)
        }
    }

    func stop() {
        guard let run = active else { return }
        active = nil
        run.cancel()
        queue.async { run.close() }
    }

    deinit { stop() }
}

private final class MicrophoneRun {
    var impact: (Double) -> Void = { _ in }
    var failure: (String) -> Void = { _ in }
    private let lock = NSLock()
    private var stopped = false
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?

    func cancel() { lock.withLock { stopped = true } }
    private var cancelled: Bool { lock.withLock { stopped } }

    private func fail(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.failure(message) }
    }

    // Only the serial control queue installs or removes an audio tap.
    func open() {
        guard !cancelled else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let hardware = input.inputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0 else {
            return fail("Microphone unavailable. Choose a microphone in Sound settings.")
        }
        let format = input.outputFormat(forBus: 0)
        let rate = format.sampleRate
        guard format.channelCount > 0, rate.isFinite, rate >= 8000,
              format.commonFormat == .pcmFormatFloat32 else {
            return fail("No usable microphone input. Choose a microphone in Sound settings.")
        }
        guard !cancelled else { return }
        self.engine = engine
        var detector = ImpactDetector(sampleRate: rate)
        var expectedStart: Double?
        input.installTap(onBus: 0, bufferSize: 512, format: nil) { [weak self] buffer, when in
            guard let self, !self.cancelled else { return }
            guard buffer.format.sampleRate == rate, let samples = buffer.floatChannelData?[0] else {
                return self.fail("Microphone format changed. Restart desk sound detection.")
            }
            let frames = Int(buffer.frameLength)
            let step = buffer.stride
            let start = when.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: when.hostTime)
                : ProcessInfo.processInfo.systemUptime - Double(frames) / rate
            // A discontinuity should never be interpreted as a sudden attack.
            if let expectedStart, abs(start - expectedStart) > 0.025 {
                detector = ImpactDetector(sampleRate: rate)
            }
            expectedStart = start + Double(frames) / rate
            // Consume the tap's memory in place. Only timestamps leave this callback.
            for i in 0..<frames {
                let time = start + Double(i) / rate
                if let hit = detector.process(samples[i * step], at: time) {
                    DispatchQueue.main.async { [weak self] in self?.impact(hit) }
                }
            }
        }
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            self?.fail("Audio input changed. Restart desk sound detection.")
        }
        guard !cancelled else { return }
        do {
            try engine.start()
        } catch {
            close()
            fail("Couldn’t start the microphone. \(error.localizedDescription)")
        }
    }

    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }
}
