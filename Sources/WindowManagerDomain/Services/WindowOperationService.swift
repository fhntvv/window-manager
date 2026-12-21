import Foundation

public final class WindowOperationService: Sendable {
    private let windowAccess: any WindowAccessPort & Sendable
    private let screenInfo: any ScreenInfoPort & Sendable
    private let tilingEngine: TilingEngine
    private let highlight: (any WindowHighlightPort & Sendable)?
    private let padding: CGFloat
    private let logger = DebugLogger(subsystem: "com.windowmanager", category: "WindowOps")

    public init(
        windowAccess: any WindowAccessPort & Sendable,
        screenInfo: any ScreenInfoPort & Sendable,
        tilingEngine: TilingEngine = TilingEngine(),
        padding: CGFloat = 0,
        highlight: (any WindowHighlightPort & Sendable)? = nil
    ) {
        self.windowAccess = windowAccess
        self.screenInfo = screenInfo
        self.tilingEngine = tilingEngine
        self.padding = padding
        self.highlight = highlight
    }

    public func execute(_ action: WindowAction) {
        guard let window = windowAccess.getFocusedWindow() else {
            logger.debug("No focused window — skipping \(action.rawValue)")
            return
        }
        guard !window.isFullscreen else {
            logger.debug("Window is fullscreen — skipping \(action.rawValue)")
            return
        }

        switch action {
        case .showHints:
            return
        case .nextDisplay:
            executeDisplayMove(window: window, direction: 1)
        case .prevDisplay:
            executeDisplayMove(window: window, direction: -1)
        case .retile:
            executeRetile(focused: window)
        default:
            executeSingleScreen(action: action, window: window)
        }
    }

    private func executeSingleScreen(action: WindowAction, window: WindowInfo) {
        guard let screen = screen(of: window) else { return }

        let frame = tilingEngine.computeFrame(
            action: action,
            screen: screen,
            currentWindow: window,
            padding: padding
        )
        let ok = windowAccess.setWindowFrame(window.ref, position: frame.origin, size: frame.size)
        logger.info("\(action.rawValue) → frame(\(frame.origin.x), \(frame.origin.y), \(frame.size.width), \(frame.size.height)) — \(ok ? "ok" : "failed")")
    }

    private func screen(of window: WindowInfo) -> ScreenInfo? {
        let screens = screenInfo.allScreens()
        return screens.first(where: { $0.id == window.screenID })
            ?? screenInfo.screenContaining(point: window.position)
            ?? screens.first
    }

    private func executeRetile(focused: WindowInfo) {
        guard let screen = screen(of: focused) else { return }

        let others = windowAccess.getVisibleWindows().filter {
            $0.ref != focused.ref && $0.screenID == focused.screenID && !$0.isFullscreen
        }

        var placements: [(window: WindowInfo, action: WindowAction)] = [
            (focused, others.isEmpty ? .maximize : .leftHalf)
        ]
        placements += others.map { ($0, .rightHalf) }

        var slots: [CGRect] = []
        var failed = 0
        for placement in placements {
            let frame = tilingEngine.computeFrame(
                action: placement.action,
                screen: screen,
                currentWindow: placement.window,
                padding: padding
            )
            if !windowAccess.setWindowFrame(placement.window.ref, position: frame.origin, size: frame.size) {
                failed += 1
            }
            if !slots.contains(frame) {
                slots.append(frame)
            }
        }
        highlight?.flash(slots)
        logger.info("retile → \(placements.count) windows on screen \(screen.id), \(failed) failed")
    }

    private func executeDisplayMove(window: WindowInfo, direction: Int) {
        let screens = screenInfo.allScreens()
        guard screens.count > 1 else { return }

        guard let currentIndex = screens.firstIndex(where: { $0.id == window.screenID }) else { return }

        let nextIndex = (currentIndex + direction + screens.count) % screens.count
        let targetScreen = screens[nextIndex]

        let targetFrame = tilingEngine.computeFrame(
            action: .maximize,
            screen: targetScreen,
            currentWindow: window,
            padding: padding
        )

        // Triple-write: shrink → move → resize.
        // TODO: with the adapter-level pos→size→pos sequence, this may be
        // reducible to a single setWindowFrame — keep the shrink step as
        // long as cross-display origin clamping is a concern.
        let shrunkSize = CGSize(
            width: min(window.size.width, targetScreen.visibleFrame.size.width),
            height: min(window.size.height, targetScreen.visibleFrame.size.height)
        )
        _ = windowAccess.setWindowFrame(window.ref, position: window.position, size: shrunkSize)
        _ = windowAccess.setWindowFrame(window.ref, position: targetFrame.origin, size: shrunkSize)
        let ok = windowAccess.setWindowFrame(window.ref, position: targetFrame.origin, size: targetFrame.size)
        let actionName = direction > 0 ? "nextDisplay" : "prevDisplay"
        logger.info("\(actionName) → screen \(nextIndex), frame(\(targetFrame.origin.x), \(targetFrame.origin.y), \(targetFrame.size.width), \(targetFrame.size.height)) — \(ok ? "ok" : "failed")")
    }
}
