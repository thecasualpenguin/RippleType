import Foundation

func isHan(_ c: Character) -> Bool {
    c.unicodeScalars.contains { (0x3400...0x9fff).contains($0.value) || (0x20000...0x323af).contains($0.value) }
}

func joiner(after previous: String, before text: String) -> String {
    guard let a = previous.last, let b = text.first,
          !a.isWhitespace, !b.isWhitespace, !b.isPunctuation,
          !isHan(a), !isHan(b), !"，。！？、：；“（".contains(a) else { return "" }
    return " "
}

// External apps receive append-only text. Wait for agreement across consecutive
// decodes and keep the newest word (or two Han characters) open for revisions.
struct StableText {
    private var previous = ""
    private var sent = ""

    mutating func update(_ text: String, final: Bool) throws -> String {
        defer {
            previous = final ? "" : text
            if final { sent = "" }
        }
        var end = text.endIndex
        if !final {
            let common = text.commonPrefix(with: previous)
            end = text.index(text.startIndex, offsetBy: common.count)
            while end > text.startIndex && !text[text.index(before: end)].isLetter &&
                    !text[text.index(before: end)].isNumber {
                end = text.index(before: end)
            }
            guard end > text.startIndex else { return "" }
            if isHan(text[text.index(before: end)]) {
                end = text.index(end, offsetBy: -2, limitedBy: text.startIndex) ?? text.startIndex
            } else {
                while end > text.startIndex && !text[text.index(before: end)].isWhitespace &&
                        !isHan(text[text.index(before: end)]) {
                    end = text.index(before: end)
                }
                while end > text.startIndex && text[text.index(before: end)].isWhitespace {
                    end = text.index(before: end)
                }
            }
        }
        let candidate = String(text[..<end])
        if candidate.hasPrefix(sent) {
            let addition = String(candidate.dropFirst(sent.count))
            sent = candidate
            return addition
        }
        // Punctuation and capitalization commonly change between passes.
        let key = sent.filter { $0.isLetter || $0.isNumber }.lowercased()
        var prefix = ""
        for i in candidate.indices where candidate[i].isLetter || candidate[i].isNumber {
            prefix += candidate[i].lowercased()
            if prefix == key {
                var start = candidate.index(after: i)
                if sent.last?.isPunctuation == true {
                    while start < candidate.endIndex && candidate[start].isPunctuation {
                        start = candidate.index(after: start)
                    }
                }
                let addition = String(candidate[start...])
                sent = candidate
                return addition
            }
            if !key.hasPrefix(prefix) { break }
        }
        if final {
            return Self.remaining(after: sent, in: candidate)
        }
        return ""
    }

    // Never erase text in the other app. If earlier words were revised, align
    // the emitted words to the final prefix and send just the remaining tail.
    static func remaining(after old: String, in new: String) -> String {
        func units(_ value: String) -> [(String, String.Index)] {
            var result: [(String, String.Index)] = []
            var start: String.Index?
            for i in value.indices {
                let c = value[i]
                if !isHan(c) && (c.isLetter || c.isNumber || c == "'" || c == "’") {
                    if start == nil { start = i }
                    continue
                }
                if let s = start { result.append((value[s..<i].lowercased(), i)); start = nil }
                if isHan(c) { result.append((String(c), value.index(after: i))) }
            }
            if let s = start { result.append((value[s...].lowercased(), value.endIndex)) }
            return result
        }
        let a = units(old), b = units(new)
        guard !a.isEmpty, !b.isEmpty else { return "" }
        var row = Array(0...b.count)
        for (i, word) in a.enumerated() {
            var next = [i + 1]
            for (j, other) in b.enumerated() {
                next.append(min(row[j + 1] + 1, next[j] + 1, row[j] + (word.0 == other.0 ? 0 : 1)))
            }
            row = next
        }
        let end = (1...b.count).min {
            (row[$0], abs($0 - a.count)) < (row[$1], abs($1 - a.count))
        }!
        var boundary = b[end - 1].1
        if old.last?.isPunctuation == true {
            while boundary < new.endIndex && new[boundary].isPunctuation { boundary = new.index(after: boundary) }
        }
        return String(new[boundary...])
    }
}

enum Delivery: String, CaseIterable, Identifiable {
    case window = "Window only", live = "Continuous typing", paste = "Paste on stop"
    var id: String { rawValue }
}

struct LiveOutput {
    private var stable = StableText()
    private var previous = ""
    private var inPhrase = false
    private(set) var pending = ""

    mutating func receive(_ text: String, final: Bool) throws {
        let delta = try stable.update(text, final: final)
        if !delta.isEmpty {
            if !inPhrase { pending += joiner(after: previous, before: delta) }
            pending += delta
            inPhrase = true
        }
        if final {
            if !text.isEmpty { previous = text }
            inPhrase = false
        }
    }

    mutating func flush(using send: (String) throws -> Void) throws {
        guard !pending.isEmpty else { return }
        try send(pending)
        pending = ""
    }
}
