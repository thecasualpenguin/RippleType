import Foundation

// All offsets are mono 16 kHz samples. Work in 20 ms frames so device buffer
// size and inference speed don't affect where utterances end.
final class Stream {
    private let decode: ([Float]) throws -> String
    private let emit: (String, Bool) -> Void
    private var pending: [Float] = []
    private var preRoll: [Float] = []
    private var audio: [Float] = []
    private var voice = 0
    private var silence = 0
    private var onset = 0
    private var lastPreview = 0
    private var lastUsablePreview = 0
    private var floor: Float = 0.0008
    private var lastText = ""
    private var quietest: (index: Int, energy: Float) = (0, .infinity)
    private var energy: Float = 0
    private let frame = 320

    init(decode: @escaping ([Float]) throws -> String, emit: @escaping (String, Bool) -> Void) {
        self.decode = decode
        self.emit = emit
    }

    func feed(_ samples: [Float], preview: () -> Bool = { true }) throws {
        pending += samples
        var index = 0
        while index + frame <= pending.count {
            try consume(pending[index..<(index + frame)])
            index += frame
        }
        pending.removeFirst(index)
        if audio.count - lastPreview >= 12_800, voice >= 6, silence < 18, preview() {
            lastPreview = audio.count
            let text = try decode(audio)
            // Even an unchanged pass can confirm words for live typing.
            if !text.isEmpty {
                lastUsablePreview = audio.count
                lastText = text
                emit(text, false)
            }
        }
    }

    private func consume(_ block: ArraySlice<Float>) throws {
        let rms = sqrt(block.reduce(Float(0)) { $0 + $1 * $1 } / Float(frame))
        let loud = rms > max(0.0025, floor * (audio.isEmpty ? 3.0 : 1.8))
        if audio.isEmpty {
            if !loud { floor += 0.04 * (min(0.008, rms) - floor) }
            preRoll += block
            if preRoll.count > 12 * frame { preRoll.removeFirst(frame) }
            onset = loud ? onset + 1 : 0
            guard onset == 2 else { return }
            audio = preRoll
            preRoll = []
            voice = onset
            onset = 0
            return
        }
        audio += block
        if loud { voice += 1; silence = 0 } else { silence += 1 }
        // Prefer a breath. During uninterrupted speech cut in a low-energy
        // spot and carry the entire remaining waveform into the next window.
        if silence >= 34 || (audio.count >= 128_000 && silence >= 8) {
            try finalize()
        } else if audio.count >= 160_000 {
            energy = energy * 0.6 + rms * 0.4
            if audio.count >= 164_800 && energy < quietest.energy {
                quietest = (audio.count - frame, energy)
            }
            if audio.count >= 192_000 {
                let carry = Array(audio[quietest.index...])
                audio.removeLast(carry.count)
                try finalize()
                audio = carry
                voice = carry.count / frame
            }
        }
    }

    func finish() throws {
        if !pending.isEmpty {
            pending += Array(repeating: 0, count: frame - pending.count)
            try consume(pending[...])
            pending = []
        }
        try finalize()
    }

    private func finalize() throws {
        if voice >= 5 {
            let unchanged = audio.count == lastUsablePreview && !lastText.isEmpty
            let text = unchanged ? lastText : try decode(audio)
            emit(text.isEmpty ? lastText : text, true)
        }
        audio = []
        voice = 0
        silence = 0
        lastPreview = 0
        lastUsablePreview = 0
        lastText = ""
        quietest = (0, .infinity)
        energy = 0
    }
}

// Only one inference is ever in flight. Merge frames that arrive during it,
// skipping stale previews without dropping audio or queued final utterances.
final class Session {
    private let queue = Decoder.queue
    private let lock = NSLock()
    private var waiting: [Float] = []
    private var scheduled = false
    private var ending = false
    private var overload = false
    private var engine: Engine?
    private var stream: Stream?
    private let done: (Error?) -> Void

    init(done: @escaping (Error?) -> Void) { self.done = done }

    func start(_ model: Model, language: Language, executable: URL,
               ready: @escaping () -> Void, emit: @escaping (String, Bool) -> Void) {
        queue.async {
            do {
                let engine = try Decoder.get(model, language, executable)
                self.engine = engine
                self.stream = Stream(decode: engine.decode, emit: emit)
                ready()
            } catch { self.complete(error) }
        }
    }

    func offer(_ data: [Float], end: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        guard !ending else { return }
        waiting += data
        overload = waiting.count > 16_000 * 30
        ending = overload || end
        if !scheduled {
            scheduled = true
            queue.async { self.drain() }
        }
    }

    private func drain() {
        do {
            while true {
                lock.lock()
                let batch = waiting, end = ending, exceeded = overload
                waiting = []
                if batch.isEmpty && !end {
                    scheduled = false
                    lock.unlock()
                    return
                }
                lock.unlock()
                guard let stream else { return }
                try stream.feed(batch) {
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    return !self.ending && self.waiting.count < 12_800
                }
                if end {
                    try stream.finish()
                    complete(exceeded ? Problem("Transcription fell behind. Choose a smaller model.") : nil)
                    return
                }
            }
        } catch { complete(error) }
    }

    private func complete(_ error: Error?) {
        lock.lock()
        ending = true
        lock.unlock()
        stream = nil
        engine = nil
        if error != nil { Decoder.discard() }
        done(error)
    }
}
