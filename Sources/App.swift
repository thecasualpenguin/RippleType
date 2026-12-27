import SwiftUI

private let iris = Color(red: 0.41, green: 0.33, blue: 0.88)

#if !PREVIEW
@MainActor final class AppLifecycle: NSObject, NSApplicationDelegate {
    var openMain: OpenWindowAction?
    private var closeShortcut: Any?
    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.title == "RippleType" && !($0 is NSPanel) && ($0.isVisible || $0.isMiniaturized) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        for name in [NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowChanged),
                                                   name: name, object: nil)
        }
        // This monitor sees only key events delivered to RippleType itself.
        closeShortcut = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard WindowShortcut.isClose(event),
                  let window = NSApp.keyWindow, window.styleMask.contains(.closable),
                  window.attachedSheet == nil, window.sheetParent == nil,
                  !(window is NSPanel) else { return event }
            if !event.isARepeat { window.performClose(nil) }
            return nil
        }
        DispatchQueue.main.async { self.bringForward() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        if let closeShortcut { NSEvent.removeMonitor(closeShortcut) }
    }

    @objc private func windowChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              AppPresentation.isAppWindow(window.styleMask) else { return }
        // willClose arrives before AppKit removes the window. Allow another
        // window (including Settings) to take its place before hiding the Dock icon.
        DispatchQueue.main.async { AppPresentation.refresh() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Handle Finder explicitly, including when just the settings panel is open.
        DispatchQueue.main.async { self.bringForward() }
        return false
    }

    func bringForward() {
        AppPresentation.prepareToShowWindow()
        if NSApp.isHidden { NSApp.unhide(nil) }
        if let window = mainWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMain?(id: "dictation")
        }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio = Studio.activeSession else { return .terminateNow }
        if studio.phase == .permission { return .terminateCancel }
        studio.quitting = true
        studio.stop()
        return .terminateLater
    }
}

private struct MainWindow: View {
    let lifecycle: AppLifecycle
    @ObservedObject var studio: Studio
    @Environment(\.openWindow) private var open
    var body: some View {
        Panel(studio: studio).onAppear {
            lifecycle.openMain = open
            studio.updates.start()
        }
    }
}

@main struct RippleTypeApp: App {
    @NSApplicationDelegateAdaptor(AppLifecycle.self) private var lifecycle
    @StateObject private var studio = Studio()
    init() { signal(SIGPIPE, SIG_IGN) }

    var body: some Scene {
        Window("RippleType", id: "dictation") {
            MainWindow(lifecycle: lifecycle, studio: studio)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1050, height: 655)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                UpdateCommand(updates: studio.updates, show: lifecycle.bringForward, install: studio.installUpdate)
                    .disabled(!studio.idle)
            }
            CommandGroup(replacing: .newItem) { }
            CommandGroup(replacing: .saveItem) {
                Button("Save Transcript As…") { studio.exportText() }
                    .keyboardShortcut("s")
                    .disabled(studio.fullText.isEmpty || !studio.idle)
            }
            CommandMenu("Dictation") {
                Button(studio.idle ? "Start in Window" : "Stop Dictation") { studio.toggle() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!studio.canToggle)
                Button("Copy Transcript") { studio.copyText() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(studio.fullText.isEmpty)
            }
        }
        Settings { Preferences(studio: studio) }
        MenuBarExtra {
            Tray(studio: studio)
        } label: {
            Label("RippleType · \(studio.phase.rawValue)", systemImage:
                studio.idle ? "waveform" : (studio.phase == .listening ? "record.circle.fill" : "hourglass"))
        }
    }
}

