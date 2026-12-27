import SwiftUI

@main struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let id = "RippleType.preview.\(UUID().uuidString)"
        let prefs = UserDefaults(suiteName: id)!
        defer { prefs.removePersistentDomain(forName: id) }
        let studio = Studio(defaults: prefs)
        studio.saving.customFolder = FileManager.default.temporaryDirectory.appendingPathComponent(id).path
        print("Global shortcut available:", studio.shortcutAvailable, "Models:", studio.models.map(\.name))
        for mode in ["idle", "active"] {
            if mode == "active" {
                studio.language = .chinese
                studio.phase = .listening
                studio.elapsed = 37
                studio.transcript = "今天我们正在测试中文语音识别。"
                studio.draft = "说话的时候，屏幕上会显示文字。"
                studio.meter = (0..<38).map { 0.2 + 0.75 * abs(sin(CGFloat($0)*0.53)) }
            }
            let view = NSHostingView(rootView: Panel(studio: studio)
                .environment(\.colorScheme, mode == "active" ? .dark : .light)
                .frame(width: 1050, height: 655))
            let win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1050, height: 655),
                               styleMask: [.borderless], backing: .buffered, defer: false)
            win.appearance = NSAppearance(named: mode == "active" ? .darkAqua : .aqua)
            win.contentView = view
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ".build/\(mode).png"))
        }
    }
}
