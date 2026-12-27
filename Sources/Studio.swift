import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

enum Phase: String {
    case idle = "Ready", updating = "Updating", permission = "Microphone access", loading = "Loading model",
         listening = "Listening", finishing = "Finishing"
}

@MainActor final class Studio: ObservableObject {
    @Published var phase = Phase.idle
    @Published var language = Language.english {
        didSet { defaults.set(language.rawValue, forKey: "language"); chooseModel() }
    }
    @Published var models: [Model] = []
    @Published var modelID = "" {
        didSet { if !modelID.isEmpty { defaults.set(modelID, forKey: key); prepareModel() } }
    }
    @Published var delivery = Delivery.window {
        didSet {
            defaults.set(delivery.rawValue, forKey: "delivery")
            updateClickDetection()
        }
    }
    @Published var iconOnly = false {
        didSet { defaults.set(iconOnly, forKey: "iconOnly") }
    }
    @Published var typingPaused = false
    private var clicks: CursorClicks?
    @Published var detectTextClicks = true {
        didSet {
            defaults.set(detectTextClicks, forKey: "detectTextClicks")
            updateClickDetection()
        }
    }
    private func updateClickDetection() {
#if !PREVIEW
        if detectTextClicks && trusted && delivery != .window {
            if clicks == nil { clicks = CursorClicks() }
        } else { clicks = nil }
#endif
    }
    @Published var windowApps = [FieldPolicy.weChat: "WeChat"] {
        didSet { defaults.set(windowApps, forKey: "windowApps") }
    }
    var windowTarget: Bool { (typing as? TypingTarget)?.usesWindow == true }
    @Published var hideDock = false {
        didSet { defaults.set(hideDock, forKey: "hideDock") }
    }
    static let lineRange = 1...10
    @Published var captionPlacement: CaptionPlacement? {
        didSet {
            if let captionPlacement {
                defaults.set(try? JSONEncoder().encode(captionPlacement), forKey: "captionPlacement")
            } else { defaults.removeObject(forKey: "captionPlacement") }
        }
    }
    @Published var previewLines = 2 {
        didSet { defaults.set(previewLines, forKey: "previewLines") }
    }
    @Published var trusted = false
    @Published var preparing = false
    private var preparation = UUID()
    private var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/RippleEngine") }
#if PREVIEW
    let clipboard = NSPasteboard.withUniqueName()
#else
    private let clipboard = NSPasteboard.general
#endif
    private var liveOutput = LiveOutput()
    @Published var script = "Original" {
        didSet { defaults.set(script, forKey: "script") }
    }
    @Published var transcript = ""
    @Published var reading: HistoryItem?
    @Published var historicalText = ""
    func openEntry(_ entry: HistoryItem) {
        guard idle else { return }
        do {
            historicalText = try String(contentsOf: entry.url, encoding: .utf8)
            reading = entry
            copied = false
        } catch { notice = error.localizedDescription }
    }
    @Published var draft = ""
    @Published var notice: String?
    @Published var targetName: String?
    @Published var meter = Array(repeating: CGFloat(0), count: 38)
    @Published var started: Date?
    @Published var elapsed = 0
    @Published var copied = false
    var caption: String {
        // Keep prior phrases visible when a pause finalizes the current draft.
        String(transcript.suffix(160 * previewLines)) + pending
    }
    @Published var saving = SaveOptions() {
        didSet { defaults.set(try? JSONEncoder().encode(saving), forKey: "saving") }
    }
    @Published private(set) var hotKey = HotKey.standard
    @Published var shortcutMessage: String?
    @Published var recordingKey = false
    @Published var savedFiles: [URL] = []
    private var archive: Archive?
    private var monitor: Any?
    private var shortcutWarning: String { "\(hotKey.label) is unavailable. Choose another shortcut in Settings." }
    static weak var activeSession: Studio?
    var quitting = false
    private var captions: Captions?
    private var session: Session?
    private var microphone: Microphone?
    private var shortcut: Shortcut?
    private var typing: TextDestination?
    private var watchdog: Timer?
    private var lastBuffer = Date()
    private let defaults: UserDefaults
    let updates: UpdateChecker
    private var key: String { "model.\(language.rawValue)" }
    var model: Model? { models.first { $0.id == modelID && $0.supports(language) } }
    var compatible: [Model] { models.filter { $0.supports(language) } }
    var idle: Bool { phase == .idle }
    var recording: Bool { phase == .listening || phase == .loading }
    var canToggle: Bool { recording || (idle && model != nil) }
    var shortcutAvailable: Bool { shortcut?.registered == true }
    var pending: String { separator(draft) + draft }
    var fullText: String { reading == nil ? transcript + pending : historicalText }
    var customPaths: [String] { defaults.stringArray(forKey: "customPaths") ?? [] }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        updates = UpdateChecker(defaults: defaults)
        detectTextClicks = defaults.object(forKey: "detectTextClicks") as? Bool ?? true
        if let apps = defaults.dictionary(forKey: "windowApps") as? [String: String] { windowApps = apps }
        if let data = defaults.data(forKey: "saving"), let value = try? JSONDecoder().decode(SaveOptions.self, from: data) {
            saving = value
        }
        if let data = defaults.data(forKey: "hotKey"), let value = try? JSONDecoder().decode(HotKey.self, from: data) {
            hotKey = value
        }
        language = Language(rawValue: defaults.string(forKey: "language") ?? "") ?? .english
        delivery = Delivery(rawValue: defaults.string(forKey: "delivery") ?? "")
            ?? (defaults.bool(forKey: "typeOnShortcut") ? .live : .window)
        iconOnly = defaults.bool(forKey: "iconOnly")
        hideDock = defaults.bool(forKey: "hideDock")
        if let data = defaults.data(forKey: "captionPlacement") {
            captionPlacement = try? JSONDecoder().decode(CaptionPlacement.self, from: data)
        }
        let savedLines = defaults.integer(forKey: "previewLines")
        previewLines = Self.lineRange.contains(savedLines) ? savedLines : 2
        script = defaults.string(forKey: "script") ?? "Original"
        refresh()
        for lang in Language.allCases {
            let preference = "model.\(lang.rawValue)"
            if let saved = defaults.string(forKey: preference),
               let match = Model.preferred(for: lang, in: models, saved: saved),
               match.url.lastPathComponent == URL(fileURLWithPath: saved).lastPathComponent {
                defaults.set(match.id, forKey: preference)
            }
        }
        shortcut = Shortcut { [weak self] in
            DispatchQueue.main.async {
                if self?.recordingKey == true { self?.cancelCapture() }
                else { self?.toggle(shortcut: true) }
            }
        }
        if shortcut?.register(hotKey) != true { notice = shortcutWarning }
        if !preparing { prepareModel() }
        DispatchQueue.main.async { [weak self] in self?.checkTrust() }
    }

    private func prepareModel() {
#if !PREVIEW
        guard let model else { return }
        let token = UUID()
        preparation = token
        preparing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.preparation == token else { return }
            Decoder.prepare(model, self.language, self.helper) {
                DispatchQueue.main.async { [weak self] in
                    if self?.preparation == token { self?.preparing = false }
                }
            }
        }
