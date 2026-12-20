import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// The controller calls send only while the user has opted into live output.
final class TypingOutput {
    static var hasAccess: Bool {
        AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    static func requestAccess() {
        precondition(Thread.isMainThread)
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) {
            _ = CGRequestPostEventAccess()
        }
    }

    // Include the matching US key code for controls that also inspect the
    // physical key. The Unicode character carries the actual text to insert.
    private static let keyCodes: [String: CGKeyCode] = {
        let pairs: [(String,[CGKeyCode])] = [
            ("abcdefghijklmnopqrstuvwxyz", [0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6]),
            ("1234567890", [18,19,20,21,23,22,26,28,25,29]),
            ("!@#$%^&*()", [18,19,20,21,23,22,26,28,25,29]),
            (" ,./'[]-+=;", [49,43,47,44,39,33,30,27,24,24,41]),
            ("\u{5c}\u{60}\u{22}", [42,50,39]),
            ("<>?{}_~:|", [43,47,44,33,30,27,50,41,42])
        ]
        var codes = [String:CGKeyCode]()
        for (keys,values) in pairs {
            for (key,code) in zip(keys,values) { codes[String(key)] = code }
        }
        return codes
    }()

    // Keep the recipient's identity while composing, never its contents.
    static var pendingField: AXUIElement?
    static func cancel() { pendingField = nil }
    static func prepare() -> String? { deliver("") }

    /// A nil result means the events were posted. Apps can still ignore them.
    static func send(_ key: String) -> String? {
        defer { cancel() }
        return deliver(key)
    }
    private static func deliver(_ key: String) -> String? {
        precondition(Thread.isMainThread)
        let backspace = key == "⌫"
        guard backspace || (key.utf8.count <= 32 && key.utf8.allSatisfy({ (32...126).contains($0) })) else {
            return "Only printable characters and Backspace are supported."
        }
        guard hasAccess else { return "Allow TableType in Accessibility settings." }
        guard !IsSecureEventInputEnabled() else { return "Secure input is active." }
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != getpid(), front.isActive else {
            return "Click a text field in another app."
        }

        let pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var owner: pid_t = 0
        guard let field = focusedElement(in: app),
              AXUIElementGetPid(field, &owner) == .success, owner == pid else {
            return "Cannot verify the focused field."
        }
        AXUIElementSetMessagingTimeout(field, 0.15)
        if let reason = blockedReason(for: field) { return reason }

        if let pendingField, !CFEqual(pendingField,field) {
            return "Field changed. Start the word again."
        }
        if key.isEmpty { pendingField = field; return nil }

        guard let source = CGEventSource(stateID: .privateState) else {
            return "Could not create a typing event."
        }
        var events = [CGEvent]()
        for character in key {
            let text = String(character)
            let code = backspace ? CGKeyCode(kVK_Delete) : (keyCodes[text.lowercased()] ?? 0)
            for pressed in [true,false] {
                guard let event = CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:pressed) else {
                    return "Could not create a typing event."
                }
                event.flags = []
                if !backspace, var unit = text.utf16.first {
                    event.keyboardSetUnicodeString(stringLength:1,unicodeString:&unit)
                }
                events.append(event)
            }
        }
        // Discard this tap on focus changes. Never replay it in a later field.
        guard let current = focusedElement(in: app), CFEqual(current, field),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              !IsSecureEventInputEnabled() else {
            return "Focus changed or secure input is active."
        }
        for event in events { event.postToPid(pid) }
        return nil
    }

    private static func focusedElement(in app: AXUIElement) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    private static func blockedReason(for field: AXUIElement) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(field, kAXRoleAttribute as CFString, &raw) == .success,
              let role = raw as? String else { return "Cannot verify the field type." }
        var subrole: CFTypeRef?
        switch AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole) {
        case .success:
            guard let name = subrole as? String,
                  name != kAXSecureTextFieldSubrole,
                  !name.localizedCaseInsensitiveContains("secure"),
                  !name.localizedCaseInsensitiveContains("password") else {
                return "Typing is blocked in secure fields."
            }
        case .attributeUnsupported, .noValue:
            break // Standard text areas often have no subrole.
        default:
            return "Cannot verify the field type."
        }

        // Custom controls can mark protected content separately from their subrole.
        let protection = NSAccessibility.Attribute.containsProtectedContent.rawValue as CFString
        var protected: CFTypeRef?
        switch AXUIElementCopyAttributeValue(field, protection, &protected) {
        case .success:
            guard (protected as? Bool) == false else { return "This field is protected." }
        case .attributeUnsupported, .noValue:
            break
        default:
            return "Cannot verify field protection."
        }

        // Check write capability without retrieving any text, selection, or clipboard data.
        func writable(_ attribute: String) -> Bool {
            var allowed = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(field, attribute as CFString, &allowed) == .success
                && allowed.boolValue
        }
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole:
            if writable(kAXValueAttribute) || writable(kAXSelectedTextAttribute) { return nil }
        case "AXWebArea", kAXGroupRole:
            // Some web editors expose the editable document instead of a text area.
            if writable(kAXSelectedTextAttribute) { return nil }
        default:
            break
        }
        return "Click an editable text field."
    }
}

/// Register just Control–Option–T. Carbon sends a release once per key press.
final class ToggleHotkey {
    private let identifier = EventHotKeyID(signature: 0x54545950, id: 1) // TTYP
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (() -> Void)?

    func register(_ action: @escaping () -> Void) -> Bool {
        precondition(Thread.isMainThread)
        if hotkey != nil {
            self.action = action
            return true
        }
        let target = GetApplicationEventTarget()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyReleased))
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<ToggleHotkey>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                    EventParamType(typeEventHotKeyID), nil,
                                    MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == owner.identifier.signature, id.id == owner.identifier.id else {
                return OSStatus(eventNotHandledErr)
            }
            owner.action?()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }
        guard RegisterEventHotKey(UInt32(kVK_ANSI_T), UInt32(controlKey | optionKey),
                                  identifier, target, 0, &hotkey) == noErr else {
            unregister()
            return false
        }
        self.action = action
        return true
    }

    private func unregister() {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
        hotkey = nil
        handler = nil
        action = nil
    }

    deinit { unregister() }
}
