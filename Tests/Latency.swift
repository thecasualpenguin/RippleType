import Foundation

@main struct Latency {
    static func main() throws {
        signal(SIGPIPE, SIG_IGN)
        let model = Model.preferred(for: .auto, in: Model.discover(customPaths: []), saved: nil)!
        let helper = URL(fileURLWithPath: ".build/RippleType.app/Contents/MacOS/RippleEngine")
        let raw = try Data(contentsOf: URL(fileURLWithPath: ".build/en.raw"))
        let audio = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        func now() -> Double { ProcessInfo.processInfo.systemUptime }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = SaveOptions(audio: true, text: true, customFolder: dir.path)
        let loaded = DispatchSemaphore(value: 0)
        let startLoading = now()
        Decoder.prepare(model, .auto, helper) { loaded.signal() }
        precondition(loaded.wait(timeout: .now()+45) == .success)
        print("Background model load:", now() - startLoading)
        for length in [1.1, 1.8, 2.9, 1.1, 1.8, 2.9] {
            let archive = try Archive(settings) { fatalError($0) }!
            let done = DispatchSemaphore(value: 0)
            var ready = 0.0, decoded = 0.0
            var result = ""
            var drafts = 0
            let session = Session { error in
                if let error { fatalError(error.localizedDescription) }
                decoded = now()
                archive.finish { _ in done.signal() }
            }
            let start = now()
            session.start(model, language: .auto, executable: helper, ready: { ready = now() }) { text, final in
                if final { archive.phrase(text); result += text } else { drafts += 1 }
            }
            for i in 0..<Int((length * 20).rounded()) {
                Thread.sleep(forTimeInterval: max(0, start + Double(i + 1) / 20 - now()))
                let batch = Array(audio[(i*800)..<((i+1)*800)])
                archive.audio(batch)
                session.offer(batch)
            }
            let stop = now()
            session.offer([], end: true)
            precondition(done.wait(timeout: .now()+45) == .success)
            print(String(format: "clip %.1fs  load %.3fs  stop %.3fs  save %.3fs", length, ready-start, now()-stop, now()-decoded), "drafts", drafts, result)
            fflush(stdout)
            precondition(!result.isEmpty)
        }
    }
}
