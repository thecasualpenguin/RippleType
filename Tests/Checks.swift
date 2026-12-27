import Foundation
import AVFoundation

@main struct Checks {
    static func main() throws {
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.contains("--startup") {
            try startup()
            return
        }
        if CommandLine.arguments.contains("--speech") {
            try custom()
            for language in [Language.english, .chinese] { try speech(language) }
            return
        }
        try conversion()
        var passes = 0
        let short = Stream(decode: { _ in passes += 1; return "test" }, emit: { _,_ in })
        try short.feed(Array(repeating: 0.1, count: 16000))
        try short.finish()
        precondition(passes == 1)
        try short.feed(Array(repeating: 0.1, count: 16000), preview: { false })
        try short.finish()
        precondition(passes == 2)
        var output = LiveOutput()
        var typed = ""
        try output.receive("We need blue tea", final: false)
        try output.receive("We need blue tea now", final: false)
        try output.flush { typed += $0 }
        precondition(typed == "We need blue")
        try output.receive("We need green tea now.", final: true)
        try output.flush { typed += $0 }
        precondition(typed == "We need blue tea now.")
        try output.receive("Keep speaking.", final: true)
        do { try output.flush { _ in throw Problem("focus changed") }; fatalError() }
        catch { precondition(output.pending == " Keep speaking.") }
        try output.receive("继续说话。", final: true)
        try output.flush { typed += $0 }
        try output.flush { _ in fatalError("duplicate") }
        precondition(typed == "We need blue tea now. Keep speaking.继续说话。")
        precondition(StableText.remaining(after: "今天早上", in: "今天晚上见。") == "见。")
        print("PASS • revisions, queued typing, resume without replay")
        var stable = StableText()
        var results = try ["I like to", "I like turtles a", "I like turtles a lot"].map {
            try stable.update($0, final: false)
        }
        results.append(try stable.update("I like turtles a lot.", final: true))
        precondition(results == ["", "I like", " turtles", " a lot."])
        var chinese = try stable.update("今天我们", final: false)
        chinese += try stable.update("今天我们一起", final: false)
        precondition(chinese == "今天")
        chinese += try stable.update("今天我们一起。", final: true)
        precondition(chinese == "今天我们一起。")
        precondition(joiner(after: "你好", before: "世界") == "")
        precondition(joiner(after: "Hi.", before: "Next") == " ")
        var calls = 0, final = 0, count = 0
        let stream = Stream(decode: { audio in
            calls += 1
            precondition(audio.count <= 192_000)
            return String(audio.count)
        }, emit: { text, done in
            if done { final += 1; count += Int(text)! }
        })
        try stream.feed(Array(repeating: 0, count: 320_000))
        precondition(calls == 0)
        for _ in 0..<500 { try stream.feed(Array(repeating: 0.1, count: 1600)) }
        precondition(final >= 4 && calls > 45)
        try stream.finish()
        precondition(count == 800_000 + 10 * 320)
        var ended = 0
        let pauses = Stream(decode: { _ in "yes" }, emit: { _, done in if done { ended += 1 } })
        for _ in 0..<3 {
            try pauses.feed(Array(repeating: 0.1, count: 6677))
            try pauses.feed(Array(repeating: 0, count: 14000))
        }
        precondition(ended == 3)
        try pauses.finish()
        precondition(ended == 3)
        print("PASS • silence, pause boundaries, 50 seconds continuous, stop, English and Chinese stable text")
    }