#endif
    }
    func checkTrust() {
        trusted = AXIsProcessTrusted()
        updateClickDetection()
    }
    func cancelCapture() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingKey = false
    }

    func captureKey() {
        guard idle, !recordingKey else { return }
        shortcutMessage = nil
        recordingKey = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recordingKey else { return event }
            if event.isARepeat { return nil }
            if event.keyCode == 53 { self.cancelCapture(); return nil }
            do { self.changeKey(try HotKey.capture(event)) }
            catch { self.shortcutMessage = error.localizedDescription }
            return nil
        }
    }

    func changeKey(_ value: HotKey) {
        cancelCapture()
        guard shortcut?.register(value) == true else {
            shortcutMessage = "macOS couldn’t register \(value.label). Try a different shortcut."
            return
        }
        if notice == shortcutWarning { notice = nil }
        hotKey = value
        defaults.set(try? JSONEncoder().encode(value), forKey: "hotKey")
        shortcutMessage = nil
    }

    func selection(for lang: Language) -> Model? {
        Model.preferred(for: lang, in: models, saved: defaults.string(forKey: "model.\(lang.rawValue)"))
    }

    func exportText() {
        let snapshot = fullText
        let picker = NSSavePanel()
        picker.nameFieldStringValue = "RippleType transcript.txt"
        picker.allowedContentTypes = [.plainText]
        picker.directoryURL = saving.folder
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            try snapshot.write(to: url, atomically: true, encoding: .utf8)
            savedFiles = [url]
        } catch { showError(error.localizedDescription) }
    }

    func refresh() {
        models = Model.discover(customPaths: customPaths)
        chooseModel()
    }

    private func chooseModel() {
        modelID = Model.preferred(for: language, in: models, saved: defaults.string(forKey: key))?.id ?? ""
    }

    func addModel() {
        let picker = NSOpenPanel()
        picker.title = "Select a trusted whisper.cpp GGML model"
        picker.message = "Use a local .bin file. Keep it in place after adding it."
        picker.allowedContentTypes = [UTType(filenameExtension: "bin") ?? .data]
        picker.canChooseDirectories = false
        picker.prompt = "Add model"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let model = try Model(url, custom: true)
            guard model.url.pathExtension.lowercased() == "bin" else { throw Problem("Select a .bin file.") }
            if !models.contains(where: { $0.id == model.id }) {
                defaults.set(customPaths + [model.id], forKey: "customPaths")
            }
            if !model.multilingual { language = .english }
            refresh()
            modelID = model.id
            notice = nil
        } catch { notice = error.localizedDescription }
    }

    func forgetModel() {
        defaults.set(customPaths.filter { $0 != modelID }, forKey: "customPaths")
        refresh()
    }

    func installUpdate() {
        guard idle, !updates.checking, let release = updates.release else { return }
        cancelCapture()
        let alert = NSAlert()
        alert.messageText = "Update to RippleType \(release.version)?"
        alert.informativeText = "RippleType will download the GitHub build, back up this copy and restart. This build is ad hoc signed. macOS may ask for permissions again."
        if !transcript.isEmpty || !draft.isEmpty {
            alert.informativeText += "\n\nUnsaved transcript text will be lost. Cancel and choose Save As to keep it."
        }
        alert.addButton(withTitle: "Update and Restart")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        guard alert.runModal() == .alertFirstButtonReturn, idle else { return }
        phase = .updating
        Task {
            await updates.install(release)
            phase = .idle
        }
    }

    func toggle(shortcut: Bool = false) {
        cancelCapture()
        if recording { stop(); return }
        guard idle, let model else { return }
        notice = nil
        if shortcut && delivery == .paste {
            typing = try? TypingTarget(allowed: Set(windowApps.keys), clicks: clicks)
            targetName = typing?.name
        } else if shortcut && delivery == .live {
            checkTrust()
            do { typing = try TypingTarget(allowed: Set(windowApps.keys), clicks: clicks); targetName = typing?.name }
            catch {
                showError(error.localizedDescription)
                return
            }
        }
        if let target = typing as? TypingTarget, target.usesWindow {
            target.onWindowInterruption { [weak self] in
                guard let self else { return }
                if self.delivery == .paste {
                    // The original chat may have changed. Keep the clipboard copy only.
                    self.typing = nil
                    self.targetName = nil
                } else if self.recording {
                    self.typingPaused = true
                }
            }
        }
        phase = .permission
        Studio.activeSession = self
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self else { return }
                guard allowed else {
                    self.completed(Problem("Allow RippleType in System Settings → Privacy & Security → Microphone."))
                    return
                }
                self.load(model, showCaptions: shortcut)
            }
        }
    }

    private func load(_ model: Model, showCaptions: Bool) {
        savedFiles = []
        do {
            archive = try Archive(saving) { [weak self] warning in
                DispatchQueue.main.async { self?.notice = warning; NSSound.beep() }
            }
        } catch {
            completed(error)
            return
        }
        phase = .loading
        if showCaptions { captions = Captions(self) }
        let current = Session { [weak self] error in
            DispatchQueue.main.async { self?.completed(error) }
        }
        session = current
        current.start(model, language: language, executable: helper, ready: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.phase == .loading else { return }
                self.phase = .listening
            }
        }, emit: { [weak self] text, final in
            DispatchQueue.main.async { self?.display(text, final: final) }
        })
        // The decoder's serial queue loads the model first, then consumes
        // mic buffers collected during startup, including the first word.
        listen()
    }

    private func listen() {
        guard let session, phase == .loading else { return }
        let mic = Microphone()
        microphone = mic
        do {
            try mic.start(samples: { [weak self, weak session, archive] samples in
                archive?.audio(samples)
                session?.offer(samples)
                let level = sqrt(samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count))
                DispatchQueue.main.async {
                    guard let self, self.recording, self.session === session else { return }
                    self.lastBuffer = Date()
                    self.meter = Array(self.meter.dropFirst()) + [CGFloat(min(1, sqrt(level * 8)))]
                }
            }, failure: { [weak self, weak session] error in
                DispatchQueue.main.async {
                    guard let self, self.session === session else { return }
                    self.stop(error.localizedDescription)
                }
            })
            beginTranscript()
            lastBuffer = Date()
            started = lastBuffer
            elapsed = 0
            watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, let start = self.started else { return }
                    self.elapsed = Int(Date().timeIntervalSince(start))
                    if Date().timeIntervalSince(self.lastBuffer) > 4 {
                        self.stop("No microphone data. Check your input device and try again.")
                    }
                }
            }
        } catch {
            typing = nil
            stop(error.localizedDescription)
        }
    }

    private var startedSession = false
    private func beginTranscript() {
        reading = nil
        historicalText = ""
        copied = false
        startedSession = true
        transcript = ""
        draft = ""
        typingPaused = false
        liveOutput = LiveOutput()
    }

