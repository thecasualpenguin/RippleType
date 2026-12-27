import AppKit
import Carbon.HIToolbox

final class Shortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var current: HotKey?
    private let action: () -> Void
    var registered: Bool { hotKey != nil }

    init(action: @escaping () -> Void) {
        self.action = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let target = GetApplicationEventTarget()
        InstallEventHandler(target, { _, event, user in
            guard let user, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard key.signature == 0x52505459 && key.id == 1 else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Shortcut>.fromOpaque(user).takeUnretainedValue().action()
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    // Acquire first so a rejected change never removes a working shortcut.
    func register(_ value: HotKey) -> Bool {
        guard handler != nil else { return false }
        if current?.code == value.code, current?.modifiers == value.modifiers { return true }
        var next: EventHotKeyRef?
        let status = RegisterEventHotKey(value.code, value.modifiers,
            EventHotKeyID(signature: 0x52505459, id: 1), GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &next)
        guard status == noErr, let next else { return false }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = next
        current = value
        return true
    }
    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

private func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
    return value
}

protocol TextDestination {
    var name: String { get }
    func validate() throws
    func confirmResume() throws
    func send(_ addition: String) throws
    func paste(_ text: String) throws
}

extension TextDestination {
    func confirmResume() throws { try validate() }
}

struct FieldPolicy {
    static let weChat = "com.tencent.xinWeChat"

    static func editable(role: String?, subrole: String?, selection: Bool,
                         writableValue: Bool = false, hasTextRange: Bool = false,
                         hasCaret: Bool = false, enabled: Bool = true, protected: Bool = false) -> Bool {
        guard enabled, !protected, subrole != kAXSecureTextFieldSubrole, role != "AXSecureTextField" else { return false }
        return [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role ?? "")
            || subrole == "AXSearchField" || selection
            || (hasTextRange && (writableValue || (hasCaret && opaque(role))))
    }

    static func opaque(_ role: String?) -> Bool {
        ["AXWindow", "AXGroup", "AXScrollArea", "AXUnknown", "AXLayoutArea"].contains(role ?? "")
    }

    static func canUseWindow(bundle: String?, allowed: Set<String>, focusedRole: String?,
                             standard: Bool, modal: Bool, secure: Bool, textClick: Bool = false) -> Bool {
        guard let bundle, (allowed.contains(bundle) || textClick), standard, !modal, !secure else { return false }
        // Only missing editors or an opaque container qualify. A real non-text
        // control (button, list, etc.) must never turn into a window target.
        return focusedRole == nil || opaque(focusedRole)
    }

    static func searchPanel(layer: Int, width: CGFloat, height: CGFloat) -> Bool {
        // Alfred 5's actual search panel uses layer 27 on this Mac.
        (layer == 27 || (1...23).contains(layer)) && width >= 280 && height >= 32
    }
}

private func axElement(_ source: AXUIElement, _ key: String) -> AXUIElement? {
    guard let value = attribute(source, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

private func isWritable(_ element: AXUIElement, _ key: String) -> Bool {
    var writable = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, key as CFString, &writable) == .success && writable.boolValue
}

// The system pointer and an editor's blinking insertion point are independent.
// A click is only a short-lived hint for apps that hide the focused editor.
// Retain only the hit window, its owner and the time, never click locations or text.
final class CursorClicks {
    private var monitor: Any?
    private var deactivation: NSObjectProtocol?
    private var candidate: (pid: pid_t, window: AXUIElement, time: TimeInterval)?

    init() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] event in
            guard let self else { return }
            self.candidate = nil
            guard event.type == .leftMouseDown, event.clickCount == 1,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let point = event.cgEvent?.location else { return }
            self.record(at: point, cursor: NSCursor.currentSystem)
        }
        deactivation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier == self?.candidate?.pid else { return }
            self?.candidate = nil
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let deactivation { NSWorkspace.shared.notificationCenter.removeObserver(deactivation) }
    }

    static func textPointer(_ cursor: NSCursor?) -> Bool {
        guard let cursor else { return false }
        // currentSystem can return a distinct NSCursor with the same artwork.
        return [NSCursor.iBeam, NSCursor.iBeamCursorForVerticalLayout].contains { beam in
            guard cursor.hotSpot == beam.hotSpot, cursor.image.size == beam.image.size else { return false }
            if cursor === beam { return true }
            guard let image = cursor.image.tiffRepresentation else { return false }
            return image == beam.image.tiffRepresentation
        }
    }

    func record(at point: CGPoint, cursor: NSCursor?) {
        candidate = nil
        guard Self.textPointer(cursor), AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.08)
        var hit: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXUIElementGetPid(hit, &pid) == .success,
              pid != ProcessInfo.processInfo.processIdentifier,
              let role = try? TypingTarget.check(hit),
              FieldPolicy.opaque(role) || FieldPolicy.editable(role: role, subrole: nil, selection: false),
              let window = role == kAXWindowRole ? hit : axElement(hit, kAXWindowAttribute) else { return }
        candidate = (pid, window, ProcessInfo.processInfo.systemUptime)
    }

    func matches(_ pid: pid_t, window: AXUIElement) -> Bool {
        guard let candidate, pid == candidate.pid,
              ProcessInfo.processInfo.systemUptime - candidate.time <= 15 else { return false }
        return CFEqual(candidate.window, window)
    }
}