#endif
struct Tray: View {
    @ObservedObject var studio: Studio
    @Environment(\.openWindow) private var open
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Text(studio.destinationLabel)
        if studio.typingPaused { Button("Resume Typing") { studio.resumeTyping() } }
        Button(studio.idle ? "Start in Window" : "Stop Dictation") {
            if studio.idle { show() }
            studio.toggle()
        }.disabled(!studio.canToggle)
        Button("Show RippleType") { show() }
        UpdateCommand(updates: studio.updates, show: show, install: studio.installUpdate).disabled(!studio.idle)
        Button("Settings…") {
            AppPresentation.prepareToShowWindow()
            openSettings()
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Copy Transcript") { studio.copyText() }.disabled(studio.fullText.isEmpty)
        Divider()
        Picker("Language", selection: $studio.language) {
            ForEach(Language.allCases) { Text($0.title).tag($0) }
        }.disabled(!studio.idle)
        Picker("Model", selection: $studio.modelID) {
            if studio.compatible.isEmpty { Text("Add a model").tag("") }
            ForEach(studio.compatible) { Text($0.label).tag($0.id) }
        }.disabled(!studio.idle)
        if let notice = studio.notice { Divider(); Text(notice) }
        Divider()
        Button("Quit RippleType") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    func show() {
        AppPresentation.prepareToShowWindow()
        if let window = NSApp.windows.first(where: { $0.title == "RippleType" && ($0.isVisible || $0.isMiniaturized) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else { open(id: "dictation") }
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct Panel: View {
    @ObservedObject var studio: Studio
    @State private var clear = false
    @AppStorage("showHistory") private var showHistory = true
    @Environment(\.colorScheme) var scheme
    var border: Color { Color.primary.opacity(0.10) }
    var surface: Color { scheme == .light ? .white : Color.white.opacity(0.055) }
    var live: Bool { studio.recording }

    var body: some View {
        HStack(spacing: 0) {
            if showHistory && !(studio.iconOnly && !studio.idle) {
                HistorySidebar(studio: studio)
                Divider()
            }
            workspace
        }
    }

    private var workspace: some View {
        VStack(spacing: 18) {
            HStack(spacing: 11) {
                Button { showHistory.toggle() } label: { Image(systemName: "sidebar.left").font(.title3) }
                    .buttonStyle(.plain).help("Toggle history")
                Image(systemName: "waveform").font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 40, height: 40)
                    .background(iris.gradient, in: RoundedRectangle(cornerRadius: 12))
                Text("RippleType").font(.system(size: 24, weight: .bold, design: .rounded))
                Spacer()
                Label("On device", systemImage: "lock.fill").font(.callout.weight(.medium))
                    .foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 6)
                    .background(border.opacity(0.6), in: Capsule())
                SettingsLink { Image(systemName: "gearshape").font(.title3) }
                    .buttonStyle(.plain).help("Settings (⌘,)")
            }
            if studio.idle || studio.phase == .updating {
                UpdateBanner(updates: studio.updates, install: studio.installUpdate)
            }
            controls
            if let notice = studio.notice {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(notice).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { studio.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                }.font(.callout)
            }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Circle().fill(live ? Color.red : Color.secondary.opacity(0.5)).frame(width: 8, height: 8)
                    Text(studio.reading?.stamp ?? studio.destinationLabel).font(.headline).lineLimit(1)
                    if studio.reading == nil && (live || studio.elapsed > 0) {
                        Text(String(format: "%02d:%02d", studio.elapsed / 60, studio.elapsed % 60))
                            .font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let saved = studio.reading {
                        Button("Current") { studio.reading = nil }.buttonStyle(.borderless)
                        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([saved.url]) }.buttonStyle(.borderless)
                    } else if !studio.savedFiles.isEmpty {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(studio.savedFiles) }
                            .buttonStyle(.borderless)
                    } else if studio.saving.active {
                        Label(studio.saving.formats, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Save As…") { studio.exportText() }
                        .disabled(!studio.idle || studio.fullText.isEmpty).buttonStyle(.borderless)
                    Button { studio.copyText() } label: {
                        Label(studio.copied ? "Copied" : "Copy", systemImage: studio.copied ? "checkmark" : "doc.on.doc")
                    }.disabled(studio.fullText.isEmpty).buttonStyle(.borderless)
                    Divider().frame(height: 15)
                    Button { clear = true } label: { Image(systemName: "trash") }
                        .disabled(!studio.idle || studio.transcript.isEmpty || studio.reading != nil).buttonStyle(.borderless)
                        .help("Clear transcript")
                }.padding(.horizontal, 20).frame(height: 48)
                Divider()
                transcript
                Divider()
                transport
            }
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(border))
            HStack(spacing: 10) {
                Picker("Shortcut", selection: $studio.delivery) {
                    ForEach(Delivery.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 222).disabled(!studio.idle || !studio.shortcutAvailable)
                Spacer()
                if studio.shortcutAvailable {
                    Text(studio.delivery == .live ? "Focus a text field and press" : "Start or stop from anywhere")
                        .foregroundStyle(.secondary)
                    Text(studio.hotKey.label).font(.callout.weight(.medium))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(surface, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(border))
                        .help("Change the shortcut in Settings")
                }
            }.font(.callout)
        }
        .padding(.horizontal, 26).padding(.bottom, 22).padding(.top, 18)
        .frame(minWidth: 740, minHeight: 540)
        .background((scheme == .dark ? Color(white: 0.105) : Color(red: 0.957, green: 0.958, blue: 0.98)).ignoresSafeArea())
        .tint(iris)
        .alert("Clear the transcript?", isPresented: $clear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { studio.transcript = ""; studio.elapsed = 0 }
        } message: { Text("This removes all text in this window. It can’t be undone.") }
    }

    private var controls: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Language").font(.callout.weight(.medium))
                    if studio.language != .english {
                        Picker("Chinese script", selection: $studio.script) {
                            ForEach(["Original", "简体", "繁體"], id: \.self) { Text($0) }
                        }.labelsHidden().controlSize(.small).frame(width: 92)
                    }
                }.frame(height: 20)
                Picker("Language", selection: $studio.language) {
                    ForEach(Language.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large).frame(width: 248)
                    .help("Auto detects the spoken language for each phrase.")
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Local model").font(.callout.weight(.medium)).frame(height: 20)
                HStack(spacing: 8) {
                    Picker("Local model", selection: $studio.modelID) {
                        if studio.compatible.isEmpty { Text("Add a compatible model").tag("") }
                        ForEach(studio.compatible) { Text($0.label).tag($0.id) }
                    }.labelsHidden().controlSize(.large)
                        .frame(maxWidth: .infinity).help(studio.modelID)
                    Menu {
                        Button("Add custom model…") { studio.addModel() }
                        Button("Refresh models") { studio.refresh() }
                        if let model = studio.model {
                            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.url]) }
                            if studio.customPaths.contains(model.id) {
                                Button("Remove from list") { studio.forgetModel() }
                            }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuIndicator(.hidden).fixedSize().controlSize(.large).help("Add or manage local models")
                }
            }
        }.disabled(!studio.idle)
    }

    @ViewBuilder private var transcript: some View {
        if studio.iconOnly && !studio.idle {
            VoiceWave(meter: studio.meter, color: iris)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if studio.reading != nil {
            ScrollView {
                Text(studio.historicalText.isEmpty ? "No speech detected." : studio.historicalText)
                    .font(.system(size: 21)).lineSpacing(7).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(22)
            }.id(studio.reading?.id)
        } else if studio.fullText.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: live ? "waveform" : "text.alignleft").font(.system(size: 26, weight: .medium))
                    .foregroundStyle(iris).frame(width: 56, height: 56)
                    .background(iris.opacity(0.09), in: Circle())
                Text(emptyTitle).font(.system(size: 18, weight: .semibold))
                Text(emptyDetail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading) {
                        (Text(studio.transcript) + Text(studio.pending).foregroundColor(scheme == .dark ? .mint : iris))
                            .font(.system(size: 21)).lineSpacing(7).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 2).id("end")
                    }.padding(22)
                }.onChange(of: studio.fullText, initial: true) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    var emptyTitle: String {
        if studio.model == nil { return "Choose a local model" }
        if live { return "Listening…" }
        if studio.idle { return "Your words will appear here" }
        return studio.phase.rawValue + "…"
    }
    var emptyDetail: String {
        if studio.model == nil { return "Use the ••• menu to add a compatible whisper.cpp .bin file." }
        if live { return "Highlighted words may change as you speak." }
        return "Every start opens a fresh transcript."
    }

    private var transport: some View {
        HStack(spacing: 16) {
            HStack(spacing: 3) {
                ForEach(studio.meter.indices, id: \.self) { i in
                    Capsule().fill(live ? iris : Color.secondary.opacity(0.35))
                        .frame(width: 3, height: 4 + studio.meter[i] * 32)
                }
            }.accessibilityLabel("Microphone level")
            Spacer()
            Button { studio.toggle() } label: {
                HStack(spacing: 9) {
                    if studio.idle || live {
                        Image(systemName: live ? "stop.fill" : "mic.fill")
                    } else { ProgressView().controlSize(.small) }
                    Text(live ? "Stop dictation" : (studio.idle ? "Start in window" : studio.phase.rawValue))
                }.font(.headline).foregroundStyle(.white)
                    .frame(minWidth: 158, minHeight: 42).padding(.horizontal, 6)
                    .background((live ? Color.red : iris).gradient, in: RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain).disabled(!studio.canToggle)
                .opacity(studio.canToggle ? 1 : 0.65)
                .help("Transcribe in this window. Use the shortcut to type in another app.")
        }.padding(.horizontal, 20).frame(height: 76)
    }
}
