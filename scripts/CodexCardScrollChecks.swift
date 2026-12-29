import AppKit
import SwiftUI

@main @MainActor struct CodexCardScrollChecks {
    static func main() throws {
        // Exercise native controls in a real hosting view, not just vector artwork.
        // The old Canvas symbol recursively rendered the scroll view and aborted.
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 476, height: 456),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.center()
        panel.contentView = NSHostingView(rootView:
            ScrollView {
                VStack {
                    Text("Pending request")
                    TextField("Reply", text: .constant(""), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    Button("Send") {}
                    ForEach(0..<20) { Text("Reminder \($0)") }
                }.background(CodexScrollAppearance())
            }.frame(width: 380, height: 360)
            .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 20))
            .padding(48))
        panel.orderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        guard let scroll = scrollView(in: panel.contentView!) else { fatalError("Missing native scroll view") }
        assert(scroll.scrollerStyle == .overlay && scroll.autohidesScrollers)
        assert(scroll.verticalScroller?.controlSize == .small)

        let point = panel.convertPoint(toScreen: NSPoint(x: 238, y: 228))
        assert(NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == panel.windowNumber,
               "Visible request content must receive real mouse clicks, not pass through")
        panel.orderOut(nil)
        print("PASS: native card scrolling and pointer hit testing")
    }
}
