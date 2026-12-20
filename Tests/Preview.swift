import SwiftUI
import AppKit
// Off-screen smoke test. No device discovery, no camera or Accessibility prompts.
@main struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let c = Controller(test:true,language:Language(folder:URL(fileURLWithPath:"Resources")))
        c.devices = [("demo","Built-in camera")]
        c.deviceID = "demo"
        c.shortcut = true
        let root = NSHostingView(rootView:MainWindow(app:c,openTrackpad:{}))
        root.safeAreaRegions = []
        root.appearance = NSAppearance(named:.darkAqua)
        root.frame = NSRect(x:0,y:0,width:1030,height:750)
        let w = NSWindow(contentRect:root.frame,styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.appearance = NSAppearance(named:.darkAqua)
        w.contentView = root
        func snapshot(_ name:String) throws {
            RunLoop.main.run(until:Date().addingTimeInterval(0.12))
            root.layoutSubtreeIfNeeded()
            let rep = root.bitmapImageRepForCachingDisplay(in:root.bounds)!
            root.cacheDisplay(in:root.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/\(name).png"))
        }
        try snapshot("startup")
        w.setContentSize(NSSize(width:875,height:627))
        try snapshot("small-window")
        w.setContentSize(NSSize(width:1030,height:750))
        if CommandLine.arguments.count == 2, let image = NSImage(contentsOfFile:CommandLine.arguments[1])?.cgImage(forProposedRect:nil,context:nil,hints:nil) {
            c.running = true
            let points = try HandCamera.detect(in:image)
            for i in 0..<15 {
                c.receive(HandFrame(image:image,points:points,timestamp:Double(i)/30))
            }
            precondition(c.plane != nil && c.settingUp)
            try snapshot("setup")
            for (i,pad) in PhraseFit.targets.enumerated() {
                c.press(Contact(key:pad.id,location:pad.center,strength:1),time:1+Double(i)*0.24)
            }
            c.finishSetup()
            precondition(c.layoutLocked && c.practice.isEmpty && c.literal.isEmpty && c.contacts == 0)
            for (i,letter) in "wprld".enumerated() {
                let pad = Pad.all.first { $0.normal == String(letter) }!
                c.press(Contact(key:pad.id,location:pad.center,strength:1),time:6+Double(i)*0.24)
            }
            precondition(c.candidate == "world" && c.choices.contains("wprld"))
            try snapshot("typing-test")
            let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:450,height:237),
                                styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
            let keyboard = NSHostingView(rootView:FloatingKeys(app:c))
            panel.contentView = keyboard
            RunLoop.main.run(until:Date().addingTimeInterval(0.1))
            let rep = keyboard.bitmapImageRepForCachingDisplay(in:keyboard.bounds)!
            keyboard.cacheDisplay(in:keyboard.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/floating.png"))
        }
    }
}
