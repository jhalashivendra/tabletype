import AppKit
import SwiftUI

@main
struct TableType {
    static func main() {
        let app = NSApplication.shared
        let delegate = Desktop()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class Desktop: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let controller = Controller()
    private let trackpad = TrackpadController()
    private var active: InputSession { trackpad.selected ? trackpad : controller }
    private let keyboardShortcut = ToggleHotkey()
    private var status: NSStatusItem!
    private var window: NSWindow!
    private var floating: NSPanel!
    private var shutdownEvents: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let c = controller
        buildMenu()
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:1030,height:750),
                          styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],
                          backing:.buffered,defer:false)
        window.title = "TableType 0.5"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.appearance = NSAppearance(named:.darkAqua)
        window.isReleasedWhenClosed = false
        window.delegate = self
        let content = NSHostingView(rootView:TableTypeWindow(app:c,pad:trackpad))
        content.safeAreaRegions = []
        window.contentView = content
        let available = NSScreen.main?.visibleFrame.size ?? CGSize(width:1100,height:800)
        window.setContentSize(NSSize(width:min(1030,available.width - 28),height:min(750,available.height - 45)))
        window.contentMinSize = NSSize(width:875,height:627)
        window.center()
        floating = NSPanel(contentRect:NSRect(x:0,y:0,width:450,height:237),
                           styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
        floating.contentView = NSHostingView(rootView:FloatingKeys(app:c))
        floating.isFloatingPanel = true
        floating.level = .floating
        floating.hidesOnDeactivate = false
        floating.isOpaque = false
        floating.backgroundColor = .clear
        floating.isMovableByWindowBackground = true
        floating.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        if let frame = NSScreen.main?.visibleFrame {
            floating.setFrameOrigin(NSPoint(x:frame.maxX-470,y:frame.minY+20))
        }

        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        c.stateDidChange = { [weak self] in self?.updateStatus() }
        trackpad.stateDidChange = c.stateDidChange
        c.shortcut = keyboardShortcut.register { [weak self] in self?.toggle() }
        let center = NSWorkspace.shared.notificationCenter
        for note in [NSWorkspace.willSleepNotification,NSWorkspace.screensDidSleepNotification,NSWorkspace.sessionDidResignActiveNotification] {
            shutdownEvents.append(center.addObserver(forName:note,object:nil,queue:.main) { [weak self] _ in self?.active.stop() })
        }
        shutdownEvents.append(center.addObserver(forName:NSWorkspace.didActivateApplicationNotification,
                                                   object:nil,queue:.main) { [weak c] _ in c?.focusChanged() })
        updateStatus()
        show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        active.stop()
        for token in shutdownEvents { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    }

    func windowWillClose(_ notification: Notification) {
        if trackpad.selected || (controller.running && !controller.live) { active.stop() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    @objc private func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }

    @objc private func toggle() {
        let c = active
        c.toggle()
        if c.running && !c.live { show() }
    }
    private func updateStatus() {
        let c = active
        let symbol = trackpad.selected ? "cursorarrow" : (c.running ? "keyboard.fill" : "keyboard")
        status.button?.image = NSImage(systemSymbolName:symbol,
                                      accessibilityDescription:"TableType")
        let setup = !trackpad.selected && controller.settingUp
        status.button?.title = c.running ? (setup ? " SETUP" : (c.live ? " ON" : " TEST")) : ""
        status.button?.toolTip = "TableType · " + c.stateLabel
        if !trackpad.selected && c.live && c.running { floating.orderFrontRegardless() }
        else { floating.orderOut(nil) }
        if !c.error.isEmpty && !c.running { show() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let info = menu.addItem(withTitle:"TableType 0.5  ·  " + active.stateLabel,action:nil,keyEquivalent:"")
        info.isEnabled = false
        menu.addItem(.separator())
        let start = trackpad.selected ? (trackpad.live ? "Start trackpad" : "Start trackpad practice")
                                     : (controller.live ? "Start typing in apps" : "Start practice")
        let title = (active.running ? "Turn off" : start) +
                    (controller.shortcut ? "    ⌃⌥T" : "")
        menu.addItem(withTitle:title,action:#selector(toggle),keyEquivalent:"").target = self
        menu.addItem(withTitle:"Show TableType",action:#selector(show),keyEquivalent:"").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle:"Quit TableType",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    }
    private func buildMenu() {
        let bar = NSMenu()
        let main = NSMenu()
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = main
        main.addItem(withTitle:"Show TableType",action:#selector(show),keyEquivalent:"").target = self
        main.addItem(withTitle:"Hide TableType",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        main.addItem(withTitle:"Quit TableType",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit = NSMenu(title:"Edit")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = edit
        edit.addItem(withTitle:"Copy",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"Select All",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let windows = NSMenu(title:"Window")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = windows
        windows.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu = bar
    }
}
