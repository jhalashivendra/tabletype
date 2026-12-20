import SwiftUI

struct ControlStyle: ButtonStyle {
    var fill:Color = .white.opacity(0.085)
    var foreground:Color = .white
    var height:Double = 34
    var padding:Double = 12
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size:13,weight:.semibold))
            .padding(.horizontal,padding).frame(height:height)
            .foregroundStyle(foreground)
            .background(fill,in:Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.075)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.67 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct Mark: View {
    var body: some View {
        HStack(alignment:.center,spacing:2.2) {
            ForEach(0..<5) { i in
                let h:[Double] = [10,19,26,21,13]
                Capsule().fill(i < 3 ? Color.amber : Color.violet)
                    .frame(width:3.6,height:h[i]).offset(y:i == 0 ? 4 : 0)
            }
        }.accessibilityHidden(true)
    }
}

struct MainWindow: View {
    @ObservedObject var app: Controller
    var openTrackpad: (() -> Void)? = nil

    var body: some View {
        VStack(spacing:0) {
            header
            ZStack {
                CameraPreview(app:app)
                VStack(spacing:8) {
                    stageBar
                    Spacer()
                    if app.requestingAccess {
                        access
                    } else if !app.error.isEmpty {
                        warning
                    } else if app.running && app.image != nil {
                        tracking
                    }
                }.padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius:23))
            .overlay(RoundedRectangle(cornerRadius:23).strokeBorder(Color.rim))
            .padding(.bottom,14)
            if app.settingUp {
                KeyboardSetup(app:app)
            } else {
                transcript
            }
            footer
        }
        .padding(.horizontal,21)
        .frame(minWidth:875,minHeight:627)
        .background(Color.ink)
        .tint(.amber).preferredColorScheme(.dark)
    }

    private var header: some View {
        ZStack {
            HStack(spacing:9) {
                Mark()
                Text("TableType").font(.system(size:21,weight:.semibold)).tracking(-0.65)
                Text("0.5").font(.system(size:11,weight:.medium,design:.monospaced))
                    .foregroundStyle(Color.soft)
                    .padding(.horizontal,6).padding(.vertical,3)
                    .background(.white.opacity(0.07),in:RoundedRectangle(cornerRadius:6))
                Spacer()
                if let openTrackpad {
                    Button(action:openTrackpad) {
                        Label("Trackpad",systemImage:"cursorarrow")
                    }.buttonStyle(ControlStyle(height:40))
                    .help("Switch to the camera trackpad and stop typing")
                }
                Button { app.preferencesVisible.toggle() } label: {
                    Image(systemName:"slider.horizontal.3")
                        .font(.system(size:16,weight:.medium)).frame(width:18)
                }.buttonStyle(ControlStyle(height:40,padding:11)).help("Camera and typing settings")
                    .accessibilityLabel("Settings")
                    .popover(isPresented:$app.preferencesVisible,arrowEdge:.bottom) { Preferences(app:app) }
                Button { app.toggle() } label: {
                    HStack(spacing:8) {
                        Image(systemName:app.running ? "stop.fill" : "video.fill")
                        Text(app.running ? "Stop camera" : "Start camera")
                    }.frame(minWidth:112)
                }.buttonStyle(ControlStyle(fill:app.running ? .coral : .amber,foreground:.ink,height:40,padding:15))
            }.padding(.leading,64)
            HStack(spacing:1) {
                destination("Practice","text.cursor",false)
                destination("Type in apps","macwindow.on.rectangle",true)
            }
            .padding(4)
            .background(.white.opacity(0.055),in:Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.06)))
            .offset(x:openTrackpad == nil ? 17 : -15)
        }.frame(height:78)
    }

    private func destination(_ text:String,_ symbol:String,_ live:Bool) -> some View {
        let selected = live == app.live
        return Button { if !selected || app.requestingAccess { app.changeLive(live) } } label: {
            HStack(spacing:6) {
                Image(systemName:symbol)
                Text(text)
            }.font(.system(size:13,weight:.medium))
                .frame(width:live ? 122 : 102,height:32)
                .foregroundStyle(selected ? .white : Color.soft)
                .background(selected ? Color(white:0.23) : .clear,in:Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(selected ? 0.12 : 0)))
                .contentShape(Capsule())
        }.buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var stageBar: some View {
        HStack {
            HStack(spacing:8) {
                let statusColor:Color = !app.running ? .soft : (app.settingUp || app.tips.isEmpty ? .amber : .active)
                if app.layoutLocked {
                    Image(systemName:app.interpreting ? "waveform.path" : "lock.fill").foregroundStyle(Color.active)
                } else {
                    Circle().fill(statusColor).frame(width:7,height:7).shadow(color:statusColor.opacity(0.55),radius:4)
                }
                Text(app.trackingLabel)
            }.badgeSurface()
            Spacer()
            if app.running {
                HStack(spacing:10) {
                    if app.interpreting {
                        Text(String(format:"%.1f s  ·  %d frames", app.motionSpan, app.motionFrames))
                        Divider().frame(height:11)
                    }
                    Image(systemName:"hand.raised.fingers.spread")
                    Text("\(app.tips.count) tips")
                    Divider().frame(height:11)
                    Text(app.fps > 0 ? "\(app.fps) fps" : "— fps").frame(minWidth:37)
                }.monospacedDigit().badgeSurface()
            } else {
                HStack(spacing:7) {
                    Image(systemName:"keyboard")
                    Text("Mac  ·  US QWERTY")
                }.badgeSurface()
            }
        }
    }
    private var tracking: some View {
        HStack(spacing:8) {
            if app.settingUp {
                Image(systemName:app.plane == nil ? "viewfinder" : "hand.tap.fill").foregroundStyle(Color.amber)
            } else if !app.interpreting, let id = app.pressed {
                Text(Pad.all[id].caption.uppercased())
                    .font(.system(size:17,weight:.bold)).foregroundStyle(Color.amber)
                    .frame(minWidth:26)
            } else {
                Image(systemName:app.plane == nil ? "viewfinder" : "hand.tap")
                    .foregroundStyle(Color.amber)
            }
            Text(app.guidance).lineLimit(2)
            if app.layoutLocked {
                Divider().frame(height:12)
                Text("\(app.contacts) taps").monospacedDigit().foregroundStyle(Color.soft)
            }
        }.badgeSurface(height:37)
    }

    private var transcript: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Text(app.live ? "Typing in apps" : "Practice text")
                    .font(.system(size:14,weight:.semibold))
                Spacer()
                if !app.live {
                    if app.canCorrect {
                        Button { app.beginCorrection() } label: {
                            Label(app.learned ? "Learned" : "Fix word",systemImage:app.learned ? "checkmark" : "pencil")
                                .foregroundStyle(app.learned ? Color.active : Color.amber)
                        }.buttonStyle(.plain)
                            .popover(isPresented:$app.correctionVisible,arrowEdge:.top) {
                                VStack(alignment:.leading,spacing:13) {
                                    Text("What did you mean?").font(.title3.bold())
                                    TextField("Correct spelling",text:$app.correction)
                                        .textFieldStyle(.roundedBorder).onSubmit { app.applyCorrection() }
                                    Text(app.validCorrection ? "Use the physical keyboard to fix one word. TableType learns the tap pattern until you stop the camera." : "Use 2–24 English letters, within two letters of the tap count.")
                                        .foregroundStyle(Color.soft).fixedSize(horizontal:false,vertical:true)
                                    HStack {
                                        Spacer()
                                        Button("Cancel") { app.correctionVisible = false }.buttonStyle(ControlStyle())
                                        Button("Use spelling") { app.applyCorrection() }
                                            .buttonStyle(ControlStyle(fill:.amber,foreground:.ink))
                                            .disabled(!app.validCorrection).opacity(app.validCorrection ? 1 : 0.4)
                                    }
                                }.padding(18).frame(width:321).preferredColorScheme(.dark)
                            }
                        Divider().frame(height:13).padding(.horizontal,4)
                    }
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(app.practice + app.candidate,forType:.string)
                        app.copied = true
                        DispatchQueue.main.asyncAfter(deadline:.now()+1.2) { app.copied = false }
                    } label: { Label(app.copied ? "Copied" : "Copy",systemImage:app.copied ? "checkmark" : "doc.on.doc") }
                    .buttonStyle(.plain).disabled(app.practice.isEmpty && app.literal.isEmpty)
                    Divider().frame(height:13).padding(.horizontal,4)
                    Button { app.clear() } label: { Label("Clear",systemImage:"trash") }
                        .buttonStyle(.plain).disabled(app.practice.isEmpty && app.literal.isEmpty)
                } else {
                    Label("Secure fields blocked",systemImage:"lock.fill").foregroundStyle(Color.soft)
                }
            }.font(.system(size:12,weight:.medium)).frame(height:21)
            HStack(spacing:6) {
                if app.live && !app.tip.isEmpty {
                    Text(app.tip).foregroundStyle(Color.amber)
                } else if (app.live || app.practice.isEmpty) && app.literal.isEmpty {
                    RoundedRectangle(cornerRadius:1).fill(Color.amber).frame(width:2,height:27)
                    Text(app.live ? "Click a text field in another app" : "Your words will appear here")
                        .foregroundStyle(Color.soft.opacity(0.76))
                } else {
                    (Text(app.live ? "" : String(app.practice.suffix(130))).foregroundColor(.white) +
                     Text(app.candidate).foregroundColor(.amber).underline() +
                     Text("▏").foregroundColor(.amber))
                        .lineLimit(2).truncationMode(.head).textSelection(.enabled)
                }
            }.font(.system(size:23,weight:.regular)).frame(height:65)
            Divider().overlay(Color.white.opacity(0.03))
            HStack(spacing:10) {
                if app.predictive {
                    Candidates(app:app)
                } else {
                    Label("Key by key",systemImage:"keyboard").foregroundStyle(Color.soft)
                    Spacer()
                }
                if !app.choices.isEmpty {
                    Text("Tab to cycle  ·  Space to accept").font(.system(size:12)).foregroundStyle(Color.soft)
                } else {
                    Button { app.preferencesVisible = true } label: {
                        HStack(spacing:5) {
                            Image(systemName:"globe")
                            Text(app.predictive ? "English" : "US QWERTY")
                            Image(systemName:"chevron.down").font(.caption2)
                        }.foregroundStyle(Color.soft)
                    }.buttonStyle(.plain).help("Prediction settings")
                }
            }.padding(.top,11).frame(height:42)
        }.padding(.horizontal,20).padding(.top,15).padding(.bottom,14)
            .background(Color.panel,in:RoundedRectangle(cornerRadius:21))
            .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(Color.rim))
    }

    private var footer: some View {
        HStack(spacing:9) {
            Label("On this Mac",systemImage:"lock.fill")
                .help("Camera and optional microphone input stay on this Mac. No recordings are saved.")
            Divider().frame(height:11)
            if app.method == .tap {
                Button { app.setSound(!app.sound) } label: {
                    Label(app.sound ? "Tap sounds on" : "Tap sounds off",systemImage:app.sound ? "waveform" : "mic.slash")
                        .foregroundStyle(app.sound ? Color.amber : Color.soft)
                }.buttonStyle(.plain).disabled(app.live)
                    .help("Use optional microphone timing alongside finger movement. Enable it in Practice.")
            } else {
                Label(String(format:"Hold for %.2f s",app.delay),systemImage:"hand.point.up.left")
            }
            Spacer()
            if app.shortcut {
                Text("Start or stop anywhere")
                ForEach(["⌃","⌥","T"],id:\.self) { key in
                    Text(key).font(.system(size:12,weight:.medium)).frame(width:21,height:20)
                        .background(Color.white.opacity(0.075),in:RoundedRectangle(cornerRadius:5))
                        .overlay(RoundedRectangle(cornerRadius:5).strokeBorder(Color.rim))
                        .padding(.leading,-4)
                }
            } else {
                Text("Start or stop from the menu bar")
            }
        }.font(.system(size:12,weight:.medium)).foregroundStyle(Color.soft)
            .frame(height:48).padding(.horizontal,6)
            .help("Press Control, Option and T together or use the menu bar icon.")
    }
    private var access: some View {
        HStack(spacing:12) {
            Image(systemName:"lock.shield").font(.title2).foregroundStyle(Color.amber)
            Text("Allow TableType in Privacy & Security → Accessibility, then check access.")
                .fixedSize(horizontal:false,vertical:true)
            Button("Open settings") {
                if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }.buttonStyle(ControlStyle())
            Button("Check access") { app.changeLive(true) }
                .buttonStyle(ControlStyle(fill:.amber,foreground:.ink))
            Button { app.requestingAccess = false } label: { Image(systemName:"xmark") }.buttonStyle(.plain).help("Dismiss")
        }.padding(16).background(Color.ink,in:RoundedRectangle(cornerRadius:16))
    }
    private var warning: some View {
        HStack(spacing:12) {
            Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(Color.amber)
            Text(app.error).fixedSize(horizontal:false,vertical:true)
            Button("Dismiss") { app.error = "" }.buttonStyle(ControlStyle())
        }.padding(14).background(Color.ink,in:RoundedRectangle(cornerRadius:16))
    }
}

