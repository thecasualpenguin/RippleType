import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Language: String, CaseIterable, Identifiable {
    case english = "en", chinese = "zh", auto = "auto"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        case .auto: return "Auto"
        }
    }
}

struct Model: Identifiable, Hashable {
    let url: URL
    let multilingual: Bool
    let custom: Bool
    let size: Int
    var id: String { url.path }
    var name: String {
        let stem = url.deletingPathExtension().lastPathComponent
        switch stem {
        case "ggml-large-v3-turbo": return "Large v3 Turbo"
        case "ggml-small.en": return "Small · English"
        case "ggml-small": return "Small · Multilingual"
        default: return stem
        }
    }
    var label: String {
        let bytes = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        return "\(name)  ·  \(bytes)" + (custom ? "  ·  Custom" : "")
    }
    func supports(_ language: Language) -> Bool { language == .english || multilingual }

    init(_ file: URL, custom: Bool) throws {
        let url = file.standardizedFileURL.resolvingSymlinksInPath()
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize, size > 10_000_000 else {
            throw Problem("Select a complete whisper.cpp GGML .bin model.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 48) ?? Data()
        let header = data.withUnsafeBytes { bytes in
            (0..<(bytes.count / 4)).map { bytes.loadUnaligned(fromByteOffset: 4 * $0, as: UInt32.self) }
        }
        guard header.count == 12, header[0] == 0x67676d6c,
              (51864...51866).contains(header[1]), header[2] == 1500,
              [80, 128].contains(header[10]) else {
            throw Problem("Unsupported model. Use a Whisper GGML .bin file, including compatible quantized models.")
        }
        self.url = url
        self.size = size
        multilingual = header[1] > 51864
        self.custom = custom
    }

    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support")
    static let folder = support.appendingPathComponent("RippleType/Models")
    static func discover(customPaths: [String]) -> [Model] {
        var list: [Model] = []
        func add(_ file: URL, custom: Bool) {
            guard file.pathExtension.lowercased() == "bin",
                  let model = try? Model(file, custom: custom),
                  !list.contains(where: { $0.id == model.id }) else { return }
            list.append(model)
        }
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            add(url, custom: false)
        }
        for path in customPaths { add(URL(fileURLWithPath: path), custom: true) }
        return list.sorted { $0.id < $1.id }
    }

    static func preferred(for language: Language, in all: [Model], saved: String?) -> Model? {
        let available = all.filter { $0.supports(language) }
        let file = language == .english ? "ggml-small.en.bin" : "ggml-large-v3-turbo.bin"
        if let saved, let match = available.first(where: { $0.id == saved }) { return match }
        if let saved, URL(fileURLWithPath: saved).deletingLastPathComponent().path == support.appendingPathComponent("superwhisper").path {
            let migrated = folder.appendingPathComponent(URL(fileURLWithPath: saved).lastPathComponent)
            if let match = available.first(where: { $0.id == migrated.path }) { return match }
        }
        return
            available.first { $0.url.lastPathComponent == file } ?? available.first
    }
}
