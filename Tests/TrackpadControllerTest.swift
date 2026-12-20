import Foundation
import CoreGraphics

/// Drive the controller on a synthetic clock without a camera or system events.
@main struct TrackpadControllerTest {
    private final class Camera: TrackpadCamera {
        var onFrame: ((HandFrame) -> Void)?
        var onError: ((String) -> Void)?
        var device: String?
        var active = false
        func start(deviceID: String?) { device = deviceID; active = true }
        func stop() { active = false }
    }

    private final class Pointer: TrackpadPointer {
        var sent = [TrackpadAction]()
        var held = false
        var error: String?
        func send(_ action: TrackpadAction) -> String? {
            if let error { return error }
            sent.append(action)
            if action == .down { held = true }
            if action == .up { held = false }
            return nil
        }
        func release() {
            if held { sent.append(.up); held = false }
        }
    }

    static func main() {
        let camera = Camera(), pointer = Pointer()
        var allowed = false, prompts = 0
        let pad = TrackpadController(camera:camera,output:pointer,
                                     access:{ allowed },prompt:{ prompts += 1 })
        let image = CGContext(data:nil,width:16,height:9,bitsPerComponent:8,bytesPerRow:0,
                              space:CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
        var time = 1.0
        func feed(_ count: Int, closed: Bool = false, lag: Double = 0, shift: Double = 0) {
            let index = HandPoint(hand:0,finger:1,tip:CGPoint(x:0.5+shift,y:0.4),base:CGPoint(x:0.5+shift,y:0.6),confidence:1)
            let thumb = HandPoint(hand:0,finger:0,tip:CGPoint(x:(closed ? 0.49 : 0.4)+shift,y:0.4),
                                  base:CGPoint(x:0.4,y:0.6),confidence:1)
            for _ in 0..<count {
                time += 0.04
                pad.receive(HandFrame(image:image,points:[index,thumb],timestamp:time-lag),now:time)
            }
        }
        func drag() {
            feed(5)
            feed(12,closed:true)
            precondition(!pointer.held && pad.gesture == .dragReady)
            feed(1,closed:true,shift:0.02)
            precondition(pointer.held && pad.gesture == .dragging)
        }

        pad.deviceID = "test"
        pad.toggle()
        precondition(camera.active && camera.device == "test" && pad.running && !pad.live)
        camera.onFrame?(HandFrame(image:image,points:[],timestamp:ProcessInfo.processInfo.systemUptime))
        precondition(pad.frame != nil)
        feed(5)
        feed(3,closed:true)
        feed(1)
        precondition(pad.practice.clicks == 1 && pointer.sent.isEmpty && prompts == 0)
        pad.setLive(true)
        pad.setLive(true,request:false)
        precondition(pad.requestingAccess && !pad.live && prompts == 1)
        allowed = true
        pad.setLive(true,request:false)
        precondition(pad.live && !pad.requestingAccess)
        drag()
        pad.checkTimeout(now:time+0.1)
        precondition(pointer.held)
        pad.checkTimeout(now:time+0.5)
        precondition(pointer.sent.count == 3 && pointer.sent.first == .down && pointer.sent.last == .up)
        precondition(pad.frame == nil && pad.gesture == .waiting)
        time += 0.5
        drag()
        time += 0.5
        feed(1,closed:true,lag:0.5)
        precondition(!pointer.held && pad.frame == nil)
        drag()
        pad.settings = true
        feed(5)
        feed(12,closed:true)
        precondition(!pointer.held && pad.gesture == .waiting)
        pad.settings = false
        drag()
        allowed = false
        feed(1,closed:true)
        precondition(!pointer.held && !pad.live && pad.requestingAccess && prompts == 1)
        allowed = true
        pad.setLive(true)
        drag()
        pad.toggle()
        precondition(!pad.running && !pad.live && !pointer.held && !camera.active)
        camera.onFrame?(HandFrame(image:image,points:[],timestamp:ProcessInfo.processInfo.systemUptime))
        camera.onError?("Late error")
        precondition(pad.frame == nil && pad.error.isEmpty && !pad.running)

        pad.setLive(true)
        allowed = false
        pad.toggle()
        precondition(pad.running && !pad.live && pad.requestingAccess)
        allowed = true
        pad.setLive(true)
        drag()
        camera.onError?("Camera disconnected")
        precondition(!pointer.held && !camera.active && pad.error == "Camera disconnected")
        pad.toggle()
        precondition(pad.error.isEmpty && !pad.live)
        pad.setLive(true)
        pointer.error = "Pointer unavailable"
        feed(5)
        feed(3,closed:true)
        feed(1)
        precondition(!pad.running && !camera.active && pad.error == pointer.error)
        print("PASS     Trackpad practice, live access, drag timeout, stale frames, stop and errors")
    }
}
