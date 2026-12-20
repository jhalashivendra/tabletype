import AppKit
import SwiftUI

final class Controller: ObservableObject {
    @Published var devices: [(id:String,name:String)] = []
    @Published var deviceID = ""
    @Published var running = false
    @Published var live = false
    @Published var preferencesVisible = false
    @Published var copied = false
    @Published var correctionVisible = false {
        didSet { resetGesture() }
    }
    @Published var correction = ""
    @Published private(set) var learned = false
    @Published var shortcut = false
    @Published var requestingAccess = false
    @Published var method: Method = .tap {
        didSet {
            resetGesture()
            if method != .tap { setSound(false) }
        }
    }
    @Published var sound = false
    @Published var sensitivity: Double = 0.55
    @Published var delay: Double = 0.62
    @Published var predictive = true
    @Published var practice = ""
    @Published var layer = Layer()
    @Published var tip = ""
    @Published var error = ""
    @Published var image: CGImage?
    @Published var tips: [HandPoint] = []
    @Published var hovering = Set<Int>()
    @Published var pressed: Int?
    @Published var fps = 0
    @Published var holdProgress = 0.0
    @Published private(set) var plane: Plane?
    @Published private(set) var layoutLocked = false
    @Published private(set) var setupProgress = 0
    @Published private(set) var setupTaps = 0
    @Published private(set) var canFinishSetup = false
    @Published private(set) var setupNotice = ""
    var settingUp: Bool { running && !layoutLocked }
    var setupKey: Pad? {
        guard settingUp, plane != nil, setupProgress < PhraseFit.targets.count else { return nil }
        return PhraseFit.targets[setupProgress]
    }
    @Published private(set) var mirror = true
    @Published var choices = [String]()
    @Published var selected = 0
    @Published var literal = ""