private extension View {
    func badgeSurface(height:Double = 30) -> some View {
        font(.system(size:12,weight:.medium)).foregroundStyle(Color.white.opacity(0.9))
            .padding(.horizontal,13).frame(minHeight:height)
            .background(Color.ink.opacity(0.83),in:Capsule())
            .overlay(Capsule().strokeBorder(Color.rim))
    }
}

struct Candidates: View {
    @ObservedObject var app: Controller
    var body: some View {
        HStack(spacing:8) {
            Image(systemName:"sparkles").foregroundStyle(Color.amber)
            if app.choices.isEmpty {
                Text("Suggestions appear as you type").font(.system(size:13)).foregroundStyle(Color.soft)
            } else {
                ForEach(app.choices.indices,id:\.self) { i in
                    let text = app.choices[i]
                    let raw = text == app.literal && app.choices.count > 1
                    Button { app.pick(i) } label: {
                        HStack(spacing:4) {
                            if raw { Image(systemName:"text.cursor").font(.caption) }
                            Text(verbatim:text).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }.buttonStyle(ControlStyle(fill:i == app.selected ? .amber : .white.opacity(0.09),
                                               foreground:i == app.selected ? .ink : .white,height:30))
                        .help(raw ? "Keep the exact letters" : "Accept “\(text)”")
                }
            }
            Spacer(minLength:0)
        }.frame(height:31)
    }
}

struct Preferences: View {
    @ObservedObject var app: Controller
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            Text("Camera & typing").font(.system(size:18,weight:.semibold))
            HStack {
                Picker("Camera",selection:Binding(get:{ app.deviceID },set:{ app.choose($0) })) {
                    if app.devices.isEmpty { Text("Default camera").tag("") }
                    ForEach(app.devices,id:\.id) { d in Text(d.name).tag(d.id) }
                }.labelsHidden()
                Button { app.refresh() } label: { Image(systemName:"arrow.clockwise") }.help("Refresh cameras")
            }.disabled(app.running)
            hint(app.running ? "Stop the camera to switch devices." : "Choose a view that shows both your fingertips and knuckles.")
            Divider()
            Toggle("Predict English words",isOn:$app.predictive)
                .disabled(!app.literal.isEmpty)
            hint(!app.literal.isEmpty ? "Finish the current word to switch prediction modes." :
                    (app.predictive ? "Tap with a thumb to accept a word and add a space. Tab cycles suggestions. Return accepts without a space." : "Each key types immediately. Useful for names, URLs and code."))
            Divider()
            Picker("Input",selection:$app.method) {
                ForEach(Method.allCases,id:\.self) { method in Text(method.rawValue).tag(method) }
            }.pickerStyle(.segmented).disabled(app.live)
            if app.method == .tap {
                HStack {
                    Text("Tap sensitivity")
                    Spacer()
                    Text("\(Int((100*app.sensitivity).rounded()))%").monospacedDigit().foregroundStyle(Color.soft)
                }
                Slider(value:$app.sensitivity,in:0...1,step:0.05).accessibilityLabel("Tap sensitivity")
                Toggle("Use tap sounds",isOn:Binding(get:{ app.sound },set:{ app.setSound($0) })).disabled(app.live)
                hint("The microphone helps time light taps on a hard desk. Audio stays on this Mac.")
            } else {
                Text(String(format:"Hold for %.2f seconds",app.delay))
                Slider(value:$app.delay,in:0.35...1.2,step:0.05).accessibilityLabel("Hold time")
                hint("Point with one index finger and hold still. Leave the key before repeating it.")
            }
            if app.live { hint("Switch to Practice to change how taps are detected.") }
        }
        .padding(20).frame(width:335).fixedSize(horizontal:false,vertical:true)
        .toggleStyle(.switch).controlSize(.small).tint(.amber).preferredColorScheme(.dark)
    }
    private func hint(_ value:String) -> some View {
        Text(value).font(.system(size:12.5)).lineSpacing(2).foregroundStyle(Color.soft)
            .fixedSize(horizontal:false,vertical:true)
    }
}

