import SwiftUI
import AVFoundation

final class MockField: TextDestination {
    let name = "Mock document"
    var focused = true
    var typed = ""
    var pasted: [String] = []
    func validate() throws { if !focused { throw Problem("focus changed") } }
    func send(_ addition: String) throws { try validate(); typed += addition }
    func paste(_ text: String) throws { try validate(); pasted.append(text) }
}

@main struct SettingsChecks {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let id = "RippleType.settings-test.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: id)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(id + " 测试")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            prefs.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: dir)
        }
        let disabled = try Archive(SaveOptions(text: false, customFolder: dir.path)) { _ in fatalError() }
        precondition(disabled == nil)
        var produced = Set<URL>()
        for (audio, text) in [(true,false), (false,true), (true,true), (true,true)] {
            let options = SaveOptions(audio: audio, text: text, customFolder: dir.path)
            let writer = try Archive(options) { fatalError($0) }!
            let samples = (0..<1600).map { i in Float(0.4 * sin(Double(i) * 0.15)) }
            for _ in 0..<10 { writer.audio(samples) }
            writer.phrase("Testing")
            writer.phrase("one.")
            writer.phrase("中文")
            writer.phrase("测试。")
            let wait = DispatchSemaphore(value: 0)
            var files: [URL] = []
            writer.finish { files = $0; wait.signal() }
            precondition(wait.wait(timeout: .now() + 5) == .success)
            precondition(files.count == (audio ? 1 : 0) + (text ? 1 : 0))
            precondition(Set(files.map { $0.deletingPathExtension() }).count == 1)
            for file in files {
                precondition(produced.insert(file).inserted)
                switch file.pathExtension {
                case "txt":
                    let result = try String(contentsOf: file, encoding: .utf8)
                    precondition(text && result == "Testing one.中文测试。")
                case "wav":
                    let recording = try AVAudioFile(forReading: file)
                    precondition(audio && recording.length == 16_000 && recording.fileFormat.sampleRate == 16_000)
                    precondition(recording.fileFormat.channelCount == 1)
                    let data = AVAudioPCMBuffer(pcmFormat: recording.processingFormat, frameCapacity: 16000)!
                    try recording.read(into: data)
                    precondition(abs(data.floatChannelData![0][50] - samples[50]) < 0.001)
                default: fatalError()
                }
            }
        }
        let entries = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        precondition(entries.count == 6)
        let empty = try Archive(SaveOptions(customFolder: dir.path)) { fatalError($0) }!
        let finished = DispatchSemaphore(value: 0)
        empty.finish { urls in
            precondition(urls.count == 1 && urls[0].pathExtension == "txt")
            precondition((try? Data(contentsOf: urls[0]))?.isEmpty == true)
            finished.signal()
        }
        precondition(finished.wait(timeout: .now() + 3) == .success)
        let history = HistoryItem.scan(dir)
        precondition(history.count == 4 && history.filter { $0.preview.contains("中文") }.count == 3)
        precondition(history.map(\.date) == history.map(\.date).sorted(by: >))
        precondition(FieldPolicy.editable(role: "AXGroup", subrole: "AXSearchField", selection: false))
        precondition(FieldPolicy.editable(role: "AXGroup", subrole: nil, selection: true))
        precondition(!FieldPolicy.editable(role: "AXTextField", subrole: "AXSecureTextField", selection: true))
        precondition(FieldPolicy.editable(role: "AXGroup", subrole: nil, selection: false,
                                          writableValue: true, hasTextRange: true))
        precondition(!FieldPolicy.editable(role: "AXSlider", subrole: nil, selection: false, writableValue: true))
        precondition(!FieldPolicy.editable(role: "AXTextArea", subrole: nil, selection: true, enabled: false))
        precondition(!FieldPolicy.editable(role: "AXTextField", subrole: nil, selection: true, protected: true))
        precondition(FieldPolicy.editable(role: "AXGroup", subrole: nil, selection: false, hasTextRange: true, hasCaret: true))
        precondition(!FieldPolicy.editable(role: "AXGroup", subrole: nil, selection: false, hasCaret: true))
        precondition(!FieldPolicy.editable(role: "AXStaticText", subrole: nil, selection: false, hasTextRange: true, hasCaret: true))
        precondition(CursorClicks.textPointer(.iBeam) && CursorClicks.textPointer(.iBeamCursorForVerticalLayout))
        precondition(!CursorClicks.textPointer(.arrow) && !CursorClicks.textPointer(nil))
        precondition(FieldPolicy.canUseWindow(bundle: "app", allowed: [], focusedRole: "AXGroup",
            standard: true, modal: false, secure: false, textClick: true))
        for role in ["AXStaticText", "AXButton", "AXSecureTextField"] {
            precondition(!FieldPolicy.canUseWindow(bundle: "app", allowed: [], focusedRole: role,
                standard: true, modal: false, secure: false, textClick: true))
        }
        print("PASS • caret with selection, I-beam, arrow, read-only text and blocked controls")
        func accepted(_ bundle: String? = FieldPolicy.weChat, role: String? = nil,
                      standard: Bool = true, modal: Bool = false, secure: Bool = false) -> Bool {
            FieldPolicy.canUseWindow(bundle: bundle, allowed: [FieldPolicy.weChat], focusedRole: role,
                                     standard: standard, modal: modal, secure: secure)
        }
        precondition(accepted() && accepted(role: "AXGroup"))
        precondition(!accepted("other.editor") && !accepted(nil))
        precondition(!accepted(role: "AXButton") && !accepted(role: "AXSecureTextField"))
        precondition(!accepted(standard: false) && !accepted(modal: true) && !accepted(secure: true))
        print("PASS • custom editor, app allowlist, buttons, modal and protected input rejection")
        precondition(FieldPolicy.searchPanel(layer: 3, width: 720, height: 60))
        precondition(FieldPolicy.searchPanel(layer: 27, width: 630, height: 101))
        if TypingTarget.launcher() != nil { print("PASS • detected visible Alfred search window") }
        precondition(!FieldPolicy.searchPanel(layer: 25, width: 25, height: 25))
        let missing = SaveOptions(audio: true, customFolder: dir.appendingPathComponent("missing").path)
        precondition((try? missing.prepare()) == nil)
        print("PASS • off, WAV only, TXT only, paired files, unique names, sample fidelity, Chinese text, unavailable folder")
        prefs.set("auto", forKey: "language")
        for lang in Language.allCases {
            let name = lang == .english ? "ggml-small.bin" : "ggml-large-v3-turbo.bin"
            prefs.set(Model.support.appendingPathComponent("superwhisper/\(name)").path, forKey: "model.\(lang.rawValue)")
        }
        func event(_ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                             windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                             isARepeat: false, keyCode: 49)!
        }
        let onlyShift = event(.shift)
        func closeKey(_ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
                             windowNumber: 0, context: nil, characters: "w", charactersIgnoringModifiers: "w",
                             isARepeat: false, keyCode: 13)!
        }
        precondition(WindowShortcut.isClose(closeKey(.command)))
        precondition(!WindowShortcut.isClose(closeKey([.command,.shift])))
        precondition(!WindowShortcut.isClose(closeKey([])))
        precondition(!WindowShortcut.isClose(event(.command)))
        precondition((try? HotKey.capture(onlyShift)) == nil)
        let desired = try HotKey.capture(event([.control,.option,.shift,.command]))
        let options = SaveOptions(audio: true, text: false, customFolder: dir.path)
        prefs.set(true, forKey: "typeOnShortcut")
        let target = MockField()
        autoreleasepool {
            let studio = Studio(defaults: prefs)
            precondition(studio.windowApps == [FieldPolicy.weChat: "WeChat"])
            precondition(studio.detectTextClicks)
            studio.detectTextClicks = false
            studio.windowApps["test.editor"] = "Test editor"
            studio.windowApps.removeValue(forKey: FieldPolicy.weChat)
            precondition(studio.previewLines == 2 && !studio.hideDock)
            studio.hideDock = true
            studio.previewLines = 6
            precondition(studio.delivery == .live)
            studio.simulateStart(target)
            studio.simulateText("First.", final: true)
            target.focused = false
            studio.simulateText("Next.", final: true)
            studio.simulateText("Last.", final: true)
            precondition(studio.typingPaused && target.typed == "First.")
            precondition(studio.transcript == "First. Next. Last.")
            precondition(studio.caption == "First. Next. Last.")
            target.focused = true
            studio.resumeTyping()
            studio.resumeTyping()
            precondition(!studio.typingPaused && target.typed == studio.transcript)
            studio.simulateStop()
            precondition(studio.saving.text && !studio.saving.audio)
            studio.iconOnly = true
            studio.changeKey(desired)
            precondition(studio.shortcutAvailable && studio.hotKey == desired)
            studio.saving = options
            let screen = NSScreen.main!.visibleFrame
            for compact in [false, true] {
                studio.iconOnly = compact
                let panel = CaptionPanel(contentRect: CGRect(origin: .zero, size: CaptionView.size(for: studio)),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                panel.studio = studio
                panel.setFrameOrigin(CGPoint(x: screen.minX + 50, y: screen.minY + 60))
                @MainActor func send(_ kind: NSEvent.EventType, _ point: CGPoint) {
                    let event = NSEvent.mouseEvent(with: kind, location: panel.convertPoint(fromScreen: point),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 1,
                        clickCount: 1, pressure: 1)!
                    panel.sendEvent(event)
                }
                let start = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
                let end = CGPoint(x: screen.midX, y: screen.maxY - 5)
                send(.leftMouseDown, start)
                send(.leftMouseDragged, end)
                send(.leftMouseUp, end)
                precondition(abs(panel.frame.maxY - screen.maxY) <= 1)
                precondition(studio.captionPlacement?.y == 1)
                panel.setFrameOrigin(.zero)
                panel.position()
                precondition(abs(panel.frame.midX - screen.midX) <= 1 && abs(panel.frame.maxY - screen.maxY) <= 1)
            }
            studio.captureKey()
            precondition(studio.recordingKey)
            studio.cancelCapture()
            precondition(!studio.recordingKey)
            let blocker = Shortcut {}
            let other = HotKey(code: 19, modifiers: desired.modifiers, key: "2")
            precondition(blocker.register(other))
            withExtendedLifetime(blocker) {
                studio.changeKey(other)
                precondition(studio.hotKey == desired && studio.shortcutAvailable && studio.shortcutMessage != nil)
            }
        }
        prefs.set(Delivery.paste.rawValue, forKey: "delivery")
        let restored = Studio(defaults: prefs)
        precondition(restored.windowApps == ["test.editor": "Test editor"])
        precondition(!restored.detectTextClicks)
        print("PASS • per-app compatibility preferences persisted")
        precondition(restored.hideDock && restored.previewLines == 6)
        let other = CGRect(x: -1280, y: 50, width: 1280, height: 720)
        let moved = restored.captionPlacement!.frame(size: CGSize(width: 520, height: 260), visible: other)
        precondition(other.contains(moved) && moved.maxY == other.maxY)
        print("PASS • compact and full drag, saved top placement, resized on another display")
        let sample = (1...14).map { "Line \($0) 测试" }.joined(separator: "\n")
        for count in Studio.lineRange {
            let (storage, glyphs, _) = CaptionLines.LineView.layout(sample, width: 345, lines: count)
            let chars = storage.layoutManagers[0].characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let tail = (sample as NSString).substring(with: chars)
            precondition(tail == sample.components(separatedBy: "\n").suffix(count).joined(separator: "\n"))
        }
        precondition(CaptionView.size(for: restored) == NSSize(width: 88, height: 42))
        restored.iconOnly = false
        precondition(CaptionView.size(for: restored).height == 172)
        restored.iconOnly = true
        print("PASS • persisted Dock visibility and preview line count, rolling captions")
        for line in ["Fresh session.", "新的一次。"] {
            restored.simulateStart(target)
            precondition(restored.fullText.isEmpty)
            restored.simulateText("partial", final: false)
            restored.simulateText(line, final: true)
            precondition(!target.pasted.contains(line) && target.typed == "First. Next. Last.")
            restored.simulateStop()
        }
        precondition(target.pasted == ["Fresh session.", "新的一次。"])
        restored.simulateStart(nil)
        restored.simulateText("Clipboard without focus.", final: true)
        restored.simulateStop()
        precondition(restored.clipboard.string(forType: .string) == "Clipboard without focus.")
        restored.openEntry(history.first { !$0.preview.isEmpty }!)
        precondition(restored.fullText == "Testing one.中文测试。")
        restored.reading = nil
        precondition(restored.fullText == "Clipboard without focus.")
        print("PASS • history scan and restore, search fields, secure field rejection and clipboard without focus")
        print("PASS • simulated field, pause, resume, paste once on stop, fresh transcript per start")
        precondition(restored.iconOnly && restored.delivery == .paste)
        precondition(restored.saving == options && restored.hotKey == desired && restored.shortcutAvailable)
        precondition(restored.language == .auto && restored.models.count >= 3)
        for lang in Language.allCases {
            let saved = prefs.string(forKey: "model.\(lang.rawValue)")!
            precondition(saved.hasPrefix(Model.folder.path + "/") && saved == restored.selection(for: lang)?.id)
            precondition(saved.hasSuffix(lang == .english ? "ggml-small.bin" : "ggml-large-v3-turbo.bin"))
        }
        print("PASS • registration, cancellation, conflict recovery, settings reload, model migration")
        restored.saving = SaveOptions()
        restored.iconOnly = false
        let view = NSHostingView(rootView: Preferences(studio: restored))
        let win = NSWindow(contentRect: CGRect(x: 0,y: 0,width: 570,height: 575),
                           styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = view
        view.layoutSubtreeIfNeeded()
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/settings.png"))
    }
}
