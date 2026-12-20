import Foundation
import CoreGraphics

extension CGPoint {
    func distance(_ p: CGPoint) -> Double { hypot(x - p.x, y - p.y) }
    func scaled(_ size: CGSize) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
    func blended(_ p: CGPoint, _ weight: Double) -> CGPoint {
        CGPoint(x: x + (p.x - x) * weight, y: y + (p.y - y) * weight)
    }
}

/// Perspective transform between a 15 x 5 keyboard and a quadrilateral in
/// preview coordinates. Vertices follow the layout, independent of camera angle.
struct Plane: Codable, Equatable {
    static let laptop = Plane(corners: [
        CGPoint(x: 0.045, y: 0.94), CGPoint(x: 0.955, y: 0.94),
        CGPoint(x: 0.852, y: 0.55), CGPoint(x: 0.148, y: 0.55)
    ])
    var corners: [CGPoint]  // number row left, Delete, right arrow, fn
    mutating func flipRows() { corners = [corners[3], corners[2], corners[1], corners[0]] }

    var valid: Bool {
        guard corners.count == 4, corners.allSatisfy({ (-2...3).contains($0.x) && (-2...3).contains($0.y) }) else { return false }
        let turns = (0..<4).map { i -> Double in
            let a = corners[i], b = corners[(i+1)%4], c = corners[(i+2)%4]
            return (b.x-a.x)*(c.y-b.y) - (b.y-a.y)*(c.x-b.x)
        }
        return turns.allSatisfy { $0 > 0.002 } || turns.allSatisfy { $0 < -0.002 }
    }

    struct Transform {
        let a,b,c,d,e,f,g,h: Double
        init(_ p: [CGPoint]) {
            let dx1 = p[1].x - p[2].x, dx2 = p[3].x - p[2].x
            let dy1 = p[1].y - p[2].y, dy2 = p[3].y - p[2].y
            let dx3 = p[0].x - p[1].x + p[2].x - p[3].x
            let dy3 = p[0].y - p[1].y + p[2].y - p[3].y
            let det = dx1*dy2 - dx2*dy1
            g = (dx3*dy2 - dx2*dy3)/det
            h = (dx1*dy3 - dx3*dy1)/det
            a = (1+g)*p[1].x - p[0].x
            b = (1+h)*p[3].x - p[0].x
            c = p[0].x
            d = (1+g)*p[1].y - p[0].y
            e = (1+h)*p[3].y - p[0].y
            f = p[0].y
        }
        func screen(_ p: CGPoint) -> CGPoint {
            let u = p.x/15, v = p.y/5, z = 1+g*u+h*v
            return CGPoint(x:(a*u+b*v+c)/z, y:(d*u+e*v+f)/z)
        }
        func keyboard(_ p: CGPoint) -> CGPoint? {
            let aa = a-g*p.x, bb = b-h*p.x, dd = d-g*p.y, ee = e-h*p.y
            let det = aa*ee - bb*dd
            guard abs(det) > 1e-8 else { return nil }
            let x = p.x-c, y = p.y-f
            return CGPoint(x:15*(x*ee-bb*y)/det, y:5*(aa*y-x*dd)/det)
        }
    }
    var transform: Transform { Transform(corners) }
    func pitch(in size: CGSize) -> Double {
        let t = transform
        return max(8,t.screen(CGPoint(x: 7, y: 2.5)).scaled(size).distance(t.screen(CGPoint(x: 8, y: 2.5)).scaled(size)))
    }
}

