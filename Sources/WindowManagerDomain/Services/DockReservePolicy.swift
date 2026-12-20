import CoreGraphics
import Foundation

public enum DockReservePolicy {

    public static func correct(_ screens: [ScreenInfo], dockWindowFrame: CGRect?) -> [ScreenInfo] {
        guard let dockWindowFrame else { return screens }
        let dockCenter = CGPoint(x: dockWindowFrame.midX, y: dockWindowFrame.midY)
        guard let holder = screens.first(where: { $0.frame.contains(dockCenter) }) else { return screens }
        guard let donor = screens.first(where: { reserve(of: $0) != nil }),
              let reserve = reserve(of: donor),
              donor.id != holder.id
        else { return screens }

        return screens.map { screen in
            if screen.id == donor.id {
                return screen.with(visibleFrame: withoutReserve(screen))
            }
            if screen.id == holder.id {
                return screen.with(visibleFrame: reserve.applied(to: screen.visibleFrame))
            }
            return screen
        }
    }

    private enum Reserve {
        case left(CGFloat)
        case right(CGFloat)
        case bottom(CGFloat)

        func applied(to rect: CGRect) -> CGRect {
            switch self {
            case .left(let t):
                return CGRect(x: rect.minX + t, y: rect.minY, width: rect.width - t, height: rect.height)
            case .right(let t):
                return CGRect(x: rect.minX, y: rect.minY, width: rect.width - t, height: rect.height)
            case .bottom(let t):
                return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - t)
            }
        }
    }

    private static func reserve(of screen: ScreenInfo) -> Reserve? {
        let left = screen.visibleFrame.minX - screen.frame.minX
        let right = screen.frame.maxX - screen.visibleFrame.maxX
        let bottom = screen.frame.maxY - screen.visibleFrame.maxY
        if left > 0 { return .left(left) }
        if right > 0 { return .right(right) }
        if bottom > 0 { return .bottom(bottom) }
        return nil
    }

    private static func withoutReserve(_ screen: ScreenInfo) -> CGRect {
        let top = screen.visibleFrame.minY - screen.frame.minY
        return CGRect(
            x: screen.frame.minX,
            y: screen.frame.minY + top,
            width: screen.frame.width,
            height: screen.frame.height - top
        )
    }
}

private extension ScreenInfo {
    func with(visibleFrame: CGRect) -> ScreenInfo {
        ScreenInfo(id: id, frame: frame, visibleFrame: visibleFrame, isPrimary: isPrimary)
    }
}
