import Foundation

private final class FeedStub: URLProtocol {
    static var status = 200
    static var body = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        precondition(url.absoluteString == "https://api.github.com/repos/thecasualpenguin/RippleType/releases")
        precondition(request.httpMethod == "GET" && request.httpBody == nil)
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        let response = HTTPURLResponse(url: url, statusCode: Self.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct UpdateChecks {
    static func feed(_ versions: [String]) throws -> Data {
        let entries: [[String: Any]] = versions.map { version in
            ["tag_name": "v" + version, "draft": version == "9.0", "prerelease": version == "8.0",
             "assets": [["name": version == "7.0" ? "source.zip" : "RippleType-\(version).zip",
                         "state": version == "6.0" ? "starter" : "uploaded"]]]
        }
        return try JSONSerialization.data(withJSONObject: entries)
    }

    @MainActor static func main() async throws {
        let data = try feed(["1.9", "1.10", "1.5.7", "9.0", "8.0", "7.0", "6.0",
                             "2.0-beta", "2.0/other", "2.0.0.1", "2..0", "2.-1"])
        let newer = try AppRelease.newer(than: "1.5", in: data)
        precondition(newer?.page.absoluteString == "https://github.com/thecasualpenguin/RippleType/releases/tag/v1.10")
        let equal = try AppRelease.newer(than: "1.10.0", in: data)
        precondition(equal == nil)
        let patch = try AppRelease.newer(than: "1.5", in: feed(["1.5.1"]))
        precondition(patch?.version == "1.5.1")
        let empty = try AppRelease.newer(than: "1.5", in: feed([]))
        precondition(empty == nil)
        print("PASS • numeric versions, stable tags, release asset and destination checks")

        let id = "RippleType.updates-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: id)!
        defer { defaults.removePersistentDomain(forName: id) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FeedStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var requests = 0
        let updates = UpdateChecker(defaults: defaults, version: "1.5") {
            requests += 1
            return try await AppRelease.fetch(session: session)
        }
        FeedStub.body = data
        await updates.check()
        precondition(updates.release?.version == "1.10" && !updates.checking)
        updates.dismiss()
        await updates.check()
        precondition(updates.release == nil)
        await updates.check(manual: true)
        precondition(updates.release?.version == "1.10")
        updates.dismiss()
        FeedStub.body = try feed(["1.11"])
        await updates.check()
        precondition(updates.release?.version == "1.11")
        updates.dismiss()
        defaults.set(false, forKey: UpdateChecker.preference)
        await updates.check()
        precondition(requests == 4)
        FeedStub.body = try feed(["1.5.0"])
        await updates.check(manual: true)
        precondition(updates.message?.contains("up to date") == true && requests == 5)
        updates.dismiss()
        print("PASS • automatic and manual checks, Later, newer release, opt-out")

        defaults.set(true, forKey: UpdateChecker.preference)
        FeedStub.status = 429
        await updates.check()
        precondition(updates.message == nil && updates.release == nil)
        await updates.check(manual: true)
        precondition(updates.message?.contains("limited") == true)
        FeedStub.status = 200
        FeedStub.body = Data("bad response".utf8)
        await updates.check(manual: true)
        precondition(updates.message?.contains("Couldn’t check") == true && !updates.checking)
        let offline = UpdateChecker(defaults: defaults, version: "1.5") { throw URLError(.notConnectedToInternet) }
        await offline.check()
        precondition(offline.message == nil)
        await offline.check(manual: true)
        precondition(offline.message != nil && !offline.checking)
        print("PASS • rate limits, malformed replies, silent offline checks and manual errors")
    }
}
