import AppKit
import WindowManagerDomain

public final class WindowHighlightOverlay: WindowHighlightPort, Sendable {

    public init() {}

    public func flash(_ frames: [CGRect]) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                Self.show(frames)
            }
        }
    }

    @MainActor
    private static func show(_ frames: [CGRect]) {
        guard let primaryHeight = NSScreen.screens.first?.frame.height else { return }

        for frame in frames {
            let rect = NSRect(
                x: frame.minX,
                y: primaryHeight - frame.minY - frame.height,
                width: frame.width,
                height: frame.height
            )
            let panel = NSPanel(
                contentRect: rect,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            let border = NSView(frame: NSRect(origin: .zero, size: rect.size))
            border.wantsLayer = true
            border.layer?.borderWidth = 2
            border.layer?.cornerRadius = 10
            border.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.45).cgColor
            panel.contentView = border
            panel.orderFrontRegardless()

            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.6
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    panel.close()
                }
            })
        }
    }
}
