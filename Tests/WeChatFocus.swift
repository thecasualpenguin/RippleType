// Run manually with WeChat open. This checks routing only. It never injects
// text, posts keyboard events or requests access to any conversation content.
import AppKit

@main struct WeChatFocus {
    @MainActor static func main() {
        do { try run() } catch { print("FAIL •", error.localizedDescription); exit(1) }
    }

    @MainActor static func run() throws {
        _ = NSApplication.shared
        guard AXIsProcessTrusted() else { throw Problem("The test process needs Accessibility access.") }
        guard let wx = NSRunningApplication.runningApplications(withBundleIdentifier: FieldPolicy.weChat).first else {
            throw Problem("WeChat isn't running.")
        }
        func focus(_ app: NSRunningApplication) throws {
            if !app.isActive { app.activate(options: []) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.45))
            guard app.isActive else { throw Problem("Couldn’t activate test window.") }
        }
        try focus(wx)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(wx.processIdentifier),
                                            kAXFocusedWindowAttribute as CFString, &window) == .success else {
            throw Problem("WeChat is running without a focused window. Open the main chat window for this test.")
        }
        let normal = try? TypingTarget(allowed: [])
        let active = try TypingTarget(allowed: [FieldPolicy.weChat])
        try active.validate()
        print("WeChat • normal field", normal != nil, "window fallback", active.usesWindow)
        guard active.usesWindow || normal != nil else { throw Problem("Inconsistent routing.") }
        if CommandLine.arguments.contains("--switch"),
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: "local.havenville.RippleType").first {
            var interrupted = false
            active.onWindowInterruption { interrupted = true }
            try focus(other)
            let blocked = (try? active.validate()) == nil
            try focus(wx)
            guard blocked else { throw Problem("Target remained active across apps.") }
            if active.usesWindow && !interrupted { throw Problem("Missing UI interruption.") }
            if active.usesWindow, (try? active.validate()) != nil { throw Problem("Missing pause on return.") }
            try active.confirmResume()
            try active.validate()
            print("PASS • wrong app rejected, refocus and explicit resume")
        }
    }
}