    @Published private(set) var contacts = 0
    var onContact: ((Contact, Double) -> Void)?
    func feedImpact(_ time: Double) {
        guard useSound, plane != nil, time >= ignoreMotionUntil else { return }
        timed.addImpact(time)
    }
    var stateDidChange: (() -> Void)?
    private let camera = HandCamera()
    private let output: (String) -> String?
    private let check: () -> String?
    private var motion = Motion()
    private var intent = IntentWindow()
    private var revisitAt = Double.infinity
    private var previousPeak: Double?
    private var setupTraces: [FingerTrace?] = []
    var interpreting: Bool { predictive && method == .tap }
    var motionSpan: Double { intent.span }
    var motionFrames: Int { intent.frameCount }
    func trail(for p:HandPoint) -> [CGPoint] { intent.trail(for:p) }
    private let sensor = ImpactSensor()
    private var timed = TimedMotion()
    private let testMode: Bool
    private var initialViews: [(time:Double, plane:Plane)] = []
    // A valid alignment must explain at least two thirds of the contacts.
    private let setupLimit = PhraseFit.targets.count * 3 / 2
    private var setupPoints: [CGPoint] = []
    private var primaryPoints: [CGPoint] = []
    private var substitutions = 0
    private var pendingFit: PhraseFit?
    private var ignoreMotionUntil = -Double.infinity
    // Language learning can change suggestions, never physical hit regions.
    private let physicalKeys = KeyModel()
    private var keys = KeyModel()
    private let decoder: Predictor
    private var useSound: Bool { sound && method == .tap && running }
    private var lastTick = 0.0, tickCount = 0
    private var lastFrameTime = -Double.infinity
    private var lastPressed = -Double.infinity
    private var lastFocusChange = -Double.infinity
    private var storage: UserDefaults?
    private var orientationSamples = [Double]()
    private var lastSeen = -Double.infinity
    private var verbatimToken = false
    private var priorWord: (taps:[Strike], displayed:String, ending:String)?
    private var lastLetter = -Double.infinity
    var canCorrect: Bool {
        guard running, layoutLocked, predictive, !live else { return false }
        if !literal.isEmpty { return decoder.input.count > 1 }
        guard let priorWord else { return false }
        return priorWord.taps.count > 1 && practice.hasSuffix(priorWord.displayed+priorWord.ending)
    }
    var validCorrection: Bool {
        let count = literal.isEmpty ? (priorWord?.taps.count ?? 0) : decoder.input.count
        return canCorrect && (2...24).contains(correction.utf8.count) &&
            correction.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) &&
            abs(count-correction.utf8.count) <= 2
    }
    func beginCorrection() {
        guard canCorrect else { return }
        correction = literal.isEmpty ? priorWord?.displayed ?? "" : candidate
        correctionVisible = true
    }
    func applyCorrection() {
        guard validCorrection else { return }
        let taps: [Strike]
        let ending: String
        if !literal.isEmpty {
            taps = decoder.input
            ending = ""
        } else if let old = priorWord {
            taps = old.taps
            ending = old.ending
            practice.removeLast(old.displayed.count+ending.count)
        } else { return }
        decoder.teach(correction,from:taps)
        if taps.count == correction.utf8.count {
            for (ch,tap) in zip(correction.lowercased().utf8,taps) {
                let key = Pad.letters[Int(ch-97)]
                keys.observe(key:key,location:tap.point,confirmed:true)
                intent.learn(key,from:tap.motion?.trace)
            }
        }
        practice = String((practice+correction+ending).suffix(1200))
        priorWord = (taps,correction,ending)
        decoder.remember(correction,explicit:true)
        resetWord()
        learned = true
        correctionVisible = false; correction = ""
    }
    var candidate: String { choices.indices.contains(selected) ? choices[selected] : literal }
    var stateLabel: String {
        if !running { return "Camera off" }
        if plane == nil { return "Finding hands" }
        if settingUp { return interpreting ? "Learning your reach" : "Keyboard setup" }
        return live ? "Typing in apps" : "Practice"
    }
    var trackingLabel: String {
        if !running { return "Camera off" }
        if image == nil { return "Starting camera" }
        if layoutLocked { return interpreting ? "Reading motion" : "Layout locked" }
        if plane == nil { return "Finding hands" }
        return interpreting ? "Learning your reach" : "Keyboard setup"
    }
    var uncertain: Bool {
        !literal.isEmpty && literal.count >= 3 && !decoder.boundaryLikely && selected == 0
    }
    private var clippedKeys: Bool {
        guard let plane else { return false }
        let transform = plane.transform
        let safe = CGRect(x:0.015,y:0.015,width:0.97,height:0.97)
        return [CGPoint(x:1.5,y:0.5),CGPoint(x:10.5,y:0.5),CGPoint(x:2,y:1.5),CGPoint(x:11,y:1.5),CGPoint(x:2.75,y:3.5),
                CGPoint(x:8.75,y:3.5),CGPoint(x:7.5,y:4.5)].contains { !safe.contains(transform.screen($0)) }
    }
    var guidance: String {
        if tips.isEmpty {
            return layoutLocked ? "Bring your hands back into view." :
                "Tilt the camera toward the desk until both hands are in view."
        }
        if plane == nil { return "Rest both hands in typing position for a moment." }
        if settingUp {
            if !setupNotice.isEmpty { return setupNotice }
            if method == .hold { return "Hold one index finger over each key. Use the slash key for the question mark." }
            if interpreting { return "Use a thumb for spaces. For the question mark, tap where / would be." }
            return "Tap the phrase on your desk. Use the slash key for the question mark."
        }
        if clippedKeys && !interpreting { return "Some keys are out of view. Stop and restart with more of the desk visible." }
        if method == .hold { return "Point with your index finger and hold still." }
        if correctionVisible { return "Desk input paused while you correct the word." }
        if tips.count < 5 { return "Keep fingertips and knuckles in view." }
        if uncertain { return live ? "Check the word before tapping Space." : "Check the spelling or choose Fix word." }
        if live { return "Focus a text field in another app." }
        if interpreting { return "Type naturally. A thumb tap accepts the word and adds a space." }
        if contacts == 0 { return "Tap the desk, then lift your finger." }
        return predictive ? "Use a thumb for Space." : "Typing one key at a time."
    }
    var cameraSize: CGSize {
        guard let image else { return CGSize(width:1280,height:720) }
        return CGSize(width:image.width,height:image.height)
    }

    init(test: Bool = false, language: Language = .shared,
         check: @escaping () -> String? = TypingOutput.prepare,
         output: @escaping (String) -> String? = TypingOutput.send) {
        self.testMode = test
        self.output = output
        self.check = check
        self.decoder = Predictor(language)
        if !test {
            let db = UserDefaults.standard
            storage = db
            devices = HandCamera.devices()
            let preferred = db.string(forKey:"camera") ?? ""
            deviceID = devices.contains(where: { $0.id == preferred }) ? preferred : (devices.first?.id ?? "")
            sensitivity = db.object(forKey:"sensitivity") as? Double ?? 0.55
            delay = db.object(forKey:"delay") as? Double ?? 0.62
            method = Method(rawValue:db.string(forKey:"method") ?? "") ?? .tap
            predictive = db.object(forKey:"predictive") as? Bool ?? true
        }
        sensor.onImpact = { [weak self] t in
            self?.feedImpact(t)
        }
        sensor.onError = { [weak self] message in
            self?.sound = false
            self?.fail(message)
        }
        camera.onFrame = { [weak self] in self?.receive($0) }
        camera.onError = { [weak self] message in self?.fail(message) }
    }

    private func fail(_ message: String) {
        stop()
        error = message
        stateDidChange?()
    }
    func choose(_ id: String) {
        guard !running else { return }
        deviceID = id
        storage?.set(id, forKey:"camera")
        live = false; requestingAccess = false; error = ""
    }
    func refresh() {
        devices = HandCamera.devices()
        if !devices.contains(where:{ $0.id == deviceID }) { choose(devices.first?.id ?? "") }
    }
    private func save() {
        storage?.set(sensitivity,forKey:"sensitivity")
        storage?.set(delay,forKey:"delay")
        storage?.set(method.rawValue,forKey:"method")
        storage?.set(predictive,forKey:"predictive")
    }
    private func resetGesture() {
        timed = TimedMotion(); motion.reset(); holdProgress = 0
        intent.clearFrames(); revisitAt = .infinity; previousPeak = nil
    }
    private func resetWord(context:Bool = false) {
        literal = ""; choices = []; selected = 0; lastLetter = -Double.infinity; revisitAt = .infinity
        decoder.reset(clearHistory:context)
        TypingOutput.cancel()
        if context { verbatimToken = false }
    }
    func clear() {
        resetWord(context:true); practice = ""; tip = ""; priorWord = nil; contacts = 0; learned = false
    }
    func setSound(_ value: Bool) {
        sound = value
        resetGesture()
        if useSound { sensor.start() }
        else { sensor.stop() }
    }
    func toggle() {
        if running { stop(); return }
        if live && !TypingOutput.hasAccess { live = false; requestingAccess = true }
        resetSetup()
        running = true; contacts = 0
        error = ""; tip = ""; lastTick = 0; tickCount = 0
        stateDidChange?()
        camera.start(deviceID:deviceID.isEmpty ? nil : deviceID)
        if useSound { sensor.start() }
    }

    func stop() {
        running = false
        correctionVisible = false; correction = ""; priorWord = nil
        decoder.forgetExamples(); learned = false
        camera.stop(); sensor.stop()
        image = nil; tips = []; fps = 0; tip = ""
        hovering = []; pressed = nil
        lastPressed = -Double.infinity
        resetSetup()
        resetGesture(); resetWord(context:true)
        layer = Layer()
        save()
        stateDidChange?()
    }
    func focusChanged() {
        guard live else { return }
        resetGesture(); resetWord(context:true); tip = ""
        layer = Layer()
        lastFocusChange = ProcessInfo.processInfo.systemUptime
    }
    func changeLive(_ value: Bool) {
        if value && !TypingOutput.hasAccess {
            requestingAccess = true
            TypingOutput.requestAccess()
            return
        }
        requestingAccess = false
        correctionVisible = false; priorWord = nil; learned = false
        live = value
        layer = Layer(); resetGesture(); resetWord(context:true)
        tip = ""; pressed = nil
        stateDidChange?()
    }

    // The initial estimate is held fixed while the phrase is typed. The
    // completed fit is installed once, and only stopping removes that lock.
    private func resetSetup() {
        layoutLocked = false; plane = nil; pendingFit = nil
        intent = IntentWindow(); setupTraces.removeAll()
        setupProgress = 0; setupTaps = 0; setupNotice = ""; canFinishSetup = false
        initialViews.removeAll(); setupPoints.removeAll(); primaryPoints.removeAll(); substitutions = 0
        orientationSamples.removeAll(); lastSeen = -Double.infinity
        ignoreMotionUntil = -Double.infinity; lastFocusChange = -Double.infinity
        lastFrameTime = -Double.infinity
        keys = KeyModel(); layer = Layer()
        hovering = []; pressed = nil; lastPressed = -Double.infinity
        resetGesture()
    }
    func retrySetup() {
        guard settingUp else { return }
        resetSetup()
        stateDidChange?()
    }
    private func findStartingView(_ points:[HandPoint], time:Double) {
        guard settingUp, plane == nil else { return }
        // Sample independent views instead of letting a single arrival pose
        // determine the whole session. Reject major changes while settling.
        var estimator = AutoLayout()
        guard let view = estimator.update(points:points,time:time,size:cameraSize),
              estimator.confidence >= 0.50 else {
            if let last = initialViews.last, time-last.time > 0.14 { initialViews.removeAll() }
            return
        }
        if let last = initialViews.last {
            let pitch = view.pitch(in:cameraSize)
            let movement = zip(last.plane.corners,view.corners).map {
                $0.scaled(cameraSize).distance($1.scaled(cameraSize))
            }.sorted()
            if time <= last.time || time-last.time > 0.19 || movement[1] > 1.45*pitch {
                initialViews.removeAll()
            }
        }
        initialViews.append((time,view))
        initialViews.removeAll { time-$0.time > 0.48 }
        guard let first = initialViews.first, time-first.time >= 0.22, initialViews.count >= 4 else { return }
        let middle = initialViews.count/2
        let stable = Plane(corners:(0..<4).map { i in
            let x = initialViews.map { $0.plane.corners[i].x }.sorted()
            let y = initialViews.map { $0.plane.corners[i].y }.sorted()
            return CGPoint(x:x[middle],y:y[middle])
        })
        guard stable.valid else { return }
        intent.finishHome()
        plane = stable
        initialViews.removeAll()
        resetGesture()
        stateDidChange?()
    }
    private func trace(_ event:Contact, time:Double) -> FingerTrace? {
        guard let hand = event.hand, let finger = event.finger, method == .tap else { return nil }
        return FingerTrace(time:event.peakTime ?? time,hand:hand,finger:finger,
                           point:event.location,alternatives:event.alternatives)
    }

    private func setupContact(_ event:Contact, time:Double) {
        guard let seed = plane, settingUp, event.location.x.isFinite, event.location.y.isFinite else { return }
        // A conventional Shift + / and a single / both denote the final ?.
        guard setupPoints.count < setupLimit else { return }
        // If fingers move together the winning contact can be on the wrong
        // hand. During setup only, also try a strong measured alternative close
        // to the prompt. Never substitute a synthetic key centre for a tap.
        var point = event.location
        if let next = setupKey, next.letter, substitutions < 4,
           point.distance(next.center) > 1.8 {
            let possible = event.alternatives.filter {
                $0.penalty < 1.5 && $0.point.distance(next.center) < 0.95
            }
            if let alternative = possible.min(by: {
                $0.point.distance(next.center) + Double($0.penalty)*0.4 <
                $1.point.distance(next.center) + Double($1.penalty)*0.4
            }) {
                point = alternative.point
                substitutions += 1
            }
        }
        setupTraces.append(trace(event,time:time))
        primaryPoints.append(event.location)
        setupPoints.append(point)
        setupTaps = setupPoints.count
        var fit = PhraseFit.estimate(seed:seed,contacts:primaryPoints)
        if substitutions > 0, let guided = PhraseFit.estimate(seed:seed,contacts:setupPoints),
           guided.matches > (fit?.matches ?? 0) {
            fit = guided
        }
        let n = PhraseFit.targets.count
        let progress = fit?.coverage ?? PhraseFit.progress(contacts:setupPoints)
        setupProgress = min(n-1,max(0,progress))
        if let fit, setupTaps >= n-2, fit.coverage >= n-1 {
            pendingFit = fit
            canFinishSetup = true
            // A good fit and a tap near the final punctuation must agree.
            // An extra tap earlier in the phrase cannot turn on live output.
            if fit.coverage == n,
               let p = fit.plane.transform.keyboard(seed.transform.screen(event.location)),
               p.distance(PhraseFit.targets[n-1].center) < 1.55 {
                finishSetup()
                return
            }
        } else {
            pendingFit = nil; canFinishSetup = false
        }
        if setupPoints.count == setupLimit && !canFinishSetup {
            setupNotice = "I couldn’t match that phrase. Choose Try again."
        } else if canFinishSetup {
            setupNotice = "Tap / for the question mark, or choose Finish if you already did."
        } else if setupPoints.count >= n {
            setupNotice = "Too few matching taps. Finish the phrase or choose Try again."
        } else if setupPoints.count >= 5 && progress < 2 {
            setupNotice = "Keep typing the phrase. Lift your fingers between taps."
        } else { setupNotice = "" }
        lastPressed = time; pressed = event.key
    }
    func finishSetup() {
        guard settingUp, canFinishSetup, let fit = pendingFit, fit.plane.valid,
              setupTaps >= PhraseFit.targets.count - 2 else { return }
        for pair in fit.alignmentPairs where setupTraces.indices.contains(pair.observation) {
            intent.learn(PhraseFit.targets[pair.target],from:setupTraces[pair.observation])
        }
        intent.finishSetupPose()
        installLayout(fit.plane)
    }
    private func installLayout(_ fixed:Plane) {
        plane = fixed
        setupTraces.removeAll()
        layoutLocked = true
        pendingFit = nil; setupPoints.removeAll(); initialViews.removeAll(); primaryPoints.removeAll(); substitutions = 0
        canFinishSetup = false; setupNotice = ""; setupTaps = 0; setupProgress = 0
        lastPressed = -Double.infinity; contacts = 0; pressed = nil; hovering = []
        // Drain the final release, including any delayed microphone events.
        ignoreMotionUntil = lastFrameTime + 0.28
        resetGesture(); resetWord(context:true); layer = Layer()
        stateDidChange?()
    }
    // Isolated decoder benchmarks and historical clips lack a setup phrase.
    // Production controllers cannot use this entry point.
    func useTestLayout(_ fixed:Plane) {
        precondition(testMode && running && fixed.valid)
        installLayout(fixed)
        ignoreMotionUntil = -Double.infinity
    }

    /// The projected direction of the fingers distinguishes a front-facing
    /// camera from one looking over the typist's shoulder. Lock once per view.
    private func orient(_ raw:[HandPoint], time:Double) -> [HandPoint] {
        if plane == nil {
            if time-lastSeen > 0.9 { orientationSamples = [] }
            if !raw.isEmpty { lastSeen = time }
        }
        if plane == nil && orientationSamples.count < 5 {
            let directions = raw.filter { $0.finger != 0 }.map { $0.tip.y-$0.base.y }.sorted()
            if directions.count >= 4 {
                let v = directions[directions.count/2]
                if abs(v) > 0.015 { orientationSamples.append(v) }
                let flag = orientationSamples.reduce(0,+) >= 0
                if mirror != flag { mirror = flag; initialViews.removeAll(); intent = IntentWindow(); resetGesture() }
            }
        }
        guard mirror else { return raw }
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x:1-p.x,y:p.y) }
        return raw.map { p in HandPoint(hand:p.hand, finger:p.finger,
            tip:flip(p.tip),base:flip(p.base),confidence:p.confidence,dip:p.dip.map(flip),pip:p.pip.map(flip)) }
    }

    func receive(_ frame: HandFrame) {
        guard running else { return }
        let time = frame.timestamp
        lastFrameTime = time
        image = frame.image
        if lastTick == 0 { lastTick = time }
        tickCount += 1
        if time - lastTick >= 1 {
            fps = Int((Double(tickCount)/(time-lastTick)).rounded())
            lastTick = time; tickCount = 0
        }
        if time-lastPressed > 0.19 && pressed != nil { pressed = nil }
        let mapped = orient(frame.points,time:time)
        tips = mapped
        // Retain every delivered frame's hand landmarks, independently of
        // the short down/up detector. A hit never empties this time window.
        if !correctionVisible {
            intent.observe(mapped,at:time,samplingHome:plane == nil)
        }
        if plane == nil { findStartingView(mapped,time:time) }
        else if settingUp && method == .tap && !setupPoints.isEmpty {
            intent.sampleSetupPose(mapped, at:time)
        }
        guard let plane else { return }
        let t = plane.transform
        let focus = mapped.filter { method == .tap || $0.finger == 1 }
        hovering = Set(focus.compactMap { p in
            guard let pos = t.keyboard(p.tip) else { return nil }
            return physicalKeys.classify(pos)
        })
        guard !correctionVisible, time >= ignoreMotionUntil,
              settingUp || !live || time > lastFocusChange + 0.25 else { return }
        let event: Contact?
        if useSound {
            event = timed.update(points:mapped,time:time,size:cameraSize,plane:plane,
                                 model:physicalKeys,sensitivity:sensitivity,free:settingUp || interpreting)
        } else {
            let (observations,adjusted) = interpreting ?
                intent.detectionInput(mapped,setting:sensitivity,pitch:plane.pitch(in:cameraSize),size:cameraSize) :
                (mapped,sensitivity)
            event = motion.update(points:observations,time:time,size:cameraSize,plane:plane,
                                  model:physicalKeys,method:method,sensitivity:adjusted,delay:delay,free:settingUp || interpreting)
        }
        if method == .hold { holdProgress = motion.progress }
        if let event { press(event,time:time) }
        else if time >= revisitAt {
            revisitAt = .infinity
            reviseIfPending()
        }
    }

    private func reviseIfPending() {
        guard interpreting, layoutLocked, let plane, selected == 0, !literal.isEmpty,
              decoder.revise(using:intent,plane:plane,model:keys) else { return }
        rerank()
    }

    private func rerank() {
        literal = decoder.raw
        choices = decoder.options
        selected = 0
        if choices.isEmpty { TypingOutput.cancel() }
    }
    func pick(_ i:Int) {
        guard running,layoutLocked,choices.indices.contains(i) else { return }
        selected = i
        commit(explicit:true)
    }
    private func cycle(_ step:Int) {
        if !choices.isEmpty { selected = (selected + step + choices.count) % choices.count }
    }
    // A complete word goes only to the same editable field where it began.
    // A correction never deletes previously posted text.
    private func commit(_ ending:String = "",explicit:Bool = false) {
        let word = candidate
        let batch = word+ending
        guard !batch.isEmpty else { return }
        if live {
            if let message = output(batch) {
                tip = message; resetWord(context:true); return
            }
        } else if batch == "⌫" {
            if !practice.isEmpty { practice.removeLast() }
        } else { practice = String((practice+batch).suffix(1200)) }
        tip = ""
        if !live {
            if !word.isEmpty && !word.contains(" ") {
                priorWord = (decoder.input,word,ending)
            } else if ending == " ", priorWord?.ending == "" {
                priorWord?.ending = " "
            } else { priorWord = nil }
        }
        if !word.isEmpty {
            if explicit && !word.contains(" ") { decoder.teach(word,from:decoder.input) }
            if (explicit || decoder.confident), !word.contains(" "), word.utf8.count == decoder.input.count {
                for (letter,stroke) in zip(word.lowercased().utf8,decoder.input) where (97...122).contains(letter) {
                    keys.observe(key:Pad.letters[Int(letter-97)],location:stroke.point)
                }
            }
            decoder.remember(word,explicit:explicit)
        }
        resetWord(context:[".","?","!","\n","⌫"].contains(ending))
    }

    func press(_ event: Contact, time:Double) {
        guard running, !correctionVisible, plane != nil, Pad.all.indices.contains(event.key) else { return }
        if !layoutLocked {
            setupContact(event,time:time)
            return
        }
        if live, let message = check() {
            resetWord(context:true); tip = message; return
        }
        tip = ""
        let evidence:MotionEvidence?
        if interpreting, let trace = trace(event,time:time), let plane {
            evidence = intent.evidence(trace,on:plane)
        } else { evidence = nil }
        var id = event.key
        if let evidence, !verbatimToken, !layer.shift {
            let physical = Pad.all[id]
            let approximate = physicalKeys.classify(evidence.point)
            // Preserve the number row. For a finger drifting into the space
            // bar or a modifier, prefer an observed hand-relative letter.
            let bottomCrossing = physical.rect.minY >= 4 && event.finger != 0
            let border = !physical.letter && physical.normal != "⌫" &&
                physical.normal != "↩" && !physical.printable
            let drift = evidence.offset.distance(.zero)
            if let approximate, Pad.all[approximate].letter,
               (event.outside || bottomCrossing || (physical.rect.minY > 0 && drift > 0.33 &&
                (physical.letter || border || physical.center.distance(event.location) > 0.22))) {
                id = approximate
            } else if event.outside || bottomCrossing || border ||
                        (!physical.letter && physical.rect.minY > 0 && physical.printable) {
                // A curled finger can cross into a control or punctuation
                // region. Keep a close letter hypothesis for the whole word.
                // Real thumb taps never pass through this branch.
                let nearest = Pad.letters.min {
                    $0.center.distance(evidence.point) < $1.center.distance(evidence.point)
                }
                let radius = event.outside || bottomCrossing ? 1.42 : (border ? 1.04 : 0.91)
                if let nearest, evidence.point.distance(nearest.center) < radius,
                   event.outside || bottomCrossing || physical.center.distance(event.location) > 0.24 {
                    id = nearest.id
                } else if event.outside { return }
            }
        } else if event.outside { return }
        reviseIfPending()
        let previous = previousPeak
        previousPeak = event.peakTime ?? time
        contacts += 1; learned = false; onContact?(event,time)
        // At the outer border of a letter row, let the language model
        // consider the intended letter rather than ending a word at a seam.
        let initial = Pad.all[id]
        let nearText = !literal.isEmpty
        let margin = nearText ? 1.12 : 0.93
        if predictive, !verbatimToken, !layer.shift, method == .tap, event.finger != 0,
           initial.rect.minY > 0, !initial.letter, initial.normal != "⌫",
           let adjacent = Pad.letters.min(by: { keys.center($0).distance(event.location) < keys.center($1).distance(event.location) }),
           keys.center(adjacent).distance(event.location) < margin,
           (initial.center.distance(event.location) > 0.21 ||
            (initial.normal == " " && nearText && !decoder.boundaryLikely)) {
            let bottomEdge = initial.normal == " " && event.location.y >= 4.18
            if !bottomEdge { id = adjacent.id }
        }
        pressed = id; lastPressed = time
        guard let char = layer.press(id) else { return }
        switch char {
        case "⌫":
            if decoder.input.isEmpty { commit("⌫") }
            else { decoder.backspace(model:keys); rerank() }
        case "⇥","→","↓","⌥": cycle(1)
        case "←","↑": cycle(-1)
        case "⌘","⌃","fn":
            // These positions never emit operating-system shortcuts.
            break
        case "↩":
            commit(live ? "" : "\n",explicit:true)
        default:
            // At the boundary with the letter row, keep the physical digit
            // as a possible spelling. The decoder can reconsider that one
            // contact if the other fingers form a word. Pure numbers win.
            let ambiguousRow = evidence.map { $0.point.y > 0.89 || event.location.y > 0.51 } ?? false
            let numericRun = !literal.isEmpty && literal.allSatisfy { $0.isNumber }
            let edgeDigit = method == .tap && event.finger != 0 && char.first?.isNumber == true &&
                (event.location.y >= 0.72 || ambiguousRow) &&
                (literal.last?.isNumber != true || (ambiguousRow && !numericRun))
            if predictive && (Pad.all[id].letter || edgeDigit) && !verbatimToken {
                var omitted: [Float]?
                if let evidence, let plane {
                    omitted = intent.omission(after:previous,before:evidence.trace.time,on:plane)
                }
                decoder.append(Strike(raw:char,point:evidence?.point ?? event.location,finger:event.finger,
                                      alternatives:evidence?.alternatives ?? event.alternatives,
                                      pause:method == .tap && event.finger != nil ? max(0,time-lastLetter) : 0,
                                      motion:evidence,precedingOmission:omitted),model:keys)
                lastLetter = time
                if evidence != nil { revisitAt = time + 0.19 }
                rerank()
                if literal.count >= 24 { commit(); verbatimToken = true }
            } else {
                let hadWord = !literal.isEmpty
                commit(char,explicit:selected != 0)
                if char == " " { verbatimToken = false }
                else if char.first?.isNumber == true || "@/_'".contains(char) ||
                            (char == "." && hadWord) { verbatimToken = true }
            }
        }
    }
}
