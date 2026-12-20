import AppKit

/// Construct real Quartz events, but send them only to an in-memory recorder.
@main struct TrackpadOutputTest {
    static func main() {
        var allowed = false
        var cursor: CGPoint? = CGPoint(x:10,y:20)
        var events = [CGEvent]()
        let displays = [
            CGRect(x:0,y:0,width:100,height:100),
            CGRect(x:-100,y:10,width:100,height:60),
            CGRect(x:0,y:-100,width:100,height:100)
        ]
        let output = TrackpadOutput(allowed:{ allowed }, location:{ cursor }, displays:{ displays }) {
            events.append($0)
            cursor = $0.location
        }
        func send(_ action: TrackpadAction) {
            precondition(output.send(action) == nil)
        }
        precondition(output.send(.click) != nil && events.isEmpty)
        allowed = true
        send(.move(-20,5))
        precondition(cursor == CGPoint(x:-10,y:25))
        precondition(events.last?.type == .mouseMoved)
        precondition(events.last?.getIntegerValueField(.mouseEventDeltaX) == -20)
        send(.move(-100,80))
        precondition(cursor == CGPoint(x:-100,y:69))
        send(.move(120,-90))
        precondition(cursor == CGPoint(x:20,y:-21))
        cursor = CGPoint(x:50,y:55)
        send(.move(2,-1))
        precondition(cursor == CGPoint(x:52,y:54))

        events.removeAll()
        send(.click)
        precondition(events.map(\.type) == [.leftMouseDown,.leftMouseUp])
        precondition(events.allSatisfy { $0.location == cursor && $0.getIntegerValueField(.mouseEventClickState) == 1 })
        events.removeAll()
        send(.down)
        send(.down)
        send(.click)
        send(.move(5,-10))
        send(.up)
        output.release()
        send(.up)
        precondition(events.map(\.type) == [.leftMouseDown,.leftMouseDragged,.leftMouseUp])
        precondition(events.last?.location == CGPoint(x:57,y:44))
        events.removeAll()
        send(.scroll(-4,12))
        precondition(events.first?.type == .scrollWheel)
        precondition(events.first?.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 12)
        precondition(events.first?.getIntegerValueField(.scrollWheelEventPointDeltaAxis2) == -4)
        send(.scroll(0,0.3))
        precondition(events.count == 1)
        send(.scroll(0,0.3))
        precondition(events.last?.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 1)
        precondition(output.send(.scroll(.infinity,0)) != nil)

        events.removeAll()
        send(.down)
        allowed = false
        precondition(output.send(.move(1,1)) != nil)
        output.release()
        precondition(events.map(\.type) == [.leftMouseDown,.leftMouseUp])
        events.removeAll()
        allowed = true
        send(.down)
        cursor = nil
        precondition(output.send(.move(1,1)) != nil)
        precondition(events.map(\.type) == [.leftMouseDown,.leftMouseUp])
        print("PASS     Trackpad displays, clicks, drag cleanup, pixel scrolling and permission changes")
    }
}
