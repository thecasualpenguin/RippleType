import Foundation

final class Engine {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var reader: FileHandle { output.fileHandleForReading }
    private var writer: FileHandle { input.fileHandleForWriting }
    var running: Bool { process.isRunning }

    init(model: Model, language: Language, executable: URL) throws {
        guard model.supports(language) else { throw Problem("Choose a multilingual model for Chinese or Auto.") }
        process.executableURL = executable
        process.arguments = [model.id, language.rawValue]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        do {
            guard try receive() == "ready" else { throw Problem("Unexpected response from speech engine.") }
        } catch {
            close()
            throw Problem("Couldn’t load \(model.name). Check that the file is a complete Whisper GGML model.")
        }
    }
    func close() {
        try? writer.close()
        if process.isRunning { process.terminate() }
    }
    deinit { close() }

    private func read(_ length: Int) throws -> Data {
        var data = Data()
        while data.count < length {
            var p = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let status = poll(&p, 1, 30_000)
            if status < 0 && errno == EINTR { continue }
            guard status > 0, let bytes = try reader.read(upToCount: length - data.count), !bytes.isEmpty else {
                throw Problem("Speech engine stopped responding. Try a different model.")
            }
            data.append(bytes)
        }
        return data
    }

    private func receive() throws -> String {
        let count = try read(4).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self)) }
        guard count < 1_000_000 else { throw Problem("Invalid response from speech engine.") }
        return String(decoding: try read(count), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func decode(_ samples: [Float]) throws -> String {
        var size = UInt32(samples.count * 4)
        try writer.write(contentsOf: withUnsafeBytes(of: &size) { Data($0) })
        try writer.write(contentsOf: samples.withUnsafeBytes { Data($0) })
        return try receive()
    }
}

// Session and preload work share a serial queue. A model can stay resident
// across recordings, but each recording gets its own Stream and text state.
enum Decoder {
    static let queue = DispatchQueue(label: "RippleType.inference", qos: .userInitiated)
    private static var cache: (URL, URL, Language, Date?, Engine)?

    static func get(_ model: Model, _ language: Language, _ executable: URL) throws -> Engine {
        dispatchPrecondition(condition: .onQueue(queue))
        let modified = try model.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let (url, binary, lang, date, engine) = cache,
           url == model.url, binary == executable, lang == language, date == modified, engine.running {
            return engine
        }
        cache = nil
        let engine = try Engine(model: model, language: language, executable: executable)
        cache = (model.url, executable, language, modified, engine)
        return engine
    }

    static func discard() {
        dispatchPrecondition(condition: .onQueue(queue))
        cache = nil
    }

    static func prepare(_ model: Model, _ language: Language, _ executable: URL, done: @escaping () -> Void) {
        queue.async {
            // Loading initializes Metal without opening the mic. A real start
            // retries and presents an error if this background attempt failed.
            _ = try? get(model, language, executable)
            done()
        }
    }
}
