import AppKit

/// Relative motion starts from the actual pointer, so the physical mouse
/// and camera can take turns. All coordinates here use Quartz's top-left origin.
final class TrackpadOutput {
    private let allowed: () -> Bool
    private let location: () -> CGPoint?
    private let displays: () -> [CGRect]
    private let post: (CGEvent) -> Void
    private var pendingUp: CGEvent?
    private var scrollRemainder = CGPoint.zero
    private lazy var source: CGEventSource? = {
        let source = CGEventSource(stateID:.privateState)
        source?.localEventsSuppressionInterval = 0
        return source
    }()

    init(allowed: @escaping () -> Bool = { TypingOutput.hasAccess },
         location: @escaping () -> CGPoint? = { CGEvent(source:nil)?.location },
         displays: @escaping () -> [CGRect] = TrackpadOutput.screenBounds,
         post: @escaping (CGEvent) -> Void = { $0.post(tap:.cghidEventTap) }) {
        self.allowed = allowed
        self.location = location
        self.displays = displays
        self.post = post
    }

    private static func screenBounds() -> [CGRect] {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { return [] }
        return screens.map {
            let frame = $0.frame
            return CGRect(x:frame.minX,y:top-frame.maxY,width:frame.width,height:frame.height)
        }
    }

    // Project onto the nearest display, keeping the pointer out of gaps
    // caused by monitors of different heights or offsets.
    private func destination(_ p: CGPoint) -> CGPoint? {
        func distance(_ q: CGPoint) -> Double { hypot(q.x-p.x,q.y-p.y) }
        return displays().map { r in
            CGPoint(x:min(max(p.x,r.minX),r.maxX-1),y:min(max(p.y,r.minY),r.maxY-1))
        }.min { distance($0) < distance($1) }
    }

    func send(_ action: TrackpadAction) -> String? {
        precondition(Thread.isMainThread)
        guard allowed() else {
            release()
            return "Allow TableType in Accessibility settings."
        }
        guard let p = location() else {
            release()
            return "Couldn’t locate the pointer."
        }
        let error = "Couldn’t create a pointer event."
        func mouse(_ type: CGEventType, _ point: CGPoint) -> CGEvent? {
            let event = CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:point,mouseButton:.left)
            event?.flags = []
            if type != .mouseMoved { event?.setIntegerValueField(.mouseEventClickState,value:1) }
            return event
        }
        switch action {
        case let .move(dx,dy):
            guard dx.isFinite, dy.isFinite,
                  let next = destination(CGPoint(x:p.x+dx,y:p.y+dy)),
                  let event = mouse(pendingUp == nil ? .mouseMoved : .leftMouseDragged,next) else {
                release()
                return error
            }
            event.setDoubleValueField(.mouseEventDeltaX,value:(next.x-p.x).rounded())
            event.setDoubleValueField(.mouseEventDeltaY,value:(next.y-p.y).rounded())
            pendingUp?.location = next
            post(event)
        case let .scroll(dx,dy):
            guard pendingUp == nil else { return nil }
            let x = dx + scrollRemainder.x, y = dy + scrollRemainder.y
            guard let h = Int32(exactly:x.rounded()), let v = Int32(exactly:y.rounded()) else { return error }
            scrollRemainder = CGPoint(x:x-Double(h),y:y-Double(v))
            guard h != 0 || v != 0 else { return nil }
            guard let event = CGEvent(scrollWheelEvent2Source:source,units:.pixel,wheelCount:2,
                                      wheel1:v,wheel2:h,wheel3:0) else { return error }
            event.location = p
            event.flags = []
            post(event)
        case .down, .click:
            guard pendingUp == nil else { return nil }
            // Reserve the matching up before posting down, even for a drag.
            guard let down = mouse(.leftMouseDown,p), let up = mouse(.leftMouseUp,p) else { return error }
            pendingUp = up
            post(down)
            if action == .click { release() }
        case .up: release()
        }
        return nil
    }

    func release() {
        scrollRemainder = .zero
        guard let up = pendingUp else { return }
        pendingUp = nil
        up.timestamp = DispatchTime.now().uptimeNanoseconds
        post(up)
    }

    deinit { release() }
}
