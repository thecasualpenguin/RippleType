import AVFoundation

struct SaveOptions: Codable, Equatable {
    var audio = false
    var text = true
    var customFolder: String?
    var active: Bool { audio || text }
    var folder: URL {
        if let customFolder { return URL(fileURLWithPath: customFolder, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/RippleType", isDirectory: true)
    }
    var formats: String { [audio ? "WAV" : nil, text ? "TXT" : nil].compactMap { $0 }.joined(separator: " + ") }
    func prepare() throws {
        if customFolder == nil {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              FileManager.default.isWritableFile(atPath: folder.path) else {
            throw Problem("Can’t write to \(folder.path). Choose a writable folder in Settings.")
        }
    }
}

// One serial writer per session. No disk I/O on the mic tap or the decoder.
// Only committed text goes on disk. Audio includes pauses and the converter tail.
final class Archive {
    private let queue = DispatchQueue(label: "RippleType.saving", qos: .utility)
    private let options: SaveOptions
    private let stem: URL
    private let report: (String) -> Void
    private var wav: AVAudioFile?
    private var txt: FileHandle?
    private var failed = Set<String>()
    private var urls: [URL] = []
    private var previous = ""
    private let backlog = DispatchSemaphore(value: 600)
    private let overflow = NSLock()
    private var saturated = false

    init?(_ options: SaveOptions, report: @escaping (String) -> Void) throws {
        guard options.active else { return nil }
        try options.prepare()
        self.options = options
        self.report = report
        let time = DateFormatter()
        time.locale = Locale(identifier: "en_US_POSIX")
        time.dateFormat = "yyyy-MM-dd HH.mm.ss"
        stem = options.folder.appendingPathComponent("RippleType \(time.string(from: Date())) \(UUID().uuidString.prefix(8))")
        if options.text {
            let url = stem.appendingPathExtension("txt")
            try Data().write(to: url, options: .withoutOverwriting)
            txt = try FileHandle(forWritingTo: url)
            urls.append(url)
        }
    }

    private func failure(_ ext: String, _ error: Error) {
        if failed.insert(ext).inserted {
            urls.removeAll { $0.pathExtension == ext }
            report("Couldn’t save \(ext.uppercased()). \(error.localizedDescription)")
        }
    }

    func audio(_ samples: [Float]) {
        guard options.audio, !samples.isEmpty else { return }
        guard backlog.wait(timeout: .now()) == .success else {
            overflow.lock()
            if !saturated {
                saturated = true
                queue.async { self.failure("wav", Problem("Storage is too slow. The recording is incomplete.")) }
            }
            overflow.unlock()
            return
        }
        queue.async { [self] in
            defer { backlog.signal() }
            guard !failed.contains("wav") else { return }
            do {
                let file: AVAudioFile
                if let wav { file = wav }
                else {
                    let url = stem.appendingPathExtension("wav")
                    let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000,
                                               channels: 1, interleaved: true)!
                    guard !FileManager.default.fileExists(atPath: url.path) else { throw Problem("File already exists.") }
                    file = try AVAudioFile(forWriting: url, settings: format.settings,
                                           commonFormat: .pcmFormatFloat32, interleaved: false)
                    wav = file
                    urls.append(url)
                }
                let length = AVAudioFrameCount(samples.count)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: length),
                      let channel = buffer.floatChannelData?[0] else { throw Problem("Audio buffer unavailable.") }
                buffer.frameLength = length
                samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
                try file.write(from: buffer)
            } catch { failure("wav", error) }
        }
    }

    func phrase(_ value: String) {
        guard options.text, !value.isEmpty else { return }
        queue.async { [self] in
            guard !failed.contains("txt") else { return }
            do {
                let delta = joiner(after: previous, before: value) + value
                try txt?.write(contentsOf: Data(delta.utf8))
                previous = value
            } catch { failure("txt", error) }
        }
    }

    func finish(_ done: @escaping ([URL]) -> Void) {
        queue.async { [self] in
            wav = nil
            do { try txt?.synchronize(); try txt?.close() } catch { failure("txt", error) }
            txt = nil
            done(urls)
        }
    }
}