private struct SetupPhrase: View {
    @ObservedObject var app: Controller
    var compact = false
    var body: some View {
        let phrase = PhraseFit.phrase
        let progress = app.setupProgress
        let prefix = String(phrase.prefix(progress))
        let key = String(phrase.dropFirst(progress).prefix(1))
        let rest = String(phrase.dropFirst(progress+1))
        let ready = app.plane != nil
        (Text(verbatim:prefix).foregroundColor(.active) +
         Text(verbatim:key).underline(ready && !app.interpreting).foregroundColor(ready ? (app.interpreting ? .white : .amber) : .soft) +
         Text(verbatim:rest).foregroundColor(ready ? .white : .soft))
            .font(.system(size:compact ? 20 : 32,weight:.medium,design:.monospaced))
            .fixedSize()
            .accessibilityLabel(phrase)
    }
}

private struct KeyboardSetup: View {
    @ObservedObject var app: Controller
    private var next: String {
        guard let key = app.setupKey else { return "Waiting for both hands" }
        if app.interpreting { return "Include spaces and punctuation" }
        if key.normal == " " { return "Next key   Space" }
        if key.normal == "/" { return "Next key   /   (question mark)" }
        return "Next key   "+key.normal.uppercased()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Image(systemName:"scope").foregroundStyle(Color.amber)
                Text(app.interpreting ? "Type this phrase on your desk" : "Set up your keyboard").font(.system(size:14,weight:.semibold))
                Spacer()
                Text(next).font(.system(size:13,weight:.medium)).foregroundStyle(Color.amber)
            }.frame(height:21)
            HStack(spacing:12) {
                SetupPhrase(app:app)
                Spacer()
                if app.plane != nil {
                    Button("Try again") { app.retrySetup() }.buttonStyle(ControlStyle())
                    if app.canFinishSetup {
                        Button("Finish") { app.finishSetup() }
                            .buttonStyle(ControlStyle(fill:.amber,foreground:.ink))
                    }
                }
            }.frame(height:62)
            GeometryReader { geo in
                Capsule().fill(Color.white.opacity(0.09))
                    .overlay(alignment:.leading) {
                        let progress = Double(app.setupProgress)/Double(PhraseFit.targets.count)
                        Capsule().fill(Color.active).frame(width:geo.size.width * progress)
                    }
            }.frame(height:4)
            HStack(spacing:7) {
                Image(systemName:"lock")
                Text(app.interpreting ? "TableType uses the whole phrase to learn your reach. Setup text stays here." : "Setup taps stay here. The layout stays fixed until you stop the camera.")
                Spacer()
                Text("\(app.setupTaps) taps").monospacedDigit()
            }.font(.system(size:13)).foregroundStyle(Color.soft).padding(.top,10).frame(height:41)
        }.padding(.horizontal,20).padding(.top,15).padding(.bottom,14)
            .background(Color.panel,in:RoundedRectangle(cornerRadius:21))
            .overlay(RoundedRectangle(cornerRadius:21).strokeBorder(Color.rim))
    }
}

