import AppKit

@MainActor enum AppPresentation {
    // An accessory has no application menu. Keep regular activation while a
    // user-facing window can take focus, even with a hidden system menu bar.
    static func policy(hideDock: Bool, hasWindow: Bool) -> NSApplication.ActivationPolicy {
        hideDock && !hasWindow ? .accessory : .regular
    }

    static func isAppWindow(_ style: NSWindow.StyleMask) -> Bool {
        (style.contains(.titled) || style.contains(.fullSizeContentView))
            && !style.contains(.nonactivatingPanel)
    }

    static func prepareToShowWindow() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    static func refresh() {
        let visible = NSApp.windows.contains {
            isAppWindow($0.styleMask) && $0.isVisible && !$0.isMiniaturized
        }
        let desired = policy(hideDock: UserDefaults.standard.bool(forKey: "hideDock"), hasWindow: visible)
        if NSApp.activationPolicy() != desired { NSApp.setActivationPolicy(desired) }
    }
}
