import SwiftUI

struct TrackpadView: View {
    @ObservedObject var pad: TrackpadController
    let shortcut: Bool
    let back: () -> Void

    var body: some View {
        VStack(spacing:0) {
            header
            ZStack {
                DeskLight()
                if let frame = pad.frame {
                    if pad.live {
                        camera(frame)
                    } else {
                        GeometryReader { geo in
                            HStack(spacing:24) {
                                PracticePad(state:pad.practice, idle:false, holdingAim:pad.holdingAim)
                                VStack(spacing:11) {
                                    camera(frame)
                                        .aspectRatio(CGFloat(frame.image.width)/CGFloat(frame.image.height),contentMode:.fit)
                                        .clipShape(RoundedRectangle(cornerRadius:14))
                                        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Color.rim))
                                    HStack {
                                        Text(pad.practice.clicks == 1 ? "1 click" : "\(pad.practice.clicks) clicks").monospacedDigit()
                                        Spacer()
                                        Button { pad.resetPractice() } label: {
                                            Label("Reset",systemImage:"arrow.counterclockwise")
                                        }.buttonStyle(.plain)
                                    }.font(.system(size:13,weight:.medium)).foregroundStyle(Color.soft)
                                }.frame(width:geo.size.width*0.32)
                            }.padding(.horizontal,30).padding(.vertical,64)
                        }
                    }
                } else if pad.running {
                    ProgressView("Waiting for camera…")
                } else {
                    idle
                }
                VStack {
                    HStack {
                        HStack(spacing:8) {
                            Circle().fill(!pad.running ? Color.soft : pad.gesture == .waiting ? .amber : .active)
                                .frame(width:7,height:7)
                            Text(pad.stateLabel)
                        }.padBadge()
                        Spacer()
                        Label("Camera trackpad",systemImage:"cursorarrow.motionlines").padBadge()
                    }
                    Spacer()
                    if pad.requestingAccess {
                        access
                    } else if !pad.error.isEmpty {
                        HStack {
                            Text(pad.error)
                            Button("Dismiss") { pad.error = "" }.buttonStyle(ControlStyle())
                        }.padding(12).background(Color.ink,in:RoundedRectangle(cornerRadius:15))
                    } else if pad.running {
                        Text(guidance).padBadge()
                    }
                }.padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius:23))
            .overlay(RoundedRectangle(cornerRadius:23).strokeBorder(Color.rim))
            .padding(.bottom,14)
            gestures
            footer
        }
        .padding(.horizontal,21).frame(minWidth:875,minHeight:627)
        .background(Color.ink).tint(.amber).preferredColorScheme(.dark)
    }

    private var header: some View {
        ZStack {
            HStack(spacing:9) {
                Mark()
                Text("TableType").font(.system(size:21,weight:.semibold)).tracking(-0.65)
                Spacer()
                Button(action:back) {
                    Label("Keyboard",systemImage:"keyboard")
                }.buttonStyle(ControlStyle(height:40)).help("Stop the trackpad and return to typing")
                Button { pad.settings.toggle() } label: {
                    Image(systemName:"slider.horizontal.3").font(.system(size:16,weight:.medium)).frame(width:18)
                }.buttonStyle(ControlStyle(height:40,padding:11)).help("Trackpad settings")
                    .accessibilityLabel("Trackpad settings")
                    .popover(isPresented:$pad.settings,arrowEdge:.bottom) { preferences }
                Button { pad.toggle() } label: {
                    HStack(spacing:8) {
                        Image(systemName:pad.running ? "stop.fill" : "video.fill")
                        Text(pad.running ? "Stop camera" : "Start camera")
                    }.frame(minWidth:112)
                }.buttonStyle(ControlStyle(fill:pad.running ? .coral : .amber,foreground:.ink,height:40,padding:15))
            }.padding(.leading,64)
            HStack(spacing:1) {
                ForEach([false,true],id:\.self) { live in
                    let selected = live == pad.live
                    Button { pad.setLive(live) } label: {
                        HStack(spacing:6) {
                            Image(systemName:live ? "desktopcomputer" : "scope")
                            Text(live ? "Control Mac" : "Practice")
                        }.font(.system(size:13,weight:.medium))
                        .frame(width:live ? 122 : 102,height:32)
                        .foregroundStyle(selected ? .white : Color.soft)
                        .background(selected ? Color(white:0.23) : .clear,in:Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.12 : 0)))
                        .contentShape(Capsule())
                    }.buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .help(live ? "Move and click the Mac pointer with one hand" : "Try gestures inside TableType")
                }
            }.padding(4).background(.white.opacity(0.055),in:Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.06))).offset(x:-33)
        }.frame(height:78)
    }

    private var idle: some View {
        GeometryReader { geo in
            let height = min(geo.size.height-154,geo.size.width/2.6,325)
            VStack(spacing:0) {
                Spacer(minLength:40)
                PracticePad(state:TrackpadPractice(),idle:true)
                    .frame(width:height*1.78,height:height)
                    .rotation3DEffect(.degrees(22),axis:(x:1,y:0,z:0),perspective:0.35)
                    .shadow(color:.black.opacity(0.62),radius:20,y:15)
                Spacer(minLength:8)
                Text(pad.live ? "Control the Mac pointer" : "Try the camera trackpad")
                    .font(.system(size:26,weight:.semibold)).tracking(-0.65)
                Text(pad.live ? "Start the camera to move and click the pointer across apps." :
                        "Start the camera and point with one hand. Practice stays inside TableType.")
                    .foregroundStyle(Color.soft).font(.system(size:14)).padding(.top,6)
                Spacer(minLength:19)
            }.frame(maxWidth:.infinity)
        }
    }

    private var guidance: String {
        if pad.settings { return "Tracking paused while settings are open." }
        switch pad.gesture {
        case .waiting:
            if let points = pad.frame?.points, Set(points.map(\.hand)).count > 1 {
                return "Keep just one hand in view."
            }
            return "Show your index finger and thumb, with the other fingers curled."
        case .ready: return "Separate your thumb and index finger to start moving."
        case .pointing:
            if pad.steady { return "Pointer steady. Pinch and release to click." }
            return "Point and move your hand. Slow down for small targets."
        case .closing: return "Holding position. Touch your thumb to your index finger."
        case .pinching: return "Release to click or keep holding to drag."
        case .dragReady: return "Move your hand to drag or release here to click."
        case .dragging: return "Move your hand to drag. Open the pinch to release."
        case .scrolling: return "Move both fingers together to scroll."
        case .paused: return "Paused. Point with one finger to resume."
        }
    }

    private func camera(_ frame: HandFrame) -> some View {
        Image(decorative:frame.image,scale:1).resizable()
            .overlay {
                Canvas { ctx,size in
                    for p in frame.points where p.confidence >= 0.45 && p.finger <= 2 {
                        let tip = p.tip.scaled(size)
                        let color: Color = p.finger == 1 ? .amber : .violet
                        var line = Path()
                        line.move(to:p.base.scaled(size))
                        for joint in [p.finger == 0 ? nil : p.pip,p.dip,p.tip].compactMap({$0}) {
                            line.addLine(to:joint.scaled(size))
                        }
                        ctx.stroke(line,with:.color(color.opacity(0.7)),lineWidth:2)
                        let ring = Path(ellipseIn:CGRect(x:tip.x-5,y:tip.y-5,width:10,height:10))
                        ctx.fill(ring,with:.color(color))
                        ctx.stroke(ring,with:.color(.black.opacity(0.7)),lineWidth:1.5)
                    }
                }
            }.scaleEffect(x:pad.mirror ? -1 : 1,y:1).scaledToFit()
    }

    private var gestures: some View {
        VStack(spacing:16) {
            HStack(alignment:.top,spacing:16) {
                hint("Move","hand.point.up.left","Point and move your whole hand.",.pointing)
                hint("Click","hand.pinch","Steady your hand, pinch and release.",.pinching)
                hint("Drag","hand.draw","Hold the pinch, then move your hand.",.dragging)
                hint("Scroll","arrow.up.and.down","Extend index and middle fingers together.",.scrolling)
            }
            Divider()
            HStack(spacing:10) {
                Text("Pointer speed").fontWeight(.medium)
                Slider(value:$pad.speed,in:0.4...2,step:0.1).frame(width:150).accessibilityLabel("Pointer speed")
                Text(String(format:"%.1f×",pad.speed)).monospacedDigit().foregroundStyle(Color.soft)
                Spacer()
                Label("Open your hand to pause",systemImage:"hand.raised").foregroundStyle(Color.soft)
            }.font(.system(size:13))
        }.padding(20).background(Color.panel,in:RoundedRectangle(cornerRadius:21))
            .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(Color.rim))
    }

    private func hint(_ title: String,_ icon: String,_ text: String,_ kind: TrackpadMotion.Gesture) -> some View {
        let active = pad.gesture == kind || (kind == .pinching && pad.gesture == .closing)
            || (kind == .dragging && pad.gesture == .dragReady)
        return VStack(alignment:.leading,spacing:7) {
            HStack(spacing:7) {
                Image(systemName:icon).foregroundStyle(active ? Color.active : .amber)
                Text(title).foregroundStyle(active ? Color.active : .white)
            }.font(.system(size:14,weight:.semibold))
            Text(text).foregroundStyle(Color.soft).font(.system(size:13))
                .fixedSize(horizontal:false,vertical:true)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }

    private var footer: some View {
        HStack(spacing:9) {
            Label("On this Mac",systemImage:"lock.fill")
            Divider().frame(height:11)
            Text(pad.live ? "Mac pointer enabled" : "Practice only").foregroundStyle(pad.live ? Color.amber : .soft)
            Spacer()
            Text(shortcut ? "Start or stop anywhere    ⌃  ⌥  T" : "Start or stop from the menu bar")
        }.font(.system(size:12,weight:.medium)).foregroundStyle(Color.soft)
            .frame(height:48).padding(.horizontal,6)
    }

    private var preferences: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Camera & trackpad").font(.system(size:18,weight:.semibold))
            HStack {
                Picker("Camera",selection:$pad.deviceID) {
                    if pad.devices.isEmpty { Text("Default camera").tag("") }
                    ForEach(pad.devices,id:\.id) { d in Text(d.name).tag(d.id) }
                }.labelsHidden()
                Button {
                    pad.devices = HandCamera.devices()
                    if !pad.devices.contains(where:{ $0.id == pad.deviceID }) { pad.deviceID = pad.devices.first?.id ?? "" }
                } label: { Image(systemName:"arrow.clockwise") }.help("Refresh cameras")
            }.disabled(pad.running)
            Text(pad.running ? "Stop the camera to switch devices." : "Keep your thumb, index finger and knuckles visible.")
                .foregroundStyle(Color.soft)
            Divider()
            Toggle("Mirror camera and horizontal movement",isOn:$pad.mirror)
            Toggle("Reverse vertical movement",isOn:$pad.invertY)
        }.padding(20).frame(width:330).fixedSize(horizontal:false,vertical:true)
            .toggleStyle(.switch).controlSize(.small).tint(.amber).preferredColorScheme(.dark)
    }

    private var access: some View {
        HStack(spacing:10) {
            Image(systemName:"lock.shield").font(.title2).foregroundStyle(Color.amber)
            Text("Allow TableType in Privacy & Security → Accessibility to control the pointer.")
                .fixedSize(horizontal:false,vertical:true)
            Button("Open settings") {
                if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }.buttonStyle(ControlStyle())
            Button("Check access") { pad.setLive(true,request:false) }
                .buttonStyle(ControlStyle(fill:.amber,foreground:.ink))
            Button { pad.requestingAccess = false } label: { Image(systemName:"xmark") }.buttonStyle(.plain).help("Dismiss")
        }.padding(16).background(Color.ink,in:RoundedRectangle(cornerRadius:16))
    }
}

