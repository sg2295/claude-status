import AppKit
import SwiftUI

// Shrinks the enclosing window to the height of the view this is a background of,
// keeping the top edge in place. A MenuBarExtra window grows with its content but
// does not shrink with it, which would leave the panel floating below the menu bar
// after services are hidden. The content needs a fixed vertical size, or it reports
// the window's height as its own.
struct WindowHeightFitter: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { FittingView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class FittingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleFit()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            scheduleFit()
        }

        // Deferred: resizing the window inside its own layout pass is not allowed.
        private func scheduleFit() {
            Task { @MainActor [weak self] in self?.fit() }
        }

        private func fit() {
            guard let window, bounds.height > 0, window.frame.height > bounds.height + 1 else { return }
            var frame = window.frame
            frame.origin.y = frame.maxY - bounds.height
            frame.size.height = bounds.height
            window.setFrame(frame, display: true)
        }
    }
}
