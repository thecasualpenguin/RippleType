import SwiftUI
import UniformTypeIdentifiers

struct Preferences: View {
    @ObservedObject var studio: Studio
    @State private var folderIssue: String?
    @State private var appIssue: String?
    @State private var page = 0
    @AppStorage(UpdateChecker.preference) private var automaticUpdates = true
    @Environment(\.controlActiveState) private var active

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    Button { page = index } label: {
                        Label(["Dictation", "Saving", "Models", "Compatibility"][index],
                              systemImage: ["mic", "folder", "cpu", "app.badge.checkmark"][index])
                            .font(.callout.weight(.medium))
                            .foregroundStyle(page == index ? Color.white : Color.primary)
                            .frame(width: index == 3 ? 146 : 116, height: 30)
                            .background(page == index ? Color.indigo : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).accessibilityAddTraits(page == index ? .isSelected : [])
                }
            }.padding(4).background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                .padding(.vertical, 10)
            Divider()
            if page == 0 { general }
            else if page == 1 { storage }
            else if page == 2 { models }
            else { compatibility }
        }
        .frame(width: 570, height: 575)
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { studio.cancelCapture() }
        .onChange(of: page) { _, _ in studio.cancelCapture() }
        .onChange(of: active) { _, state in
            if state != .key { studio.cancelCapture() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            studio.cancelCapture()
        }
    }

    private var general: some View {
        Form {
            Section("Dictation shortcut") {
                HStack {
                    Text(studio.recordingKey ? "Press shortcut…" : studio.hotKey.label)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Spacer()
                    Button(studio.recordingKey ? "Cancel" : "Change…") {
                        if studio.recordingKey { studio.cancelCapture() } else { studio.captureKey() }
                    }
                    Button("Reset") { studio.changeKey(.standard) }
                        .disabled(studio.hotKey == .standard && studio.shortcutAvailable)
                }.disabled(!studio.idle)
                if let message = studio.shortcutMessage {
                    Text(message).foregroundStyle(.orange)
                } else if !studio.idle {
                    Text("Stop dictation to change these settings.").foregroundStyle(.secondary)
                } else if studio.recordingKey {
                    Text("Use Control, Option or Command with a key, or press a function key. Esc cancels.")
                } else if !studio.shortcutAvailable {
                    Text("Shortcut unavailable. Choose a different combination.").foregroundStyle(.orange)
                } else {
                    Text("Starts and stops dictation from any app.").foregroundStyle(.secondary)
                }
            }
            Section("When starting with the shortcut") {
                Picker("Output", selection: $studio.delivery) {
                    ForEach(Delivery.allCases) { Text($0.rawValue).tag($0) }
                }
                Text(deliveryHelp).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Compact waveform without captions", isOn: $studio.iconOnly)
                Stepper(value: $studio.previewLines, in: Studio.lineRange) {
                    HStack {
                        Text("Preview lines")
                        Spacer()
                        Text("\(studio.previewLines)").monospacedDigit()
                    }
                }.disabled(studio.iconOnly)
                    .help("How many recent lines to show in the floating caption window")
                HStack {
                    Text("Drag the floating preview to remember its position.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset position") { studio.captionPlacement = nil }
                        .disabled(studio.captionPlacement == nil)
                }
            }.disabled(!studio.idle || studio.recordingKey)
            Section {
                Toggle("Hide Dock icon when windows are closed or minimized", isOn: $studio.hideDock)
                    .help("While a window is open, RippleType appears in the Dock so macOS can show its menus.")
                Toggle("Automatically check GitHub for updates", isOn: $automaticUpdates)
            }
            Section {
                HStack {
                    Label(studio.trusted ? "Accessibility enabled" : "Accessibility off",
                          systemImage: studio.trusted ? "checkmark.circle.fill" : "person.crop.circle.badge.exclamationmark")
                    Spacer()
                    Button("Check") { studio.checkTrust() }
                    Button("Open Accessibility…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                if !studio.trusted {
                    Text("For automatic typing, add this copy using + in Accessibility. Clipboard copying works without access.")
                    Button("Reveal this copy in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
                }
            }.onAppear { studio.checkTrust() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in studio.checkTrust() }
        }.formStyle(.grouped)
    }

    private var deliveryHelp: String {
        switch studio.delivery {
        case .window: return "Keep the transcript in RippleType without sending text to another app."
        case .live: return "Type stable words as you speak. If focus changes, return to the original field and click Resume on the floating panel to send queued words."
        case .paste: return "Always copy the finished transcript to the clipboard. If the original field is still focused, paste there too."
        }
    }

    private var compatibility: some View {
        Form {
            Section {
                Toggle("Detect clicks with the I-beam pointer", isOn: $studio.detectTextClicks)
                    .disabled(!studio.idle)
                Text("Click inside the editor and press your shortcut within 15 seconds. If the editor is hidden, RippleType can use that window even when the app isn’t listed below. Hovering alone won’t start typing.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Some read-only text also shows an I-beam. Check for a blinking insertion point and keep the same chat open. RippleType may miss a change of field inside the window.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Use window focus when the editor is hidden")
            }
            Section {
                ForEach(studio.windowApps.keys.sorted(), id: \.self) { id in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(studio.windowApps[id] ?? id)
                            Text(id).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove") { studio.windowApps.removeValue(forKey: id) }
                    }
                }
                HStack {
                    Button("Add app…") { selectApp() }
                    if studio.windowApps[FieldPolicy.weChat] == nil {
                        Button("Add WeChat") { studio.windowApps[FieldPolicy.weChat] = "WeChat" }
                    }
                }
                if let appIssue { Text(appIssue).foregroundStyle(.orange) }
            } header: {
                Text("Allow window focus even without an I-beam")
            } footer: {
                Text("Add only apps you trust. Avoid password and sensitive fields. If typing pauses, click the intended field in the original window and choose Resume.")
                    .fixedSize(horizontal: false, vertical: true)
            }.disabled(!studio.idle)
        }.formStyle(.grouped)
    }

    private func selectApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add app"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else {
            appIssue = "Select a different application."
            return
        }
        studio.windowApps[id] = url.deletingPathExtension().lastPathComponent
        appIssue = nil
    }

    private var storage: some View {
        Form {
            Section {
                Toggle("Save audio recordings (.wav)", isOn: $studio.saving.audio)
                Toggle("Save transcripts (.txt)", isOn: $studio.saving.text)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Save folder", systemImage: "folder")
                        Spacer()
                        if studio.saving.customFolder != nil {
                            Button("Use default") { studio.saving.customFolder = nil; folderIssue = nil }
                        }
                        Button("Show") {
                            do {
                                try studio.saving.prepare()
                                NSWorkspace.shared.open(studio.saving.folder)
                                folderIssue = nil
                            } catch { folderIssue = error.localizedDescription }
                        }
                        Button("Choose…") { choose() }
                    }
                    Text(studio.saving.folder.path).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(3).truncationMode(.middle)
                    if let folderIssue { Text(folderIssue).foregroundStyle(.orange) }
                }
            } header: {
                Text("Automatic saving")
            } footer: {
                if !studio.saving.active {
                    Text("Automatic saving is off. Audio is discarded after processing. Save As keeps the current transcript before you clear it, start again or quit.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.disabled(!studio.idle || studio.recordingKey)
        }.formStyle(.grouped)
    }

    private func choose() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.directoryURL = studio.saving.folder
        picker.prompt = "Choose"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        var choice = studio.saving
        choice.customFolder = url.path
        do {
            try choice.prepare()
            studio.saving = choice
            folderIssue = nil
        } catch { folderIssue = error.localizedDescription }
    }

    private var models: some View {
        Form {
            Section("Selected models") {
                ForEach(Language.allCases) { lang in
                    HStack {
                        Text(lang.title).fontWeight(.medium)
                        if lang == studio.language { Text("Selected").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Text(studio.selection(for: lang)?.name ?? "None")
                    }
                }
            }
            Section("Local files") {
                ForEach(studio.models) { model in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.label)
                            Text(model.id).textSelection(.enabled).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2).truncationMode(.middle).help(model.id)
                        }
                        Spacer()
                        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([model.url]) }
                    }
                }
                HStack {
                    Button("Open Models folder") { NSWorkspace.shared.open(Model.folder) }
                    Spacer()
                    Button("Add custom model…") { studio.addModel() }.disabled(!studio.idle)
                }
            }
        }.formStyle(.grouped)
    }
}
