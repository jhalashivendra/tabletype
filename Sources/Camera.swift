import AVFoundation
import CoreImage
import Vision

struct HandPoint {
    let hand: Int
    let finger: Int  // 0 = thumb … 4 = little finger
    let tip: CGPoint
    let base: CGPoint
    let confidence: Double
    var dip: CGPoint? = nil
    var pip: CGPoint? = nil
}

struct HandFrame {
    let image: CGImage
    let points: [HandPoint]
    let timestamp: Double
}

// Control and callbacks run on the main thread. Each start gets its own
// delegate so a delayed permission response or frame cannot revive a stopped run.
final class HandCamera {
    var onFrame: ((HandFrame) -> Void)?
    var onError: ((String) -> Void)?
    private let queue = DispatchQueue(label: "TableType.camera", qos: .userInitiated)
    private var active: CaptureRun?

    static func devices() -> [(id: String, name: String)] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video, position: .unspecified
        ).devices.map { ($0.uniqueID, $0.localizedName) }
    }

    static func detect(in image: CGImage) throws -> [HandPoint] {
        try HandTracker().detect(VNImageRequestHandler(cgImage: image, orientation: .up), at: 0)
    }

    func start(deviceID: String?) {
        stop()
        let run = CaptureRun()
        active = run
        run.frameHandler = { [weak self, weak run] frame in
            guard let self, let run, self.active === run else { return }
            self.onFrame?(frame)
        }
        run.errorHandler = { [weak self, weak run] message in
            guard let self, let run, self.active === run else { return }
            self.stop()
            self.onError?(message)
        }

        let begin: (Bool) -> Void = { [weak self, weak run] granted in
            guard let self, let run, self.active === run else { return }
            guard granted else {
                run.errorHandler("Allow camera access for TableType in System Settings → Privacy & Security → Camera, then try again.")
                return
            }
            let queue = self.queue
            queue.async { run.open(deviceID, on: queue) }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: begin(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { begin(granted) }
            }
        case .restricted: run.errorHandler("Camera access is restricted on this Mac.")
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

private final class CaptureRun: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var frameHandler: (HandFrame) -> Void = { _ in }
    var errorHandler: (String) -> Void = { _ in }
    private var session: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []
    private lazy var tracker = HandTracker()
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private let delivery = DispatchSemaphore(value: 1)
    private var consecutiveErrors = 0
    private let cancellation = NSLock()
    private var stopped = false

    func cancel() { cancellation.withLock { stopped = true } }
    private var cancelled: Bool { cancellation.withLock { stopped } }

    private func fail(_ message: String) {
        DispatchQueue.main.async { [weak self] in self?.errorHandler(message) }
    }

    func open(_ deviceID: String?, on queue: DispatchQueue) {
        guard !cancelled else { return }
        let device: AVCaptureDevice?
        if let deviceID {
            device = AVCaptureDevice(uniqueID: deviceID)
        } else {
            device = AVCaptureDevice.default(for: .video)
        }
        guard let device, device.hasMediaType(.video), device.isConnected else {
            return fail("Camera unavailable. Connect a camera or choose another one.")
        }
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: device)
        } catch {
            return fail("Couldn’t open \(device.localizedName). \(error.localizedDescription)")
        }
        let session = AVCaptureSession()
        guard session.canAddInput(input) else { return fail("This camera cannot be used for video.") }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { return fail("Couldn’t receive video from this camera.") }
        session.addOutput(output)
        let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                       kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                       kCVPixelFormatType_32BGRA]
        if let format = formats.first(where: { output.availableVideoPixelFormatTypes.contains($0) }) {
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
        }
        if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        output.setSampleBufferDelegate(self, queue: queue)
        self.session = session
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                self?.fail(error?.localizedDescription ?? "Camera stopped. Please try again.")
            },
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
                self?.fail("Camera interrupted. Try starting it again.")
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) { [weak self] _ in
                self?.fail("Camera disconnected. Reconnect it or choose another camera.")
            }
        ]
        if !cancelled { session.startRunning() }
    }

    func close() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        guard let session else { return }
        for case let output as AVCaptureVideoDataOutput in session.outputs {
            output.setSampleBufferDelegate(nil, queue: nil)
        }
        session.stopRunning()
        self.session = nil
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        // Bound both the capture backlog and the number of images waiting on the UI.
        guard !cancelled, session != nil, let pixel = CMSampleBufferGetImageBuffer(sample),
              delivery.wait(timeout: .now()) == .success else { return }
        autoreleasepool {
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            let time = session?.synchronizationClock.map {
                CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()).seconds
            } ?? pts.seconds
            let now = ProcessInfo.processInfo.systemUptime
            let timestamp = abs(time - now) < 0.5 ? time : now
            do {
                let request = VNImageRequestHandler(cvPixelBuffer: pixel, orientation: .up)
                let points = try tracker.detect(request, at: timestamp)
                let preview = CIImage(cvPixelBuffer: pixel)
                guard let image = context.createCGImage(preview, from: preview.extent) else {
                    delivery.signal()
                    return fail("Couldn’t display the camera image.")
                }
                let frame = HandFrame(image: image, points: points, timestamp: timestamp)
                consecutiveErrors = 0
                DispatchQueue.main.async { [self] in
                    defer { delivery.signal() }
                    frameHandler(frame)
                }
            } catch {
                delivery.signal()
                consecutiveErrors += 1
                if consecutiveErrors == 3 {
                    fail("Hand tracking failed. \(error.localizedDescription)")
                }
            }
        }
    }
}

