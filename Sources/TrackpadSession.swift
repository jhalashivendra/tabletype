import SwiftUI

/// Only the selected input mode can start its camera. Switching modes stops
/// capture, releases any drag and leaves the new mode off until explicitly started.
protocol InputSession: AnyObject {
    var running: Bool { get }
    var live: Bool { get }
    var error: String { get }
    var stateLabel: String { get }
    func toggle()
    func stop()
}
extension Controller: InputSession {}
extension TrackpadController: InputSession {}

struct TableTypeWindow: View {
    @ObservedObject var app: Controller
    @ObservedObject var pad: TrackpadController

    var body: some View {
        if pad.selected {
            TrackpadView(pad:pad,shortcut:app.shortcut) { pad.select(false,keyboard:app) }
        } else {
            MainWindow(app:app) { pad.select(true,keyboard:app) }
        }
    }
}

extension TrackpadController {
    func select(_ value: Bool, keyboard: Controller) {
        guard selected != value else { return }
        if value {
            if keyboard.running { keyboard.stop() }
            keyboard.preferencesVisible = false
            devices = keyboard.devices
            deviceID = keyboard.deviceID
        } else {
            stop()
        }
        error = ""
        selected = value
        stateDidChange?()
    }
}