private extension View {
    func padBadge() -> some View {
        font(.system(size:12,weight:.medium)).foregroundStyle(Color.white.opacity(0.95))
            .padding(.horizontal,13).frame(minHeight:31)
            .background(Color.ink.opacity(0.85),in:Capsule()).overlay(Capsule().strokeBorder(Color.rim))
    }
}

private struct PracticePad: View {
    let state: TrackpadPractice
    let idle: Bool
    var holdingAim = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size, pointer = state.cursor.scaled(size)
            let dot = state.puck.scaled(size)
            let shape = RoundedRectangle(cornerRadius:24)
            ZStack {
                shape.fill(LinearGradient(colors:[Color(white:0.21),Color(white:0.105)],startPoint:.top,endPoint:.bottom))
                Canvas { ctx, size in
                    let dx = (state.offset.x/2).truncatingRemainder(dividingBy:20)
                    let dy = (state.offset.y/2).truncatingRemainder(dividingBy:20)
                    var grid = Path()
                    for x in stride(from:dx-10,to:size.width+10,by:20) {
                        for y in stride(from:dy-10,to:size.height+10,by:20) {
                            grid.addEllipse(in:CGRect(x:x,y:y,width:1.8,height:1.8))
                        }
                    }
                    ctx.fill(grid,with:.color(.white.opacity(0.20)))
                    if idle {
                        var trail = Path()
                        trail.move(to:CGPoint(x:size.width*0.12,y:size.height*0.78))
                        trail.addCurve(to:pointer,control1:CGPoint(x:size.width*0.27,y:size.height*0.78),
                                       control2:CGPoint(x:size.width*0.20,y:size.height*0.30))
                        ctx.stroke(trail,with:.color(Color.amber.opacity(0.75)),
                                   style:StrokeStyle(lineWidth:2,lineCap:.round,dash:[3,6]))
                    }
                }
                ZStack {
                    ForEach(1...3,id:\.self) { i in
                        Circle().stroke(Color.violet.opacity(0.65/Double(i)),lineWidth:1.6)
                            .frame(width:CGFloat(i*25+12))
                    }
                    Circle().fill(Color.violet).frame(width:20).shadow(color:.violet,radius:12)
                }.frame(width:90,height:90).position(dot)
                if holdingAim {
                    Circle().fill(Color.active.opacity(0.14))
                        .overlay(Circle().strokeBorder(Color.active,lineWidth:1.5))
                        .frame(width:25,height:25).position(pointer)
                }
                Image(systemName:"cursorarrow").resizable().aspectRatio(contentMode:.fit)
                    .frame(height:idle ? 42 : 28)
                    .foregroundStyle(Color.amber).shadow(color:.black,radius:3,y:2)
                    .position(x:pointer.x+(idle ? 13 : 8),y:pointer.y+(idle ? 18 : 12))
            }.clipShape(shape).overlay(shape.strokeBorder(
                LinearGradient(colors:[.white.opacity(0.58),.white.opacity(0.16)],startPoint:.top,endPoint:.bottom),lineWidth:1.4))
            .background(shape.fill(Color(white:0.06)).offset(y:idle ? 5 : 0))
        }.accessibilityLabel("Trackpad practice surface")
    }
}