final class HandTracker {
    private typealias Joint = VNHumanHandPoseObservation.JointName
    private static let fingers: [(tip: Joint, base: Joint, fallback: Joint, distal: Joint)] = [
        (.thumbTip, .thumbMP, .thumbCMC, .thumbIP),
        (.indexTip, .indexMCP, .indexPIP, .indexDIP),
        (.middleTip, .middleMCP, .middlePIP, .middleDIP),
        (.ringTip, .ringMCP, .ringPIP, .ringDIP),
        (.littleTip, .littleMCP, .littlePIP, .littleDIP)
    ]
    private let request = VNDetectHumanHandPoseRequest()
    private var last: [Int: (center: CGPoint, time: Double)] = [:]

    init() { request.maximumHandCount = 2 }

    func detect(_ handler: VNImageRequestHandler, at time: Double) throws -> [HandPoint] {
        try handler.perform([request])
        var hands: [(center: CGPoint, fingers: [(Int, CGPoint, CGPoint, Double, CGPoint?, CGPoint?)])] = []
        for observation in request.results ?? [] {
            let joints = try observation.recognizedPoints(.all)
            func valid(_ key: Joint) -> VNRecognizedPoint? {
                guard let point = joints[key], point.confidence >= 0.3,
                      (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
                return point
            }
            func position(_ p: VNRecognizedPoint) -> CGPoint { CGPoint(x: p.x, y: 1 - p.y) }
            var fingers: [(Int, CGPoint, CGPoint, Double, CGPoint?, CGPoint?)] = []
            var bases: [CGPoint] = []
            for (number, keys) in Self.fingers.enumerated() {
                guard let base = valid(keys.base) ?? valid(keys.fallback) else { continue }
                bases.append(position(base))
                guard let tip = valid(keys.tip) else { continue }
                fingers.append((number, position(tip), position(base), Double(min(tip.confidence, base.confidence)),
                                valid(keys.distal).map(position), valid(keys.fallback).map(position)))
            }
            guard !bases.isEmpty else { continue }
            let count = CGFloat(bases.count)
            let center = CGPoint(x: bases.reduce(0) { $0 + $1.x } / count,
                                 y: bases.reduce(0) { $0 + $1.y } / count)
            hands.append((center, fingers))
        }
        guard !hands.isEmpty else { return [] }
        // Score the two possible assignments globally. New tracks start in
        // image order, while short occlusions preserve the previous palm IDs.
        func cost(_ firstID: Int) -> CGFloat {
            var total: CGFloat = 0
            for (i, hand) in hands.enumerated() {
                let id = i == 0 ? firstID : 1 - firstID
                if let old = last[id], time - old.time < 0.6 {
                    total += hypot(hand.center.x - old.center.x, hand.center.y - old.center.y)
                } else {
                    total += 0.25 + 0.1 * abs(hand.center.x - CGFloat(id))
                }
            }
            return total
        }
        let firstID = cost(0) <= cost(1) ? 0 : 1
        var result: [HandPoint] = []
        for (i, hand) in hands.enumerated() {
            let id = i == 0 ? firstID : 1 - firstID
            last[id] = (hand.center, time)
            for (finger, tip, base, confidence, dip, pip) in hand.fingers {
                result.append(HandPoint(hand: id, finger: finger, tip: tip, base: base, confidence: confidence, dip: dip, pip: pip))
            }
        }
        return result
    }
}