// For clients which expose only a window, a click may switch conversations
// without changing the AX window. Invalidate the target until explicit Resume.
// No text, keyboard events or mouse coordinates are inspected or stored.
private final class WindowWatch {
    private var clicks: Any?
    private var deactivation: NSObjectProtocol?
    var onInterrupt: (() -> Void)?
    var interrupted = false {
        didSet { if interrupted && !oldValue { onInterrupt?() } }
    }

    init(pid: pid_t) throws {
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) {
            [weak self] _ in self?.interrupted = true
        }
        guard clicks != nil else { throw Problem("Couldn’t monitor window focus. Use Paste on stop to copy.") }
        deactivation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier == pid { self?.interrupted = true }
        }
    }

    deinit {
        if let clicks { NSEvent.removeMonitor(clicks) }
        if let deactivation { NSWorkspace.shared.notificationCenter.removeObserver(deactivation) }
    }
}

final class TypingTarget: TextDestination {
    private enum Destination {
        case field(AXUIElement), window(AXUIElement), launcher(Int)

        func matches(_ other: Destination) -> Bool {
            switch (self, other) {
            case let (.field(a), .field(b)), let (.window(a), .window(b)): return CFEqual(a,b)
            case let (.launcher(a), .launcher(b)): return a == b
            default: return false
            }
        }
    }

    private let destination: Destination
    private let pid: pid_t
    private let allowed: Set<String>
    private let watch: WindowWatch?
    let name: String
    var usesWindow: Bool { watch != nil }
    var processIdentifier: pid_t { pid }
    func onWindowInterruption(_ action: @escaping () -> Void) { watch?.onInterrupt = action }