struct FloatingKeys: View {
    @ObservedObject var app: Controller
    var body: some View {
        VStack(spacing:9) {
            HStack {
                Circle().fill(app.settingUp ? Color.amber : Color.active).frame(width:7,height:7)
                Text(app.settingUp ? (app.plane == nil ? "Show both hands in typing position" :
                        (app.setupTaps >= 17 && !app.canFinishSetup ? "Finish the phrase or retry" : "Type on your desk · / for ?")) :
                        (app.tip.isEmpty ? (app.uncertain ? "Check the spelling before Space" : app.trackingLabel) : app.tip))
                    .font(.system(size:12,weight:.medium)).lineLimit(1).minimumScaleFactor(0.78)
                Spacer()
                Button("Stop") { app.stop() }.buttonStyle(ControlStyle(fill:.coral,foreground:.ink,height:26))
            }
            if app.settingUp {
                HStack {
                    SetupPhrase(app:app,compact:true)
                    Spacer()
                    if app.plane != nil {
                        Button("Retry") { app.retrySetup() }.buttonStyle(ControlStyle(height:26))
                        if app.canFinishSetup {
                            Button("Finish") { app.finishSetup() }.buttonStyle(ControlStyle(fill:.amber,foreground:.ink,height:26))
                        }
                    }
                }.frame(height:31)
            } else if app.predictive {
                Candidates(app:app)
            }
            if app.interpreting {
                VStack(spacing:9) {
                    if app.settingUp {
                        Text(app.plane == nil ? "Rest both hands in view" : "Type the phrase naturally")
                            .font(.system(size:19,weight:.medium))
                        ProgressView(value:Double(app.setupProgress),total:Double(PhraseFit.targets.count))
                            .progressViewStyle(.linear).tint(.active).padding(.horizontal,28)
                    } else {
                        Text(app.candidate.isEmpty ? "Ready to type" : app.candidate)
                            .font(.system(size:30,weight:.medium)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                    Text(app.settingUp ? "Setup text stays here" : "Tap with your thumb to accept and add a space")
                        .font(.system(size:12)).foregroundStyle(Color.soft)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    .background(Color.white.opacity(0.04),in:RoundedRectangle(cornerRadius:12))
            } else {
                Surface(app:app,overlay:false)
            }
        }.padding(13).frame(width:450,height:237)
            .background(Color.ink.opacity(0.97),in:RoundedRectangle(cornerRadius:19))
            .overlay(RoundedRectangle(cornerRadius:19).strokeBorder(.white.opacity(0.22)))
            .preferredColorScheme(.dark)
    }
}
