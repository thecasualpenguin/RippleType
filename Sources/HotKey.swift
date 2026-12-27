import AppKit
import Carbon.HIToolbox

enum WindowShortcut {
    static func isClose(_ event: NSEvent) -> Bool {
        event.type == .keyDown &&
        event.modifierFlags.intersection([.control, .option, .shift, .command]) == .command &&
        event.charactersIgnoringModifiers?.lowercased() == "w"
    }
}

struct HotKey: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32
    let key: String

    static let standard = HotKey(code: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), key: "Space")
    private static let flags: [(NSEvent.ModifierFlags, Int, String)] = [
        (.control, Int(controlKey), "⌃"), (.option, Int(optionKey), "⌥"),
        (.shift, Int(shiftKey), "⇧"), (.command, Int(cmdKey), "⌘")
    ]
    var label: String {
        Self.flags.filter { modifiers & UInt32($0.1) != 0 }.map { $0.2 }.joined() + " " + key
    }

    static func capture(_ event: NSEvent) throws -> HotKey {
        let flags = event.modifierFlags
        let code = Int(event.keyCode)
        let functionKeys = [kVK_F1,kVK_F2,kVK_F3,kVK_F4,kVK_F5,kVK_F6,kVK_F7,kVK_F8,kVK_F9,kVK_F10,
                            kVK_F11,kVK_F12,kVK_F13,kVK_F14,kVK_F15,kVK_F16,kVK_F17,kVK_F18,kVK_F19,kVK_F20]
        let modes = Self.flags.filter { flags.contains($0.0) }.reduce(0) { $0 | $1.1 }
        let name: String
        if let index = functionKeys.firstIndex(of: code) {
            name = "F\(index + 1)"
        } else {
            guard !flags.intersection([.command, .option, .control]).isEmpty else {
                throw Problem("Include Control, Option or Command, or use a function key.")
            }
            let special = [kVK_Space: "Space", kVK_Return: "Return", kVK_Tab: "Tab", kVK_Delete: "Delete",
                           kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
            if let label = special[code] { name = label }
            else if let text = event.characters(byApplyingModifiers: []), text.count == 1,
                    text.rangeOfCharacter(from: .controlCharacters) == nil { name = text.uppercased() }
            else { throw Problem("Try a letter, number, Space or a function key.") }
            if (modes == Int(cmdKey) && [kVK_ANSI_Q,kVK_ANSI_W,kVK_ANSI_C,kVK_ANSI_V,kVK_ANSI_X,
                                       kVK_ANSI_Z,kVK_ANSI_A,kVK_ANSI_Comma,kVK_Tab,kVK_Return,kVK_Space].contains(code))
                || (modes == Int(cmdKey | shiftKey) && code == kVK_ANSI_C) {
                throw Problem("That shortcut is reserved. Try another combination.")
            }
        }
        return HotKey(code: UInt32(code), modifiers: UInt32(modes), key: name)
    }
}
