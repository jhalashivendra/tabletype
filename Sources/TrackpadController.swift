import AppKit
import SwiftUI

protocol TrackpadCamera: AnyObject {
    var onFrame: ((HandFrame) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func start(deviceID: String?)
    func stop()
}
extension HandCamera: TrackpadCamera {}

protocol TrackpadPointer {
    func send(_ action: TrackpadAction) -> String?
    func release()
}
extension TrackpadOutput: TrackpadPointer {}

/// An independent practice surface. This path never posts macOS events.
struct TrackpadPractice {
    var cursor = CGPoint(x:0.38,y:0.55)
    var puck = CGPoint(x:0.68,y:0.42)
    var offset = CGPoint.zero
    var clicks = 0
    var dragging = false

    mutating func apply(_ action: TrackpadAction) {
        switch action {
        case let .move(dx,dy):
            cursor.x = min(0.975,max(0.025,cursor.x+dx/1550))
            cursor.y = min(0.95,max(0.05,cursor.y+dy/950))
            if dragging { puck = cursor }
        case let .scroll(x,y):
            offset.x += x
            offset.y += y
        case .click:
            clicks += 1
            puck = cursor
        case .down:
            dragging = true
            puck = cursor
        case .up:
            dragging = false
        }
    }
}

final class TrackpadController: ObservableObject {
    @Published var selected = false
    @Published private(set) var running = false
    @Published private(set) var live = false
    @Published private(set) var frame: HandFrame?
    @Published private(set) var gesture = TrackpadMotion.Gesture.waiting
    @Published private(set) var practice = TrackpadPractice()
    @Published var error = ""
    @Published var requestingAccess = false
    @Published var settings = false {
        didSet { if settings { pause() } }
    }
    @Published var speed = 1.0
    @Published var mirror = true { didSet { pause() } }
    @Published var invertY = false { didSet { pause() } }
    @Published var deviceID = ""
    @Published var devices: [(id:String,name:String)] = []
    var stateDidChange: (() -> Void)?

    private var motion = TrackpadMotion()
    private let camera: TrackpadCamera
    private let output: TrackpadPointer
    private let access: () -> Bool
    private let prompt: () -> Void
    private var watchdog: Timer?
    private var lastFrame = -Double.infinity

    init(camera: TrackpadCamera = HandCamera(), output: TrackpadPointer = TrackpadOutput(),
         access: @escaping () -> Bool = { TypingOutput.hasAccess },
         prompt: @escaping () -> Void = TypingOutput.requestAccess) {
        self.camera = camera
        self.output = output
        self.access = access
        self.prompt = prompt
        camera.onFrame = { [weak self] frame in
            self?.receive(frame,now:ProcessInfo.processInfo.systemUptime)
        }
        camera.onError = { [weak self] message in self?.fail(message) }
    }

    var steady: Bool { motion.steady }
    var holdingAim: Bool {
        steady || gesture == .closing || gesture == .pinching || gesture == .dragReady
    }

    var stateLabel: String {
        if !running { return "Camera off" }
        return live ? "Controlling Mac" : "Trackpad practice"
    }

    func toggle() {
        if running { stop(); return }
        error = ""
        settings = false
        if live && !access() { live = false; requestingAccess = true }
        running = true
        stateDidChange?()
        // A stalled camera can leave the button down without a loss frame.
        let timer = Timer(timeInterval:0.10,repeats:true) { [weak self] _ in
            self?.checkTimeout(now:ProcessInfo.processInfo.systemUptime)
        }
        watchdog = timer
        RunLoop.main.add(timer,forMode:.common)
        camera.start(deviceID:deviceID.isEmpty ? nil : deviceID)
    }

    func checkTimeout(now: Double) {
        if running && frame != nil && now-lastFrame > 0.30 {
            pause()
            frame = nil
        }
    }

    private func pause() {
        _ = motion.reset()
        output.release()
        practice.dragging = false
        gesture = .waiting
    }

    func stop() {
        running = false
        watchdog?.invalidate()
        watchdog = nil
        pause()
        camera.stop()
        frame = nil
        live = false
        requestingAccess = false
        settings = false
        stateDidChange?()
    }

    private func fail(_ message: String) {
        guard running else { return }
        error = message
        stop()
    }

    func setLive(_ value: Bool, request: Bool = true) {
        pause()
        requestingAccess = value && !access()
        live = value && !requestingAccess
        if requestingAccess && request { prompt() }
        stateDidChange?()
    }

    func resetPractice() {
        pause()
        practice = TrackpadPractice()
    }

    func receive(_ next: HandFrame, now: Double) {
        guard running else { return }
        if live && !access() {
            setLive(false)
            requestingAccess = true
        }
        guard abs(now-next.timestamp) <= 0.30 else {
            pause()
            frame = nil
            return
        }
        frame = next
        lastFrame = now
        guard !settings else { return }
        let size = CGSize(width:next.image.width,height:next.image.height)
        let actions = motion.update(next.points,time:next.timestamp,size:size,
                                    mirror:mirror,invertY:invertY,speed:speed)
        gesture = motion.gesture
        for action in actions {
            if live {
                if let problem = output.send(action) { fail(problem); return }
            } else {
                practice.apply(action)
            }
        }
    }

    deinit {
        watchdog?.invalidate()
        output.release()
        camera.stop()
    }
}
