import SwiftUI

struct HistoryItem: Identifiable, Sendable {
    let url: URL
    let date: Date
    let preview: String
    var id: URL { url }
    var stamp: String { date.formatted(date: .abbreviated, time: .standard) }

    static func scan(_ folder: URL) -> [HistoryItem] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return [] }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return files.compactMap { url -> HistoryItem? in
            guard url.pathExtension == "txt", url.lastPathComponent.hasPrefix("RippleType "),
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink != true, let file = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? file.close() }
            let date = formatter.date(from: String(url.lastPathComponent.dropFirst(11).prefix(19)))
                ?? info.creationDate ?? info.contentModificationDate ?? .distantPast
            let bytes = (try? file.read(upToCount: 640)) ?? Data()
            let preview = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return HistoryItem(url: url, date: date, preview: String(preview.prefix(120)))
        }.sorted { $0.date > $1.date }
    }
}

struct HistorySidebar: View {
    @ObservedObject var studio: Studio
    @State private var entries: [HistoryItem] = []
    @State private var refresh = UUID()
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("History", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Button { refresh = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh saved transcripts")
            }.padding(.horizontal, 8)
            Button { studio.reading = nil } label: {
                Label(studio.recording ? "Listening" : "Current session", systemImage: "waveform")
                    .font(.callout.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(Color.indigo.opacity(studio.reading == nil ? 0.16 : 0.04), in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
            if entries.isEmpty {
                Text("Saved transcripts will appear here.").foregroundStyle(.secondary)
                    .font(.callout).padding(.top, 28)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(entries) { entry in
                            Button { studio.openEntry(entry) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.stamp).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    Text(entry.preview.isEmpty ? "No speech detected" : entry.preview)
                                        .font(.callout).lineLimit(3).lineSpacing(2)
                                        .multilineTextAlignment(.leading)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                    .background(Color.indigo.opacity(studio.reading?.id == entry.id ? 0.15 : 0),
                                                in: RoundedRectangle(cornerRadius: 9))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!studio.idle)
                                .contextMenu {
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                                }
                            Divider().padding(.horizontal, 10)
                        }
                    }
                }
            }
        }.padding(.horizontal, 14).padding(.vertical, 22).frame(width: 238)
        .background(Color.primary.opacity(0.035))
        .task(id: refresh) {
            let folder = studio.saving.folder
            let list = await Task.detached(priority: .utility) { HistoryItem.scan(folder) }.value
            if !Task.isCancelled { entries = list }
        }
        .onChange(of: studio.saving.folder) { _, _ in studio.reading = nil; entries = []; refresh = UUID() }
        .onChange(of: studio.phase) { _, phase in if phase == .idle { refresh = UUID() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if studio.idle { refresh = UUID() }
        }
    }
}
