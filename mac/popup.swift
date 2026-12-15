// pawpress popup — a small Liquid Glass card on the Mac's screen.
//
// `pawpress popup` sends this file to the Mac once, builds it there with swiftc,
// then runs it with a JSON file:
//   {"title": "pawpress", "message": "…", "buttons": ["OK", "Later"], "timeout": 300}
// The button that was clicked is written to result.txt next to the JSON file
// (empty if nobody clicked before the timeout, or Esc was pressed).
// Needs macOS 26 for the glass.

import AppKit
import SwiftUI

struct Payload: Decodable {
    var title: String = "pawpress"
    var message: String = ""
    var buttons: [String] = ["OK"]
    var timeout: Double? = 300

    init(message: String) { self.message = message }

    // Every field is optional. (The synthesized decoder fails on any missing key.)
    enum CodingKeys: String, CodingKey { case title, message, buttons, timeout }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? title
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? message
        buttons = try c.decodeIfPresent([String].self, forKey: .buttons) ?? buttons
        if buttons.isEmpty { buttons = ["OK"] }
        timeout = try c.decodeIfPresent(Double.self, forKey: .timeout) ?? timeout
    }
}

final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class Box: ObservableObject {
    @Published var shown = false
}

struct Card: View {
    let p: Payload
    @ObservedObject var box: Box
    let done: (String) -> Void
    @Environment(\.colorScheme) private var scheme
    // Plain black / white: on glass, .primary gets tinted by whatever is behind the
    // card and can vanish completely over other apps.
    private var ink: Color { scheme == .dark ? .white : .black }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "pawprint.fill").font(.system(size: 12, weight: .semibold))
                Text(p.title).font(.system(size: 12, weight: .semibold)).kerning(0.6)
            }
            .foregroundStyle(ink.opacity(0.5))
            Text(p.message)
                .font(.system(size: 15))
                .lineSpacing(5)
                .multilineTextAlignment(.center)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                ForEach(p.buttons, id: \.self) { b in
                    Button { done(b) } label: {
                        Text(b).font(.system(size: 13, weight: .semibold)).frame(minWidth: 84).padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 24)
        .frame(width: 340)
        .glassEffect(.regular, in: .rect(cornerRadius: 30))
        .scaleEffect(box.shown ? 1 : 0.9)
        .opacity(box.shown ? 1 : 0)
        .padding(40) // room for the shadow
    }
}

@main
struct Main {
    static func main() {
        let args = CommandLine.arguments
        let path = args.count > 1 ? args[1] : ""
        let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
        let p = (try? JSONDecoder().decode(Payload.self, from: data)) ?? Payload(message: "…")
        let result = URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent("result.txt")
        try? FileManager.default.removeItem(at: result)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let box = Box()
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Panels hide while their app isn't frontmost. Started from SSH, we never are.
        panel.hidesOnDeactivate = false

        var finished = false
        func finish(_ choice: String) {
            guard !finished else { return }
            finished = true
            try? choice.write(to: result, atomically: true, encoding: .utf8)
            withAnimation(.easeIn(duration: 0.18)) { box.shown = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { app.terminate(nil) }
        }

        let host = NSHostingView(rootView: Card(p: p, box: box, done: finish))
        host.setFrameSize(host.fittingSize)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            let s = host.fittingSize
            panel.setFrame(NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height - f.height * 0.18, width: s.width, height: s.height), display: true)
        }
        panel.orderFrontRegardless()
        panel.makeKey()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { box.shown = true }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { finish("") } // Esc
            return e
        }
        if let t = p.timeout, t > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { finish("") }
        }
        app.run()
    }
}
