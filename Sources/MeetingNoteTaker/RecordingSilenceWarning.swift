import AppKit
import SwiftUI

@MainActor
final class RecordingSilenceWarning {
    private var panel: NSPanel?

    func show(keepRecording: @escaping () -> Void) {
        guard panel == nil else { return }
        let content = NSHostingView(rootView: VStack(alignment: .leading, spacing: 10) {
            Label("Recording will stop soon", systemImage: "waveform")
                .font(.headline)
            Text("The meeting will be saved if both audio sources stay quiet.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Keep Recording", action: keepRecording)
        }
        .padding(16)
        .frame(width: 310, alignment: .leading))
        let panel = NSPanel(contentRect: .init(origin: .zero, size: content.fittingSize),
                            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        panel.title = "Recording will stop soon"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.contentView = content
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - panel.frame.width - 16, y: frame.maxY - 16))
        }
        self.panel = panel
        panel.orderFrontRegardless()
    }

    func dismiss() {
        panel?.close()
        panel = nil
    }
}