#if PREVIEW
    func simulateStart(_ target: TextDestination?) {
        typing = target
        targetName = target?.name
        beginTranscript()
        phase = .listening
    }
    func simulateText(_ value: String, final: Bool) { display(value, final: final) }
    func simulateStop() { completed(nil) }
#endif

    private func separator(_ text: String) -> String {
        if text.isEmpty { return "" }
        return joiner(after: transcript, before: text)
    }

    private func display(_ text: String, final: Bool) {
        var value = text
        if language != .english && script != "Original" {
            let transform = script == "简体" ? "Traditional-Simplified" : "Simplified-Traditional"
            value = text.applyingTransform(StringTransform(transform), reverse: false) ?? text
        }
        if final {
            archive?.phrase(value)
            let gap = separator(value)
            transcript += gap + value
            draft = ""
        } else { draft = value }
        guard let typing, delivery == .live else { return }
        do {
            try liveOutput.receive(value, final: final)
            if !typingPaused { try liveOutput.flush(using: typing.send) }
        }
        catch {
            typingPaused = true
            NSSound.beep()
        }
    }

    var destinationLabel: String {
        if phase == .finishing { return "Finishing" }
        if idle && preparing { return "Preparing model…" }
        if recording && delivery == .paste && targetName == nil { return "Copy on stop" }
        guard let targetName else { return phase.rawValue }
        if typingPaused { return "Typing paused · \(targetName)" }
        if windowTarget {
            return delivery == .paste ? "Paste on stop · \(targetName) window" : "\(targetName) · Window focus"
        }
        return delivery == .paste ? "Paste on stop · \(targetName)" : "Typing in \(targetName)"
    }

    func resumeTyping() {
        guard recording, typingPaused, let typing else { return }
        do {
            try typing.confirmResume()
            try liveOutput.flush(using: typing.send)
            typingPaused = false
        } catch { NSSound.beep() }
    }

    func stop(_ message: String? = nil) {
        guard let session, phase != .finishing else { return }
        phase = .finishing
        if let message { notice = message }
        releaseInput()
        session.offer([], end: true)
    }

    private func releaseInput() {
        watchdog?.invalidate()
        watchdog = nil
        microphone?.stop()
        microphone = nil
        started = nil
        meter = Array(repeating: 0, count: meter.count)
    }

    private func completed(_ error: Error?) {
        releaseInput()
        captions?.hide()
        captions = nil
        if !draft.isEmpty {
            archive?.phrase(draft)
            let remaining = pending
            transcript += remaining
            draft = ""
        }
        if startedSession, delivery == .paste && !transcript.isEmpty {
            clipboard.clearContents()
            if clipboard.setString(transcript, forType: .string) {
                if error == nil { try? typing?.paste(transcript) }
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.copied = false }
            } else { showError("Clipboard unavailable. Your transcript is in RippleType.") }
        } else if typingPaused {
            notice = "Some text wasn’t sent. The complete session is in this window."
        }
        typingPaused = false
        startedSession = false
        liveOutput = LiveOutput()
        typing = nil
        targetName = nil
        session = nil
        if let archive {
            phase = .finishing
            self.archive = nil
            archive.finish { [weak self] files in
                DispatchQueue.main.async {
                    self?.savedFiles = files
                    self?.finishSession(error)
                }
            }
        } else { finishSession(error) }
    }

    private func finishSession(_ error: Error?) {
        Studio.activeSession = nil
        phase = .idle
        if let error { showError(error.localizedDescription) }
        if quitting {
            quitting = false
            NSApp.reply(toApplicationShouldTerminate: error == nil && notice == nil)
        }
    }

    private func showError(_ message: String) {
        notice = message
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.title == "RippleType" })?.makeKeyAndOrderFront(nil)
        NSSound.beep()
    }

    func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fullText, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.copied = false }
    }
}
