import Foundation
import CoreGraphics

@main
struct PhraseFitTest {
    static let points = PhraseFit.targets.map(\.center)

    // The typing area need not start on the provisional keyboard. Exercise
    // opposite hand biases, unequal pitches, broad offsets and uneven reaches.
    static func shiftedDesks() {
        let reference = Plane(corners:[CGPoint(x:0.29,y:0.66), CGPoint(x:0.71,y:0.66),
                                       CGPoint(x:0.7,y:0.34), CGPoint(x:0.3,y:0.34)])
        var digits = 0, attempts = 0
        for i in 0..<48 {
            let t = Double(i)
            let tx = 4*sin(2.34*t), ty = 2.6*cos(5.87*t), angle = 0.28*sin(2.89*t)
            let dx = 1 + 0.3*sin(3.2*t), dy = 1 + 0.3*cos(4.8*t)
            func desk(_ p: CGPoint) -> CGPoint {
                let side = p.x < 6.75 ? -1.0 : 1.0
                let x = (p.x-7.5)*dx + side*0.18*cos(5.4*t)
                let y = (p.y-2.5)*dy + side*0.32*sin(3.1*t)
                return CGPoint(x:7.5 + tx + x*cos(angle)-y*sin(angle),
                               y:2.5 + ty + x*sin(angle)+y*cos(angle))
            }
            var taps = [CGPoint]()
            for (j,p) in points.enumerated() {
                var hit = desk(p)
                hit.x += 0.12*sin(Double(j)*5.96+t)
                hit.y += 0.18*cos(Double(j)*2.15+t)
                if p.y > 4 { hit.x += 1.7*sin(Double(j)*1.87+t) }
                taps.append(hit)
                if i < 6 { precondition(PhraseFit.progress(contacts:taps) == j+1) }
                if j < 16 {
                    let partial = PhraseFit.estimate(seed:reference, contacts:taps)
                    precondition((partial?.coverage ?? 0) <= j+1, "A prefix finished early")
                }
            }
            guard let fit = PhraseFit.estimate(seed:reference, contacts:taps) else {
                fatalError("Did not find the shifted phrase for pose \(i)")
            }
            precondition(fit.coverage == 17 && fit.matches >= 14)
            precondition(fit.alignmentPairs.count == fit.matches)
            precondition(fit.alignmentPairs.allSatisfy { $0.observation == $0.target })
            for key in Pad.all where key.normal.first?.isNumber == true {
                let p = reference.transform.screen(desk(key.center))
                let measured = fit.plane.transform.keyboard(p)!
                if KeyModel().classify(measured) == key.id { digits += 1 }
                attempts += 1
            }
        }
        precondition(digits * 100 >= attempts * 97)
        print("PASS     48 displaced typing areas with uneven hand reach, \(digits)/\(attempts) number keys")
    }

    static func main() {
        precondition(PhraseFit.phrase == "hey, how are you?" && points.count == 17)
        precondition(PhraseFit.targets[3].normal == "," && PhraseFit.targets[16].normal == "/")
        for i in 0...points.count {
            let partial = Array(points.prefix(i))
            precondition(PhraseFit.progress(contacts: partial) == i)
            let result = PhraseFit.estimate(seed: .laptop, contacts: partial)
            if i < 16 { precondition(result == nil) }
            if i == 16 { precondition(result?.coverage == 16) }
        }
        shiftedDesks()
        var reverse = Plane.laptop
        reverse.flipRows()
        let slanted = Plane(corners: [CGPoint(x: 0.21, y: 0.19), CGPoint(x: 0.83, y: 0.35),
                                       CGPoint(x: 0.91, y: 0.94), CGPoint(x: 0.04, y: 0.78)])
        let keys = KeyModel()
        var checks = 0
        var worst = 0.0
        for seed in [Plane.laptop, reverse, slanted] {
            guard let exact = PhraseFit.estimate(seed: seed, contacts: points) else {
                fatalError("Missed a clean phrase")
            }
            precondition(exact.coverage == 17 && exact.matches == 17)
            for (p,q) in zip(seed.corners, exact.plane.corners) { precondition(p.distance(q) < 1e-8) }
            for step in -4...4 {
                // Each sample varies origin, orientation, pitch, depth and
                // finger position along Space, but preserves camera perspective.
                let phase = Double(step)
                let angle = phase * 0.031
                func actual(_ p: CGPoint) -> CGPoint {
                    let dx = (p.x - 7.5) * (1 + phase * 0.029)
                    let dy = (p.y - 2.5) * (1 - phase * 0.037)
                    return CGPoint(x: 7.5 + 0.21*phase + dx*cos(angle) - dy*sin(angle),
                                   y: 2.5 - 0.092*phase + dx*sin(angle) + dy*cos(angle))
                }
                for missed in [-1,1,3,4,5,8,9,11,15] {
                    var contacts = [CGPoint]()
                    for (i, point) in points.enumerated() where i != missed {
                        var p = point
                        if PhraseFit.targets[i].id == Pad.space { p.x += i == 8 ? 1.8 : -2.1 }
                        var hit = actual(p)
                        hit.x += 0.14*sin(phase + Double(i)*1.8)
                        hit.y += 0.15*cos(phase + Double(i)*1.2)
                        if i == 12 { contacts.append(CGPoint(x: 0.25, y: 3.25)) }
                        contacts.append(hit)
                        if i == 6 { contacts.append(hit) }
                    }
                    guard let fit = PhraseFit.estimate(seed: seed, contacts: contacts) else {
                        fatalError("Missing noisy phrase, step \(step), omission \(missed)")
                    }
                    precondition(fit.coverage == 17 && fit.matches >= 14)
                    for key in Pad.all where key.normal.first?.isNumber == true {
                        let expected = seed.transform.screen(actual(key.center))
                        let registered = fit.plane.transform.keyboard(expected)!
                        let error = registered.distance(key.center)
                        worst = max(error,worst)
                        precondition(keys.classify(registered) == key.id,
                                     "Misplaced \(key.normal), step \(step), omission \(missed), error \(error)")
                        checks += 1
                    }
                }
            }
        }

        let bad = [Array(repeating: CGPoint(x: 7.25,y: 2.5),count: 17),
                   points.map { CGPoint(x: $0.x,y: 1.5) },
                   points.map { CGPoint(x: 7,y: $0.y) },
                   points.map { CGPoint(x: 15 - $0.x,y: $0.y) },
                   Array(points.reversed()),
                   Array(points.prefix(13)) + Array(points.prefix(4)),
                   Array(points.prefix(9)) + Array(points.suffix(5)) + Array(points.suffix(4)),
                   points + [CGPoint(x:0,y:4.5)],
                   Array(points.prefix(9)) + Array(points.prefix(8))]
        for taps in bad {
            precondition(PhraseFit.estimate(seed: .laptop, contacts: taps) == nil)
        }
        precondition(PhraseFit.estimate(seed: .laptop, contacts: points + [CGPoint(x: Double.nan, y: 1)]) == nil)
        precondition(PhraseFit.estimate(seed: Plane(corners: []), contacts: points) == nil)
        print(String(format: "PASS     Phrase calibration, omissions, repeats and outliers. %d number keys, max error %.3f pitches", checks,worst))
    }
}
