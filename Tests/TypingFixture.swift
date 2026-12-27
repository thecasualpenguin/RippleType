import AppKit

// A separate, disposable local app. Refuse to post events unless that exact
// process owns the destination. No clipboard, microphone or chat is involved.
private let fixtureID = "local.RippleType.TypingFixture"
private let sample = "Hello 你好"
#if TYPING_HOST

final class CustomEditor: NSView {
    var received = ""
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { received += event.characters ?? "" }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
}

@main struct Fixture {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.finishLaunching()
        let frame = NSRect(x: 0, y: 0, width: 420, height: 80)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "RippleType input test"
        let editor = NSTextView(frame: frame)
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        let custom = CustomEditor(frame: frame)
        let standard = CommandLine.arguments.last == "standard"
        let view: NSView = standard ? editor : custom
        window.contentView = view
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        window.makeFirstResponder(view)
        let deadline = Date().addingTimeInterval(5)
        var keyCount = 0
        var received = ""
        while Date() < deadline {
            if let event = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.04), inMode: .default, dequeue: true) {
                if event.type == .keyDown || event.type == .keyUp {
                    guard event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getppid()) else { continue }
                    if event.type == .keyDown {
                        keyCount += 1
                        received += event.characters ?? ""
                    }
                }
                app.sendEvent(event)
                app.updateWindows()
            }
            if (standard ? editor.string : custom.received) == sample { exit(0) }
        }
        print("Timed out in", standard ? "standard" : "custom", "editor. Character count:", (standard ? editor.string : custom.received).count, "keydown count:", keyCount, "correct keys:", received == sample)
        exit(3)
    }
}

#else
@main struct Driver {
    @MainActor static func main() {
        do { try run() } catch { print("FAIL •", error.localizedDescription); exit(1) }
    }

    @MainActor static func run() throws {
        _ = NSApplication.shared
        guard AXIsProcessTrusted() else { throw Problem("Test process has no Accessibility access.") }
        for kind in ["standard", "custom", "click"] {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: ".build/TypingFixture.app/Contents/MacOS/TypingFixture")
            task.arguments = [kind]
            try task.run()
            defer { if task.isRunning { task.terminate() } }
            let until = Date().addingTimeInterval(4)
            while NSWorkspace.shared.frontmostApplication?.processIdentifier != task.processIdentifier, Date() < until {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == task.processIdentifier,
                  app.bundleIdentifier == fixtureID else { throw Problem("Test editor did not become frontmost.") }
            print("Testing", kind, "editor")
            let target: TypingTarget
            if kind == "click" {
                let clicks = CursorClicks()
                guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
                      let item = windows.first(where: { ($0[kCGWindowOwnerPID as String] as? Int) == Int(task.processIdentifier)
                          && ($0[kCGWindowLayer as String] as? Int) == 0 }),
                      let bounds = item[kCGWindowBounds as String] as? [String: NSNumber],
                      let x = bounds["X"], let y = bounds["Y"] else { throw Problem("Missing fixture bounds.") }
                let point = CGPoint(x: x.doubleValue + 140, y: y.doubleValue + 60)
                guard (try? TypingTarget(allowed: [], clicks: clicks)) == nil else { throw Problem("Accepted without click.") }
                clicks.record(at: point, cursor: .arrow)
                guard (try? TypingTarget(allowed: [], clicks: clicks)) == nil else { throw Problem("Accepted an arrow.") }
                // Test the real AX hit in the fixture without moving the user's mouse.
                clicks.record(at: point, cursor: .iBeam)
                target = try TypingTarget(allowed: [], clicks: clicks)
                clicks.record(at: point, cursor: .arrow)
            } else {
                target = try TypingTarget(allowed: [fixtureID])
            }
            guard target.processIdentifier == task.processIdentifier,
                  target.usesWindow == (kind != "standard") else { throw Problem("Unexpected focus or target type.") }
            try target.send(sample)
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw Problem("Test editor failed to receive the exact input.") }
            print("PASS • English and Chinese reached the \(kind) editor")
        }
    }
}
#endif