    // Simulate a short hotkey recording ending before the model is loaded.
    static func startup() throws {
        let helper = URL(fileURLWithPath: "/Applications/my_applications/RippleType.app/Contents/MacOS/RippleEngine")
        let model = Model.preferred(for: .english, in: Model.discover(customPaths: []), saved: nil)!
        let raw = try Data(contentsOf: URL(fileURLWithPath: ".build/en.raw"))
        let samples = raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(48_000)) }
        let done = DispatchSemaphore(value: 0)
        var finals: [String] = []
        let session = Session { error in
            if let error { print(error); exit(1) }
            done.signal()
        }
        session.start(model, language: .english, executable: helper, ready: {}) { value, final in
            if final { finals.append(value) }
        }
        session.offer(samples)
        session.offer([], end: true)
        precondition(done.wait(timeout: .now() + 40) == .success)
        precondition(finals.count == 1 && finals.first!.lowercased().contains("today"))
        print("PASS • audio queued and stopped during load •", finals)
    }

    static func conversion() throws {
        for rate in [16000.0, 44100.0, 48000.0] {
            let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate/10))!
            buffer.frameLength = buffer.frameCapacity
            let resampler = try Resampler(format)
            for channel in 0..<2 {
                for i in 0..<Int(buffer.frameLength) {
                    buffer.floatChannelData![channel][i] = Float(0.2 * sin(Double(i) * 2 * .pi * 440 / rate))
                }
            }
            var output: [Float] = []
            var counts: [Int] = []
            for _ in 0..<20 {
                let next = try resampler.convert(buffer)
                counts.append(next.count)
                output += next
            }
            output += try resampler.finish()
            precondition(abs(output.count - 32000) < 128, "rate \(rate) produced \(output.count) from \(counts)")
            precondition(output.allSatisfy(\.isFinite) && output.max()! > 0.1)
            print("PASS •", rate, "stereo → mono, samples", output.count)
        }
    }

    static func custom() throws {
        let all = Model.discover(customPaths: [])
        guard let source = all.first(where: { $0.url.lastPathComponent == "ggml-small.bin" }) else {
            throw Problem("The custom model test uses ggml-small.bin.")
        }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let custom = scratch.appendingPathComponent("测试 custom.bin")
        try FileManager.default.copyItem(at: source.url, to: custom)
        let invalid = scratch.appendingPathComponent("invalid.bin")
        try Data(repeating: 0, count: 11_000_000).write(to: invalid)
        precondition((try? Model(invalid, custom: true)) == nil)
        let found = Model.discover(customPaths: [custom.path, custom.path, invalid.path])
        precondition(found.count == all.count + 1)
        let id = custom.resolvingSymlinksInPath().path
        let model = Model.preferred(for: .chinese, in: found, saved: id)!
        precondition(model.id == id && model.custom)
        for m in found where !m.multilingual {
            precondition(!m.supports(.chinese) && !m.supports(.auto))
            precondition(Model.preferred(for: .chinese, in: found, saved: m.id)?.id != m.id)
        }
        let engine = try Engine(model: model, language: .auto,
            executable: URL(fileURLWithPath: ".build/RippleType.app/Contents/MacOS/RippleEngine"))
        for lang in ["en","zh"] {
            let raw = try Data(contentsOf: URL(fileURLWithPath: ".build/\(lang).raw"))
            let text = try engine.decode(raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) })
            print("Auto •", text)
            precondition(lang == "en" ? text.lowercased().contains("english") : text.contains("中文"))
        }
        print("PASS • custom model, auto language, format rejection, model filtering")
    }

    static func speech(_ language: Language) throws {
        let models = Model.discover(customPaths: [])
        guard let model = Model.preferred(for: language, in: models, saved: nil) else { throw Problem("No compatible model") }
        let audio = try Data(contentsOf: URL(fileURLWithPath: ".build/\(language.rawValue).raw"))
            .withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let helper = URL(fileURLWithPath: ".build/RippleType.app/Contents/MacOS/RippleEngine")
        let ready = DispatchSemaphore(value: 0)
        var stable = StableText(), typed = "", text = ""
        var start = Date(), first = 0.0, firstStable = 0.0
        let done = DispatchSemaphore(value: 0)
        let runner = Session { error in
            if let error { print("ERROR", error); exit(1) }
            done.signal()
        }
        runner.start(model, language: language, executable: helper, ready: { ready.signal() }) { part, final in
            let t = Date().timeIntervalSince(start)
            if first == 0 { first = t }
            do {
                let update = try stable.update(part, final: final)
                if firstStable == 0 && !update.isEmpty { firstStable = t }
                typed += update
            } catch { print(error.localizedDescription) }
            if final { text += joiner(after: text, before: part) + part }
            print(String(format: "%.2fs",t), final ? "final" : "draft", part)
        }
        precondition(ready.wait(timeout: .now() + 35) == .success)
        start = Date()
        for i in stride(from: 0, to: audio.count, by: 1600) {
            let end = min(i+1600, audio.count)
            Thread.sleep(until: start.addingTimeInterval(Double(end) / 16000))
            runner.offer(Array(audio[i..<end]))
        }
        let duration = Date().timeIntervalSince(start)
        runner.offer([], end: true)
        precondition(done.wait(timeout: .now() + 35) == .success)
        print(model.name, "first", first, "stable", firstStable, "duration", duration, "append-only", typed)
        precondition(first > 0 && first < duration && firstStable > 0 && firstStable < duration)
        precondition(language == .english ? text.lowercased().contains("continuous") : text.contains("中文"))
        print("PASS",language.title)
    }
}
