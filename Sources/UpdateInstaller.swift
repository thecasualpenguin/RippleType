import Foundation
import CryptoKit

struct UpdateInstaller {
    let target: URL
    let staged: URL

    static func download(_ release: AppRelease, session: URLSession = .shared) async throws -> Data {
        guard let asset = release.asset, let id = asset.id, id > 0,
              let size = asset.size, (1...64*1024*1024).contains(size), asset.digest != nil else {
            throw Problem("The release has no verifiable download. Check for updates again.")
        }
        return try await AppRelease.fetch(session: session, assetID: id)
    }

    static func verify(_ data: Data, for release: AppRelease) throws {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard let asset = release.asset, asset.size == data.count,
              asset.digest == "sha256:" + hash else {
            throw Problem("The update didn’t match the GitHub checksum. Your app is unchanged.")
        }
    }

    // Only extract the files produced by build.sh. No archive paths or symlinks
    // are used as filesystem destinations.
    private static func run(_ tool: String, _ arguments: [String], output: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        var file: FileHandle?
        defer { try? file?.close() }
        if let output {
            try Data().write(to: output, options: .withoutOverwriting)
            file = try FileHandle(forWritingTo: output)
            process.standardOutput = file
        }
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Problem("Update failed during \(process.executableURL!.lastPathComponent). Your app is unchanged.")
        }
    }

    static func stage(_ release: AppRelease, data: Data, target: URL) throws -> UpdateInstaller {
        try verify(data, for: release)
        let files = FileManager.default
        let parent = target.deletingLastPathComponent()
        guard target.lastPathComponent == "RippleType.app", files.isWritableFile(atPath: parent.path),
              try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw Problem("Move RippleType.app to a writable Applications folder and try again.")
        }
        let directory = parent.appendingPathComponent(".RippleType-" + UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let zip = directory.appendingPathComponent("update.zip")
            try data.write(to: zip)
            let candidate = directory.appendingPathComponent("RippleType.app")
            let contents = candidate.appendingPathComponent("Contents")
            for folder in ["MacOS", "Resources", "_CodeSignature"] {
                try files.createDirectory(at: contents.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            for item in ["Info.plist", "_CodeSignature/CodeResources", "Resources/RippleType.icns",
                         "Resources/whisper.cpp-LICENSE.txt", "MacOS/RippleEngine", "MacOS/RippleType",
                         "MacOS/RippleRelaunch"] {
                let destination = contents.appendingPathComponent(item)
                try run("/usr/bin/unzip", ["-p", zip.path, "RippleType.app/Contents/" + item], output: destination)
                if item.hasPrefix("MacOS/") {
                    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
                }
            }
            let info = try Data(contentsOf: contents.appendingPathComponent("Info.plist"))
            guard let plist = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any],
                  plist["CFBundleIdentifier"] as? String == "local.havenville.RippleType",
                  plist["CFBundleExecutable"] as? String == "RippleType",
                  plist["CFBundleShortVersionString"] as? String == release.version else {
                throw Problem("The downloaded app has the wrong identity or version.")
            }
            try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
            try files.removeItem(at: zip)
            return UpdateInstaller(target: target, staged: candidate)
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    func backup(in directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let zip = directory.appendingPathComponent("RippleType-previous.zip")
        let temporary = directory.appendingPathComponent(UUID().uuidString + ".zip")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Self.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "--norsrc", target.path, temporary.path])
        try Self.run("/usr/bin/unzip", ["-tqq", temporary.path])
        guard rename(temporary.path, zip.path) == 0 else { throw Problem("Couldn’t save the previous version.") }
    }

    func swap() throws {
        guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
            throw Problem("Couldn’t replace RippleType. Check the folder permissions.")
        }
    }

    func replaceAndRelaunch() throws {
        // After the atomic swap the previous, trusted helper lives in staged.
        let helper = Process()
        helper.executableURL = staged.appendingPathComponent("Contents/MacOS/RippleRelaunch")
        helper.arguments = [String(getpid()), target.path, staged.path]
        do {
            try swap()
        } catch {
            try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
            throw error
        }
        do { try helper.run() }
        catch {
            try swap()
            try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
            throw Problem("Couldn’t start the relaunch helper. The previous version was restored.")
        }
    }
}
