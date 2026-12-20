import SwiftUI

extension Color {
    static let amber = Color(red:1,green:0.745,blue:0.47)
    static let violet = Color(red:0.755,green:0.70,blue:1)
    static let ink = Color(red:0.054,green:0.053,blue:0.065)
    static let panel = Color(red:0.098,green:0.098,blue:0.115)
    static let soft = Color(red:0.70,green:0.70,blue:0.75)
    static let rim = Color.white.opacity(0.105)
    static let active = Color(red:0.53,green:0.92,blue:0.71)
    static let coral = Color(red:1,green:0.56,blue:0.53)
}

// The two light sources share their colors with the two hands in the live view.
struct DeskLight: View {
    @Environment(\.accessibilityReduceMotion) var still
    var body: some View {
        TimelineView(.animation(minimumInterval:1/15,paused:still)) { tick in
            let phase = still ? 0 : tick.date.timeIntervalSinceReferenceDate * 0.48
            Canvas { context,size in
                let w = size.width, h = size.height
                let bounds = Path(CGRect(origin:.zero,size:size))
                context.fill(bounds,with:.color(Color(red:0.076,green:0.071,blue:0.093)))
                for left in [true,false] {
                    let source = left ? Color(red:1,green:0.48,blue:0.19) : Color(red:0.48,green:0.38,blue:1)
                    let x:Double = left ? 0.22 : 0.8
                    let p = CGPoint(x:w*x,y:h*(0.42+0.05*sin(phase+x*4)))
                    context.fill(bounds,with:.radialGradient(Gradient(colors:[source.opacity(0.49),source.opacity(0.145),.clear]),center:p,startRadius:0,endRadius:w*0.42))
                }
                // Parametric wavefronts sweep behind the keys and fade at the horizon.
                for i in 0..<50 {
                    let t = Double(i)/49
                    let center = (t - 0.5)
                    var curve = Path()
                    let a = 0.47 + 0.06*sin(phase) + center*0.56
                    let b = 0.40 + 0.05*cos(phase) + center*0.61
                    curve.move(to:CGPoint(x:-3,y:h*a))
                    curve.addCurve(to:CGPoint(x:w*0.52,y:h*(0.52-center*0.38)),
                                   control1:CGPoint(x:w*0.14,y:h*(a+0.37-t*0.74)),
                                   control2:CGPoint(x:w*0.22,y:h*(-0.22+0.66*t)))
                    curve.addCurve(to:CGPoint(x:w+4,y:h*b),
                                   control1:CGPoint(x:w*0.75,y:h*(0.84-0.8*t)),
                                   control2:CGPoint(x:w*0.84,y:h*(b+0.36-t*0.7)))
                    let colors: [Color] = [.amber,.amber,.violet,.violet]
                    let opacity = 0.02 + 0.23*sin(.pi*t)
                    let gradient = Gradient(colors:colors.map { $0.opacity(opacity) })
                    context.stroke(curve,with:.linearGradient(gradient,startPoint:.zero,endPoint:CGPoint(x:w,y:0)),lineWidth:0.68)
                }
                let fade = Gradient(colors:[.black.opacity(0.24),.clear,.clear,Color.ink.opacity(0.72)])
                context.fill(bounds,with:.linearGradient(fade,startPoint:.zero,endPoint:CGPoint(x:0,y:h)))
            }
        }
        .accessibilityHidden(true)
    }
}

private func rounded(_ corners:[CGPoint], radius:Double) -> Path {
    var path = Path()
    path.move(to:corners[0].blended(corners[3],0.5))
    for i in 0..<4 {
        path.addRoundedCorner(corners[i],toward:corners[(i+1)%4],radius:radius)
    }
    path.closeSubpath()
    return path
}

private extension Path {
    mutating func addRoundedCorner(_ p: CGPoint,toward q:CGPoint,radius:Double) {
        addArc(tangent1End:p,tangent2End:q,radius:radius)
    }
}

/// The idle and floating views use the same physical key geometry as hit testing.
/// Camera-space labels remain upright, even when the table faces the camera.
struct Surface: View {
    @ObservedObject var app: Controller
    let overlay: Bool
    var idle = false

