import AVFoundation

final class Resampler {
    private let converter: AVAudioConverter
    private let mono: AVAudioFormat
    init(_ format: AVAudioFormat) throws {
        guard format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1),
              let converter = AVAudioConverter(from: format, to: mono) else {
            throw Problem("No usable microphone. Select an input device in System Settings → Sound.")
        }
        self.mono = mono
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> [Float] {
        let count = ceil(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(count) + 128) else {
            throw Problem("Couldn’t allocate the microphone buffer.")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            if supplied {
                flag.pointee = .noDataNow
                return nil
            }
            supplied = true
            flag.pointee = .haveData
            return buffer
        }
        if let error { throw error }
        guard status != .error, let data = output.floatChannelData else {
            throw Problem("Microphone conversion failed. Check your input device.")
        }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    // Some device rates leave a partial processing block in AVAudioConverter.
    // Send the end marker only after the tap's final callback has returned.
    func finish() throws -> [Float] {
        guard let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 4096) else {
            throw Problem("Couldn’t allocate the final microphone buffer.")
        }
        var samples: [Float] = []
        while true {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, flag in
                flag.pointee = .endOfStream
                return nil
            }
            if let error { throw error }
            guard status != .error, let data = output.floatChannelData else {
                throw Problem("Couldn’t process the last microphone buffer.")
            }
            samples += UnsafeBufferPointer(start: data[0], count: Int(output.frameLength))
            if status != .haveData || output.frameLength == 0 { return samples }
            output.frameLength = 0
        }
    }
}

final class Microphone {
    private let engine = AVAudioEngine()
    private var installed = false
    private var observer: NSObjectProtocol?
    private let lock = NSLock()
    private var active = false
    private var drain: (() -> Void)?

    func start(samples: @escaping ([Float]) -> Void, failure: @escaping (Error) -> Void) throws {
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        let resampler = try Resampler(format)
        drain = {
            do {
                let tail = try resampler.finish()
                if !tail.isEmpty { samples(tail) }
            } catch { failure(error) }
        }
        active = true
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.active else { return }
            do {
                let data = try resampler.convert(buffer)
                if !data.isEmpty { samples(data) }
            } catch {
                self.active = false
                failure(error)
            }
        }
        installed = true
        engine.prepare()
        try engine.start()
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                          object: engine, queue: .main) { _ in
            failure(Problem("Audio input changed. Restart dictation to use the new device."))
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard installed else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        lock.lock()
        active = false
        lock.unlock()
        drain?()
        drain = nil
        installed = false
    }
    deinit { stop() }
}