/// US Mac notebook typing block in units of one key pitch.
struct Pad: Identifiable {
    let id: Int
    let rect: CGRect
    let normal: String
    let symbol: String
    var center: CGPoint { CGPoint(x:rect.midX, y:rect.midY) }
    var letter: Bool { normal.count == 1 && normal.first?.isLetter == true }
    var printable: Bool { normal.utf8.count == 1 }
    var caption: String {
        switch normal {
        case " ": return "space"
        case "⌫": return "delete"
        case "⇥": return "tab"
        case "⇪": return "caps lock"
        case "↩": return "return"
        case "⇧": return "shift"
        case "⌘": return "command"
        case "⌥": return "option"
        case "⌃": return "control"
        default: return normal
        }
    }
    static let all: [Pad] = {
        var keys = [Pad]()
        func put(_ x: Double, _ y: Double, _ w: Double, _ text: String, _ sym: String? = nil, height: Double = 1) {
            keys.append(Pad(id:keys.count,rect:CGRect(x:x,y:y,width:w,height:height),
                            normal:text,symbol:sym ?? text.uppercased()))
        }
        func row(_ x:Double,_ y:Double,_ text:String,_ shifted:String) {
            for (i,pair) in zip(text,shifted).enumerated() {
                put(x+Double(i),y,1,String(pair.0),String(pair.1))
            }
        }
        row(0,0,"\u{60}1234567890-=","~!@#$%^&*()_+")
        put(13,0,2,"⌫")
        put(0,1,1.5,"⇥")
        row(1.5,1,"qwertyuiop[]","QWERTYUIOP{}")
        put(13.5,1,1.5,"\\","|")
        put(0,2,1.75,"⇪")
        row(1.75,2,"asdfghjkl;'","ASDFGHJKL:\"")
        put(12.75,2,2.25,"↩")
        put(0,3,2.25,"⇧")
        row(2.25,3,"zxcvbnm,./","ZXCVBNM<>?")
        put(12.25,3,2.75,"⇧")
        put(0,4,1.15,"fn")
        put(1.15,4,1.15,"⌃")
        put(2.3,4,1.15,"⌥")
        put(3.45,4,1.3,"⌘")
        put(4.75,4,5.5," ")
        put(10.25,4,1.1,"⌘")
        put(11.35,4,1.05,"⌥")
        put(12.4,4.5,0.85,"←",height:0.5)
        put(13.25,4,0.9,"↑",height:0.5)
        put(13.25,4.5,0.9,"↓",height:0.5)
        put(14.15,4.5,0.85,"→",height:0.5)
        return keys
    }()
    static let letters = all.filter(\.letter).sorted { $0.normal < $1.normal }
    static let space = all.first { $0.normal == " " }!.id
}

struct Layer {
    var shift = false
    var caps = false
    func label(_ pad: Pad) -> String {
        if !pad.printable { return pad.normal }
        if pad.letter { return (caps != shift) ? pad.symbol : pad.normal }
        return shift ? pad.symbol : pad.normal
    }
    mutating func press(_ id: Int) -> String? {
        let pad = Pad.all[id]
        switch pad.normal {
        case "⇧": shift.toggle(); return nil
        case "⇪": caps.toggle(); return nil
        default:
            let text = label(pad)
            if pad.printable { shift = false }
            return text
        }
    }
}

/// Secondary contacts from other fingers or nearby frames in the same tap.
/// Their likelihood penalty is measured relative to the strongest contact.
struct Alternative {
    let point: CGPoint
    let penalty: Float
}

/// During a session, confident word matches teach a small residual bias per
/// letter. No typing, model updates or coordinates are persisted to disk.
struct KeyModel {
    private var biases: [Int:CGPoint] = [:]
    private var global = CGPoint.zero
    private var side = [CGPoint.zero, CGPoint.zero]
    mutating func observe(key:Pad, location:CGPoint, confirmed:Bool = false) {
        let dx = location.x-key.center.x, dy = location.y-key.center.y
        guard key.letter, hypot(dx,dy) < (confirmed ? 1.68 : 0.93) else { return }
        let delta = CGPoint(x:dx, y:dy)
        global = global.blended(delta,0.05)
        let hand = key.center.x < 6.85 ? 0 : 1
        side[hand] = side[hand].blended(delta,confirmed ? 0.25 : 0.09)
        biases[key.id] = (biases[key.id] ?? .zero).blended(delta,confirmed ? 0.54 : 0.25)
    }
    func center(_ key: Pad) -> CGPoint {
        let p = key.center
        guard key.letter else { return p }
        let shared = global.blended(side[p.x < 6.85 ? 0 : 1],0.7)
        let d = shared.blended(biases[key.id] ?? shared,0.6)
        return CGPoint(x:p.x+max(-0.31,min(0.31,d.x)), y:p.y+max(-0.31,min(0.31,d.y)))
    }
    func classify(_ p: CGPoint) -> Int? {
        guard (-0.09...15.09).contains(p.x), (-0.09...5.09).contains(p.y) else { return nil }
        // Keep the entire printed number row available, including the lower
        // edges of the staggered keys where QWERTY is nearly as close.
        if p.y < 1, (1..<11).contains(p.x) { return Int(p.x) }
        var result: Int?
        var best = 0.87
        for key in Pad.all {
            let c = center(key)
            let x = max(0,abs(p.x-c.x)-(key.rect.width-1)/2)
            let y = max(0,abs(p.y-c.y)-(key.rect.height-1)/2)
            let score = x*x + y*y
            if score < best { best = score; result = key.id }
        }
        return result
    }
}
