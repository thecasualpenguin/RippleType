import SwiftUI

// Coordinates use the space left after subtracting the panel dimensions.
// A position at either edge stays there after a line-count or screen change.
struct CaptionPlacement: Codable, Equatable {
    let display: UInt32
    let x: CGFloat
    let y: CGFloat

    init(display: UInt32, frame: CGRect, visible: CGRect) {
        self.display = display
        x = min(1, max(0, (frame.minX - visible.minX) / max(1, visible.width - frame.width)))
        y = min(1, max(0, (frame.minY - visible.minY) / max(1, visible.height - frame.height)))
    }

    func frame(size: CGSize, visible: CGRect) -> CGRect {
        let left = visible.minX + max(0, visible.width - size.width) * x
        let bottom = visible.minY + max(0, visible.height - size.height) * y
        return CGRect(origin: CGPoint(x: left.rounded(), y: bottom.rounded()), size: size)
    }

    @MainActor static func number(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

// Track only events delivered to this nonactivating panel. A compact click
// stops/resumes, while dragging the same surface never triggers the button.
@MainActor final class CaptionPanel: NSPanel {
    weak var studio: Studio?
    private var anchor: CGPoint?
    private var origin = CGPoint.zero
    private var dragging = false

    func position() {
        let placement = studio?.captionPlacement
        let match = NSScreen.screens.first { CaptionPlacement.number($0) == placement?.display }
        let pointer = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        guard let screen = match ?? pointer ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let initial = CGPoint(x: area.midX - frame.width / 2, y: area.minY + 32)
        setFrameOrigin(placement?.frame(size: frame.size, visible: area).origin ?? initial)
    }

    override func sendEvent(_ event: NSEvent) {
        guard let studio else { super.sendEvent(event); return }
        switch event.type {
        case .leftMouseDown:
            let controls: CGFloat = studio.typingPaused ? 142 : 62
            if !studio.iconOnly && event.locationInWindow.x >= frame.width - controls {
                super.sendEvent(event)
                return
            }
            anchor = convertPoint(toScreen: event.locationInWindow)
            origin = frame.origin
            dragging = false
        case .leftMouseDragged, .leftMouseUp:
            guard let anchor else { super.sendEvent(event); return }
            let point = convertPoint(toScreen: event.locationInWindow)
            let dx = point.x - anchor.x, dy = point.y - anchor.y
            if hypot(dx, dy) >= 4 { dragging = true }
            if dragging, let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? self.screen {
                let proposed = CGRect(origin: CGPoint(x: origin.x + dx, y: origin.y + dy), size: frame.size)
                let placement = CaptionPlacement(display: CaptionPlacement.number(screen), frame: proposed,
                                                 visible: screen.visibleFrame)
                setFrameOrigin(placement.frame(size: frame.size, visible: screen.visibleFrame).origin)
                if event.type == .leftMouseUp { studio.captionPlacement = placement }
            }
            if event.type == .leftMouseUp {
                self.anchor = nil
                if !dragging && studio.iconOnly {
                    if studio.typingPaused { studio.resumeTyping() } else { studio.stop() }
                }
            }
        default: super.sendEvent(event)
        }
    }
}

// A nonactivating panel keeps the insertion point in the original app.
@MainActor final class Captions {
    private let panel: CaptionPanel
    private var screenObserver: NSObjectProtocol?
    init(_ studio: Studio) {
        let size = CaptionView.size(for: studio)
        panel = CaptionPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.studio = studio
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: CaptionView(studio: studio))
        panel.position()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.panel.position() }
        }
        panel.orderFrontRegardless()
    }

    func hide() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        panel.orderOut(nil)
        panel.contentView = nil
    }
}

struct VoiceWave: View {
    let meter: [CGFloat]
    var color: Color = .mint
    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<9, id: \.self) { i in
                Capsule().fill(color).frame(width: 3, height: 5 + 24 * meter[meter.count - 9 + i])
            }
        }.frame(height: 30).animation(.linear(duration: 0.08), value: meter)
    }
}

// Wrap at the actual available width, including the narrower area beside
// Resume. Draw whole lines from the end so the newest words always fit.
struct CaptionLines: NSViewRepresentable {
    static let lineHeight: CGFloat = 22
    let text: String
    let lines: Int

