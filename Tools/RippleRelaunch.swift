import AppKit

// Run by the previous version, which has just moved to the staging directory.
let args = CommandLine.arguments
guard args.count == 4, let parent = Int32(args[1]), parent > 1 else { exit(1) }
let target = URL(fileURLWithPath: args[2])
let previous = URL(fileURLWithPath: args[3])
let stage = previous.deletingLastPathComponent()
guard target.lastPathComponent == "RippleType.app", previous.lastPathComponent == "RippleType.app",
      stage.lastPathComponent.hasPrefix(".RippleType-"),
      stage.deletingLastPathComponent().path == target.deletingLastPathComponent().path,
      previous.appendingPathComponent("Contents/MacOS/RippleRelaunch").path == Bundle.main.executableURL?.path,
      Bundle(url: target)?.bundleIdentifier == "local.havenville.RippleType" else { exit(1) }

for _ in 0..<300 where kill(parent, 0) == 0 { usleep(100_000) }
guard kill(parent, 0) != 0 else { exit(1) }
NSWorkspace.shared.openApplication(at: target, configuration: .init()) { app, _ in
    if app != nil {
        try? FileManager.default.removeItem(at: stage)
        exit(0)
    }
    // Launch Services refused the update. Put the known working app back.
    if renamex_np(previous.path, target.path, UInt32(RENAME_SWAP)) == 0 {
        NSWorkspace.shared.openApplication(at: target, configuration: .init()) { _, _ in exit(1) }
    } else {
        NSWorkspace.shared.activateFileViewerSelecting([previous])
        exit(1)
    }
}
RunLoop.main.run()