    fileprivate static func check(_ element: AXUIElement) throws -> String? {
        AXUIElementSetMessagingTimeout(element, 0.15)
        let role = attribute(element, kAXRoleAttribute) as? String
        guard role != "AXSecureTextField",
              attribute(element, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              attribute(element, "AXProtectedContent") as? Bool != true else {
            throw Problem("Password field detected.")
        }
        guard attribute(element, kAXEnabledAttribute) as? Bool != false else {
            throw Problem("This control is disabled.")
        }
        guard attribute(element, "AXEditable") as? Bool != false,
              attribute(element, "AXReadOnly") as? Bool != true else {
            throw Problem("This control is read-only.")
        }
        return role
    }

    private static func editor(_ element: AXUIElement, role: String?) -> Bool {
        let subrole = attribute(element, kAXSubroleAttribute) as? String
        if FieldPolicy.editable(role: role, subrole: subrole, selection: false) { return true }
        if isWritable(element, kAXSelectedTextAttribute) || attribute(element, "AXEditable") as? Bool == true {
            return true
        }
        // Custom editors can advertise a writable value and a selection range
        // without advertising a standard text role. Never fetch the value.
        guard let range = attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(range) == AXValueGetTypeID() else { return false }
        var selected = CFRange()
        let collapsed = AXValueGetValue(range as! AXValue, .cfRange, &selected)
            && selected.location >= 0 && selected.length == 0
        let line = attribute(element, kAXInsertionPointLineNumberAttribute) as? Int
        return FieldPolicy.editable(role: role, subrole: subrole, selection: false,
            writableValue: isWritable(element, kAXValueAttribute), hasTextRange: true,
            hasCaret: collapsed && (line ?? -1) >= 0)
    }

    private static func resolveEditor(_ element: AXUIElement, role: String?) throws -> AXUIElement? {
        if editor(element, role: role) { return element }
        // Only follow the focus chain. Picking a random text box in a window
        // could type into the search bar instead of the user's editor.
        if let child = axElement(element, kAXFocusedUIElementAttribute), !CFEqual(child, element) {
            let childRole = try check(child)
            if editor(child, role: childRole) { return child }
            throw Problem("Focus an editable field in the current window.")
        }
        guard ["AXStaticText", "AXGroup", "AXUnknown", "AXLayoutArea"].contains(role ?? "") else { return nil }
        var parent = axElement(element, kAXParentAttribute)
        for _ in 0..<3 {
            guard let current = parent else { break }
            let type = try check(current)
            if type == kAXWindowRole || type == kAXApplicationRole { break }
            if editor(current, role: type) { return current }
            parent = axElement(current, kAXParentAttribute)
        }
        return nil
    }

    // Alfred's nonactivating panel can sit in front of another app while
    // NSWorkspace still reports that app as frontmost. Only use window metadata.
    static func launcher() -> (NSRunningApplication, Int)? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.runningwithcrayons.Alfred").first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return nil }
        for item in windows {
            guard item[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier),
                  let layer = item[kCGWindowLayer as String] as? Int,
                  let id = item[kCGWindowNumber as String] as? Int,
                  let bounds = item[kCGWindowBounds as String] as? [String: NSNumber],
                  let w = bounds["Width"], let h = bounds["Height"],
                  (item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue != 0,
                  FieldPolicy.searchPanel(layer: layer, width: CGFloat(w.doubleValue), height: CGFloat(h.doubleValue))
            else { continue }
            return (app, id)
        }
        return nil
    }

    private static func resolve(allowed: Set<String>, clicks: CursorClicks? = nil) throws -> (NSRunningApplication, Destination) {
        guard AXIsProcessTrusted() else {
            throw Problem("Enable Accessibility for this copy of RippleType in Settings → Dictation.")
        }
        guard !IsSecureEventInputEnabled() else { throw Problem("Secure keyboard input is active.") }
        let overlay = Self.launcher()
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        let global = axElement(system, kAXFocusedUIElementAttribute)
        var owner: pid_t = 0
        if let global { AXUIElementGetPid(global, &owner) }
        guard let app = overlay?.0 ?? NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            throw Problem("Focus an editable field in another app.")
        }
        let id = app.processIdentifier
        let axApp = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(axApp, 0.15)
        let window = axElement(axApp, kAXFocusedWindowAttribute)
        var appFocus: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &appFocus)
        let appElement = appFocus.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
        let element = (owner == id ? global : nil) ?? appElement
            ?? window.flatMap { axElement($0, kAXFocusedUIElementAttribute) }
        let role = try element.flatMap { try check($0) }
        if let overlay { return (app, .launcher(overlay.1)) }
        if let element, let field = try resolveEditor(element, role: role) {
            return (app, .field(field))
        }
        // A timeout or a failed request does not establish that the app hides its editor.
        let missingFocus = focusStatus == .noValue || focusStatus == .attributeUnsupported
        if (element != nil || missingFocus),
           let window, let main = axElement(axApp, kAXMainWindowAttribute), CFEqual(window, main),
           app.isActive, (owner == 0 || owner == id), (element == nil || role != nil),
           FieldPolicy.canUseWindow(bundle: app.bundleIdentifier, allowed: allowed, focusedRole: role,
                standard: attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                modal: attribute(window, kAXModalAttribute) as? Bool != false,
                secure: IsSecureEventInputEnabled(), textClick: clicks?.matches(id, window: window) == true) {
            return (app, .window(window))
        }
        throw Problem("No editable field detected. Use Paste on stop to copy, or add this app in Settings → Compatibility.")
    }

    init(allowed: Set<String>, clicks: CursorClicks? = nil) throws {
        let (app, destination) = try Self.resolve(allowed: allowed, clicks: clicks)
        self.destination = destination
        pid = app.processIdentifier
        // After the initial click, bind to this exact window for the session.
        // Pointer movement and the 15-second hint expiry cannot interrupt it.
        if case .window = destination, let bundle = app.bundleIdentifier {
            self.allowed = [bundle]
            watch = try WindowWatch(pid: app.processIdentifier)
        } else {
            self.allowed = []
            watch = nil
        }
        name = app.localizedName ?? "Other app"
    }

    private func checkDestination() throws {
        let (app, current) = try Self.resolve(allowed: allowed)
        guard app.processIdentifier == pid, destination.matches(current) else {
            throw Problem("Return to the original destination in \(name).")
        }
    }

    func validate() throws {
        guard watch?.interrupted != true else { throw Problem("Confirm the destination in \(name) before resuming.") }
        try checkDestination()
    }

    func confirmResume() throws {
        try checkDestination()
        watch?.interrupted = false
    }

    func send(_ addition: String) throws {
        try validate()
        // Reuse an event pair. Never send Return or backspace into user content.
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else {
            throw Problem("Couldn’t send text. Copy the transcript here.")
        }
        for c in addition where !c.isNewline {
            let units = Array(String(c).utf16)
            for event in [down, up] {
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.postToPid(pid)
            }
        }
    }

    func paste(_ text: String) throws {
        guard !text.isEmpty else { return }
        try validate()
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            throw Problem("Couldn’t create a paste event.")
        }
        for event in [down, up] {
            event.flags = .maskCommand
            event.postToPid(pid)
        }
    }
}
