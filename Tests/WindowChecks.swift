import AppKit

@main struct WindowChecks {
    @MainActor static func main() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        precondition(info["LSUIElement"] as? Bool != true)
        precondition(info["LSBackgroundOnly"] as? Bool != true)
        precondition(AppPresentation.isAppWindow([.titled, .fullSizeContentView, .closable]))
        precondition(AppPresentation.isAppWindow([.titled, .closable]))
        precondition(!AppPresentation.isAppWindow([.borderless, .nonactivatingPanel]))
        precondition(!AppPresentation.isAppWindow(.borderless))
        for hideDock in [false, true] {
            precondition(AppPresentation.policy(hideDock: hideDock, hasWindow: true) == .regular)
            let background = AppPresentation.policy(hideDock: hideDock, hasWindow: false)
            precondition(background == (hideDock ? .accessory : .regular))
        }
        print("PASS • foreground menus, background Dock preference and nonactivating captions")
    }
}
