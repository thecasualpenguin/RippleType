import SwiftUI

struct AppRelease: Decodable {
    static let repository = "thecasualpenguin/RippleType"
    private static let path = "repos/\(repository)/releases"

    struct Asset: Decodable {
        let name: String
        let state: String
        let id: Int64?
        let digest: String?
        let size: Int?
    }

    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    var version: String { String(tag_name.dropFirst()) }
    var asset: Asset? {
        assets.first { $0.name == "RippleType-\(version).zip" && $0.state == "uploaded" }
    }

    // Treat 1.5 and 1.5.0 as equal. Only offer finished, packaged releases.
    private static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard let number = Int(part), String(number) == part, number >= 0 else { return nil }
            numbers.append(number)
        }
        if numbers.count == 2 { numbers.append(0) }
        return numbers
    }

    static func newer(than installed: String, in data: Data) throws -> AppRelease? {
        guard var highest = components(installed) else { throw Problem("Couldn’t read this app’s version.") }
        var result: AppRelease?
        for release in try JSONDecoder().decode([AppRelease].self, from: data) {
            guard !release.draft, !release.prerelease, release.tag_name.hasPrefix("v"),
                  let numbers = components(release.version), highest.lexicographicallyPrecedes(numbers),
                  release.asset != nil else { continue }
            highest = numbers
            result = release
        }
        return result
    }

    static func fetch(session: URLSession = .shared, assetID: Int64? = nil) async throws -> Data {
        let path = Self.path + (assetID.map { "/assets/\($0)" } ?? "")
        let accept = assetID == nil ? "application/vnd.github+json" : "application/octet-stream"
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: assetID == nil ? 15 : 90)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("RippleType", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 404:
            // A private repository is invisible to anonymous clients. Let gh handle
            // authentication without reading its credentials into RippleType.
            return try await Task.detached(priority: .utility) { try privateFeed(path, accept: accept) }.value
        case 403, 429: throw Problem("GitHub limited this request. Try again later.")
        default: throw Problem("GitHub couldn’t provide the releases. Try again later.")
        }
    }

    private static func privateFeed(_ path: String, accept: String) throws -> Data {
        let issue = Problem("Can’t access \(repository). For a private repository, sign in with gh auth login.")
        guard let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) else { throw issue }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = ["api", "--hostname", "github.com", path, "-H", "Accept: \(accept)"]
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"]) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + (accept == "application/octet-stream" ? 100 : 20)) {
            if process.isRunning { process.terminate() }
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw issue }
        return data
    }
}

@MainActor final class UpdateChecker: ObservableObject {
    nonisolated static let preference = "automaticallyCheckForUpdates"
    static let interval: TimeInterval = 24 * 60 * 60
    @Published private(set) var checking = false
    @Published private(set) var release: AppRelease?
    @Published private(set) var message: String?
    @Published private(set) var installing = false
    @Published private(set) var installError: String?
    private let defaults: UserDefaults
    private let version: String
    private let fetch: () async throws -> Data
    private var timer: Timer?

    init(defaults: UserDefaults, version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
         fetch: @escaping () async throws -> Data = { try await AppRelease.fetch() }) {
        self.defaults = defaults
        self.version = version
        self.fetch = fetch
    }

    func start() {
        guard timer == nil else { return }
        Task { await check() }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        timer?.tolerance = 300
    }

    private var automatic: Bool { defaults.object(forKey: Self.preference) as? Bool ?? true }

    func check(manual: Bool = false) async {
        guard !checking, !installing, manual || automatic else { return }
        installError = nil
        checking = true
        defer { checking = false }
        if manual {
            release = nil
            message = "Checking for updates…"
        }
        do {
            let candidate = try AppRelease.newer(than: version, in: await fetch())
            guard manual || automatic else { return }
            message = nil
            if !manual, let candidate, defaults.string(forKey: "deferredVersion") == candidate.version,
               defaults.double(forKey: "deferredUntil") > Date.now.timeIntervalSince1970 {
                return
            }
            release = candidate
            if manual && candidate == nil { message = "RippleType \(version) is up to date." }
        } catch {
            if manual { message = "Couldn’t check for updates. \(error.localizedDescription)" }
        }
    }

    func install(_ selected: AppRelease) async {
        guard !installing, !checking, release?.tag_name == selected.tag_name else { return }
        installing = true
        installError = nil
        message = "Downloading RippleType \(selected.version)…"
        do {
            let data = try await UpdateInstaller.download(selected)
            message = "Verifying and installing…"
            let staged = try await Task.detached(priority: .userInitiated) {
                let update = try UpdateInstaller.stage(selected, data: data, target: Bundle.main.bundleURL)
                do { try update.backup(in: Model.support.appendingPathComponent("RippleType/Backups")) }
                catch {
                    try? FileManager.default.removeItem(at: update.staged.deletingLastPathComponent())
                    throw error
                }
                return update
            }.value
            try staged.replaceAndRelaunch()
            NSApp.terminate(nil)
        } catch {
            installing = false
            message = nil
            installError = error.localizedDescription
        }
    }

    func dismiss() {
        guard !installing else { return }
        installError = nil
        if let release {
            defaults.set(release.version, forKey: "deferredVersion")
            defaults.set(Date.now.timeIntervalSince1970 + Self.interval, forKey: "deferredUntil")
        }
        release = nil
        message = nil
    }
}

struct UpdateCommand: View {
    @ObservedObject var updates: UpdateChecker
    let show: () -> Void
    let install: () -> Void

    var body: some View {
        if let release = updates.release {
            Button("Update to RippleType \(release.version)…") { show(); install() }
                .disabled(updates.installing || updates.checking)
        }
        Button(updates.checking ? "Checking for Updates…" : "Check for Updates…") {
            show()
            Task { await updates.check(manual: true) }
        }.disabled(updates.checking || updates.installing)
    }
}

struct UpdateBanner: View {
    @ObservedObject var updates: UpdateChecker

    let install: () -> Void

    var body: some View {
        if updates.installing {
            HStack {
                ProgressView().controlSize(.small)
                Text(updates.message ?? "Updating…")
                Spacer()
            }
        } else if let release = updates.release {
            VStack(alignment: .leading) {
                HStack {
                    Label("RippleType \(release.version) is available.", systemImage: "arrow.down.circle")
                        .font(.headline)
                    Spacer()
                    Button("Later") { updates.dismiss() }
                    Button(action: install) {
                        Label(updates.installError == nil ? "Update" : "Retry Update", systemImage: "arrow.down.to.line")
                            .fontWeight(.semibold).foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Color.indigo, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).disabled(updates.checking)
                        .help("Download, install and restart RippleType")
                }
                if let error = updates.installError {
                    Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if let message = updates.message {
            HStack {
                Text(message).font(.callout)
                Spacer()
                if !updates.checking {
                    Button { updates.dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).help("Dismiss")
                }
            }
        }
    }
}