    func makeNSView(context: Context) -> LineView { LineView() }
    func updateNSView(_ view: LineView, context: Context) {
        if view.text != text || view.lines != lines {
            view.text = text
            view.lines = lines
            view.setAccessibilityLabel(text)
            view.needsDisplay = true
        }
    }

    final class LineView: NSView {
        var text = ""
        var lines = 2
        override var isFlipped: Bool { true }

        static func layout(_ text: String, width: CGFloat, lines: Int) -> (NSTextStorage, NSRange, CGFloat) {
            let style = NSMutableParagraphStyle()
            style.minimumLineHeight = CaptionLines.lineHeight
            style.maximumLineHeight = CaptionLines.lineHeight
            let storage = NSTextStorage(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .medium),
                .foregroundColor: NSColor.white, .paragraphStyle: style
            ])
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
            container.lineFragmentPadding = 0
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            let range = manager.glyphRange(for: container)
            var first = NSMaxRange(range)
            var offset: CGFloat = 0
            for _ in 0..<lines where first > 0 {
                var fragment = NSRange()
                offset = manager.lineFragmentRect(forGlyphAt: first - 1, effectiveRange: &fragment).minY
                first = fragment.location
            }
            return (storage, NSRange(location: first, length: NSMaxRange(range) - first), offset)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard bounds.width > 0, !text.isEmpty else { return }
            let (storage, range, offset) = Self.layout(text, width: bounds.width, lines: lines)
            storage.layoutManagers.first?.drawGlyphs(forGlyphRange: range, at: NSPoint(x: 0, y: -offset))
        }
    }
}

struct CaptionView: View {
    @ObservedObject var studio: Studio
    static func size(for studio: Studio) -> NSSize {
        studio.iconOnly ? NSSize(width: 88, height: 42)
            : NSSize(width: 520, height: 40 + CaptionLines.lineHeight * CGFloat(studio.previewLines))
    }
    var status: String {
        if studio.typingPaused && studio.windowTarget { return "Click the original text box, then Resume." }
        if studio.typingPaused { return "Refocus \(studio.targetName ?? "the original field"), then click Resume." }
        if let notice = studio.notice { return notice }
        let title = studio.destinationLabel
        return "\(title)  ·  \(studio.language.title)  ·  \(studio.hotKey.label) to stop"
    }
    var body: some View {
        if studio.iconOnly {
            Button {
                if studio.typingPaused { studio.resumeTyping() } else { studio.stop() }
            } label: {
                HStack(spacing: 4) {
                    if studio.typingPaused { Image(systemName: "play.fill").foregroundStyle(.orange) }
                    VoiceWave(meter: studio.meter, color: studio.typingPaused ? .orange : .mint)
                }.frame(width: 86, height: 40)
                    .background(Color(white: 0.1).opacity(0.96), in: Capsule())
            }.buttonStyle(.plain).frame(width: 88, height: 42)
                .help(studio.typingPaused ? "Click to resume typing or drag to move" : "Click to stop or drag to move")
        } else { expanded }
    }
    var expanded: some View {
        HStack(spacing: 14) {
            VoiceWave(meter: studio.meter).help("Drag the waveform or text to move the preview")
            VStack(alignment: .leading, spacing: 5) {
                Text(status)
                    .font(.caption.weight(.medium)).lineLimit(1)
                    .foregroundStyle(studio.typingPaused || studio.notice != nil ? Color.orange : .mint)
                CaptionLines(text: studio.caption.isEmpty ? "Speak to start the transcript…" : studio.caption,
                             lines: studio.previewLines)
                    .frame(maxWidth: .infinity)
                    .frame(height: CaptionLines.lineHeight * CGFloat(studio.previewLines))
            }
            if studio.typingPaused {
                Button("Resume") { studio.resumeTyping() }.buttonStyle(.borderedProminent).tint(.orange)
            }
            Button { studio.stop() } label: {
                Image(systemName: "stop.fill").foregroundStyle(.white)
                    .frame(width: 32, height: 32).background(Color.red, in: Circle())
            }.buttonStyle(.plain).help("Stop dictation").disabled(!studio.canToggle)
        }
        .padding(.horizontal, 18).frame(width: 520, height: Self.size(for: studio).height)
        .background(Color(white: 0.10).opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
    }
}
