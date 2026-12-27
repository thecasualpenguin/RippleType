import SwiftUI

struct AppRelease: Decodable {
    static let repository = "thecasualpenguin/RippleType"
    private static let path = "repos/\(repository)/releases"

    struct Asset: Decodable {
        let name: String
        let state: String
    }

    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    var version: String { String(tag_name.dropFirst()) }
    var page: URL { URL(string: "https://github.com/\(Self.repository)/releases/tag/\(tag_name)")! }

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
                  release.assets.contains(where: {
                      $0.name == "RippleType-\(release.version).zip" && $0.state == "uploaded"
                  }) else { continue }
            highest = numbers
            result = release
        }
        return result
    }

    static func fetch(session: URLSession = .shared) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.github.com/\(path)")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("RippleType", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 404:
            // A private repository is invisible to anonymous clients. Let gh handle
            // authentication without reading its credentials into RippleType.
            return try await Task.detached(priority: .utility) { try privateFeed() }.value
        case 403, 429: throw Problem("GitHub limited this request. Try again later.")
        default: throw Problem("GitHub couldn’t provide the releases. Try again later.")
        }
    }

    private static func privateFeed() throws -> Data {
        let issue = Problem("Can’t access \(repository). For a private repository, sign in with gh auth login.")
        guard let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(where: {
            FileManager.default.isExecutableFile(atPath: $0)
        }) else { throw issue }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = ["api", "--hostname", "github.com", path]
        process.environment = ProcessInfo.processInfo.environment.merging(
            ["GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1"]) { _, new in new }
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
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
        guard !checking, manual || automatic else { return }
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

    func dismiss() {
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

    var body: some View {
        if let release = updates.release {
            Button("View RippleType \(release.version) Update…") { show() }
        }
        Button(updates.checking ? "Checking for Updates…" : "Check for Updates…") {
            show()
            Task { await updates.check(manual: true) }
        }.disabled(updates.checking)
    }
}

struct UpdateBanner: View {
    @ObservedObject var updates: UpdateChecker

    var body: some View {
        if let release = updates.release {
            HStack {
                Label("RippleType \(release.version) is available.", systemImage: "arrow.down.circle")
                    .font(.headline)
                Spacer()
                Button("Later") { updates.dismiss() }
                Button { NSWorkspace.shared.open(release.page) } label: {
                    Label("View Update…", systemImage: "arrow.up.right.square")
                        .fontWeight(.medium).foregroundStyle(.indigo)
                }
                    .help("Open the release on GitHub to download the update")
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