    var body: some View {
        Canvas { ctx, size in
            let map = app.plane?.transform
            let unit = size.width/15 * (idle ? 0.94 : 1)
            let tilt = idle ? 0.13 : 0.0
            func screen(_ x:Double, _ y:Double) -> CGPoint {
                if overlay, let map { return map.screen(CGPoint(x:x,y:y)).scaled(size) }
                let v = y/5
                let d = (1-tilt) / (1-tilt*v)
                return CGPoint(x:size.width*0.5+(x-7.5)*unit*d,y:(idle ? 14 : 0)+v*(size.height-(idle ? 32 : 0))*d)
            }
            func shape(_ rect:CGRect, _ r:Double) -> Path {
                rounded([screen(rect.minX,rect.minY),screen(rect.maxX,rect.minY),
                         screen(rect.maxX,rect.maxY),screen(rect.minX,rect.maxY)],radius:r)
            }
            func gradient(_ colors:[Color],_ bounds:CGRect) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:bounds.midX,y:bounds.minY),
                                endPoint:CGPoint(x:bounds.midX,y:bounds.maxY))
            }
            if idle {
                let slab = shape(CGRect(x:-0.19,y:-0.26,width:15.38,height:5.47),18)
                let rim = slab.offsetBy(dx:0,dy:6)
                ctx.fill(rim,with:.color(.black.opacity(0.9)))
                ctx.stroke(rim,with:.color(.white.opacity(0.19)),lineWidth:1)
                ctx.fill(slab,with:gradient([Color(white:0.255),Color(white:0.115),Color(white:0.14)],slab.boundingRect))
                ctx.stroke(slab,with:gradient([.white.opacity(0.57),.white.opacity(0.18)],slab.boundingRect),lineWidth:1)
            }
            let showKeys = idle || (!app.interpreting && (!overlay || map != nil))
            for pad in Pad.all where showKeys {
                let k = pad.rect
                let target = !idle && app.setupKey?.id == pad.id
                let on = target || (!app.settingUp && app.pressed == pad.id) || (pad.normal == "⇧" && app.layer.shift) || (pad.normal == "⇪" && app.layer.caps)
                let near = app.hovering.contains(pad.id)
                let home = idle && ["f","j"].contains(pad.normal)
                let accent:Color = k.midX < 6.8 ? .amber : .violet
                let inset = overlay ? 0.034 : 0.055
                let rect = k.insetBy(dx:inset,dy:inset)
                let rad = overlay ? 3 : min(9,unit*0.165,k.height*size.height/24)
                let top = shape(rect,rad)
                let b = top.boundingRect
                guard b.width >= 3,b.height >= 3 else { continue }
                if idle {
                    let depth = top.offsetBy(dx:0,dy:2.5)
                    ctx.stroke(depth,with:.color(.black.opacity(0.96)),lineWidth:3.0)
                    ctx.fill(depth,with:.color(home ? accent.opacity(0.68) : .black.opacity(0.93)))
                    if home {
                        ctx.drawLayer { layer in
                            layer.addFilter(.blur(radius:10))
                            layer.fill(top,with:.color(accent))
                        }
                    }
                    let standard: [Color] = [.init(white:0.244),.init(white:0.165),.init(white:0.182)]
                    let special: [Color] = [.init(white:0.179),.init(white:0.119),.init(white:0.139)]
                    let colors = home ? [accent.mixWhite,accent] : (pad.printable ? standard : special)
                    ctx.fill(top,with:gradient(colors,b))
                    ctx.stroke(top,with:gradient([.white.opacity(0.38),.white.opacity(0.08)],b),lineWidth:0.9)
                } else {
                    let fill:Color = on ? .amber : near ? accent.opacity(0.43) : (overlay ? .black.opacity(0.39) : .white.opacity(0.085))
                    ctx.fill(top,with:.color(fill))
                    let rim:Color = target ? .white : (near ? accent : .white.opacity(overlay ? 0.36 : 0.12))
                    ctx.stroke(top,with:.color(rim),lineWidth:near ? 1.6 : 0.75)
                }
                let center = screen(k.midX,k.midY)
                let fg:Color = home || on ? .ink : .white.opacity(0.94)
                func label(_ s:String,at p:CGPoint,_ pt:Double,weight:Font.Weight = .medium,color:Color? = nil) {
                    let text = Text(s).font(.system(size:pt,weight:weight)).foregroundColor(color ?? fg)
                    ctx.draw(text,at:p)
                }
                if idle {
                    let font = min(16.5,unit*0.31)
                    if pad.letter {
                        label(pad.symbol,at:center,font,weight:home ? .bold : .medium)
                        if home {
                            let rect = CGRect(x:center.x-5,y:b.maxY-5,width:10,height:1.7)
                            ctx.fill(Path(roundedRect:rect,cornerRadius:1),with:.color(.ink.opacity(0.64)))
                        }
                    } else if pad.printable && pad.normal != " " {
                        label(pad.symbol,at:CGPoint(x:center.x,y:center.y-b.height*0.21),font*0.65,color:.soft)
                        label(pad.normal,at:CGPoint(x:center.x,y:center.y+b.height*0.18),font*0.82)
                    } else if ["⌘","⌥","⌃"].contains(pad.normal) {
                        label(pad.normal,at:CGPoint(x:center.x,y:center.y-b.height*0.15),font*0.89)
                        label(pad.caption,at:CGPoint(x:center.x,y:center.y+b.height*0.23),font*0.59,color:.soft)
                    } else if pad.normal != " " {
                        label(pad.caption,at:center,font*(pad.caption.count == 1 ? 0.8 : 0.72))
                    }
                } else {
                    var s = pad.letter ? pad.symbol : app.layer.label(pad)
                    if pad.normal == " " { s = "space" }
                    if target && pad.normal == "/" { s = "?" }
                    let font = min(s.count > 1 ? 12 : 15,b.height*0.6,b.width*1.1/Double(s.count))
                    if font > 5 { label(s,at:center,font,weight:.semibold) }
                }
            }
            if overlay {
                for p in app.tips where app.method == .tap || p.finger == 1 {
                    let center = p.tip.scaled(size)
                    let tint: Color = p.hand == (app.mirror ? 1 : 0) ? .amber : .violet
                    if app.interpreting {
                        let trail = app.trail(for:p)
                        for (i,segment) in zip(trail,trail.dropFirst()).enumerated() {
                            let amount = 1-Double(i)/Double(trail.count)
                            var path = Path()
                            path.move(to:segment.0.scaled(size))
                            path.addLine(to:segment.1.scaled(size))
                            ctx.stroke(path,with:.color(tint.opacity(0.68*amount)),
                                       style:StrokeStyle(lineWidth:4*amount,lineCap:.round))
                        }
                    }
                    var line = Path()
                    line.move(to:p.base.scaled(size))
                    let joints = [p.finger == 0 ? nil : p.pip,p.dip,p.tip].compactMap { $0 }
                    for joint in joints { line.addLine(to:joint.scaled(size)) }
                    ctx.stroke(line,with:.color(tint.opacity(0.58)),style:StrokeStyle(lineWidth:2.2,lineCap:.round,lineJoin:.round))
                    let ring = Path(ellipseIn:CGRect(x:center.x-5,y:center.y-5,width:10,height:10))
                    ctx.fill(ring,with:.color(tint))
                    ctx.stroke(ring,with:.color(.black.opacity(0.8)),lineWidth:1.6)
                    if app.method == .hold && app.holdProgress > 0 {
                        var path = Path()
                        path.addArc(center:center,radius:10,startAngle:.degrees(-90),
                                    endAngle:.degrees(-90 + 360*app.holdProgress),clockwise:false)
                        ctx.stroke(path,with:.color(.white),lineWidth:2.5)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel(app.interpreting && !idle ? "Tracked finger motion" : "US Mac QWERTY keyboard")
    }
}
private extension Color {
    var mixWhite: Color { self == .amber ? Color(red:1,green:0.865,blue:0.68) : Color(red:0.87,green:0.82,blue:1) }
}

struct CameraPreview: View {
    @ObservedObject var app: Controller
    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width,geo.size.height * app.cameraSize.width/app.cameraSize.height)
            let h = w * app.cameraSize.height/app.cameraSize.width
            ZStack {
                Color.black.opacity(0.55)
                if let frame = app.image {
                    ZStack {
                        Image(decorative:frame,scale:1).resizable()
                            .scaleEffect(x:app.mirror ? -1:1,y:1)
                        Surface(app:app,overlay:true)
                    }.frame(width:w,height:h).clipped()
                } else if app.running {
                    VStack(spacing:15) {
                        ProgressView()
                        Text("Starting camera…").foregroundStyle(Color.soft)
                    }
                } else {
                    DeskLight()
                    VStack(spacing:0) {
                        Spacer(minLength:42)
                        let width = min(geo.size.width*0.82,(geo.size.height-145)*3.37,1040)
                        Surface(app:app,overlay:false,idle:true)
                            .frame(width:width,height:width/3.37)
                            .padding(.horizontal,14).padding(.vertical,9)
                            .shadow(color:.black.opacity(0.72),radius:21,y:15)
                        Spacer(minLength:5)
                        Text("Type on your desk").font(.system(size:26,weight:.semibold)).tracking(-0.65)
                        Text(app.interpreting ? "Start with a short phrase. TableType reads your finger movements to suggest words." : "Type a short setup phrase once. The keyboard stays in place until you stop.")
                            .foregroundStyle(Color.soft).font(.system(size:14)).padding(.top,6)
                        Spacer(minLength:19)
                    }
                }
            }
        }
    }
}
