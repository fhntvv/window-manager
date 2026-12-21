import Testing
import Foundation
@testable import WindowManagerDomain

private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: w, height: h))
}

private func screen(_ id: Int, x: CGFloat = 0) -> ScreenInfo {
    ScreenInfo(id: id, frame: rect(x, 0, 1920, 1080), visibleFrame: rect(x, 0, 1920, 1080), isPrimary: id == 0)
}

private func window(_ id: Int, screenID: Int = 0, fullscreen: Bool = false) -> WindowInfo {
    WindowInfo(ref: WindowRef(id: id), position: CGPoint(x: 100, y: 100),
               size: CGSize(width: 800, height: 600), screenID: screenID, isFullscreen: fullscreen)
}

final class FakeWindowHighlight: WindowHighlightPort, @unchecked Sendable {
    var flashed: [[CGRect]] = []

    func flash(_ frames: [CGRect]) {
        flashed.append(frames)
    }
}

@Suite("Retile")
struct RetileTests {

    let access = FakeWindowAccess()
    let screens = FakeScreenInfo()
    let leftHalf = rect(0, 0, 960, 1080)
    let rightHalf = rect(960, 0, 960, 1080)

    init() {
        screens.screens = [screen(0), screen(1, x: 1920)]
        access.focusedWindow = window(1)
    }

    func frames() -> [Int: CGRect] {
        Dictionary(uniqueKeysWithValues: access.setFrameCalls.map {
            ($0.window.id, CGRect(origin: $0.position, size: $0.size))
        })
    }

    @Test func loneWindowFillsTheDisplay() {
        access.visibleWindows = [window(1)]

        WindowOperationService(windowAccess: access, screenInfo: screens).execute(.retile)

        #expect(frames() == [1: rect(0, 0, 1920, 1080)])
    }

    @Test func focusedWindowGoesLeftAndTheOtherGoesRight() {
        access.visibleWindows = [window(1), window(2)]

        WindowOperationService(windowAccess: access, screenInfo: screens).execute(.retile)

        #expect(frames() == [1: leftHalf, 2: rightHalf])
    }

    @Test func allRemainingWindowsPileOnTheRightHalf() {
        access.visibleWindows = [window(2), window(1), window(3)]

        WindowOperationService(windowAccess: access, screenInfo: screens).execute(.retile)

        #expect(frames() == [1: leftHalf, 2: rightHalf, 3: rightHalf])
    }

    @Test func windowsOnAnotherDisplayAreLeftAlone() {
        access.visibleWindows = [window(1), window(2, screenID: 1)]

        WindowOperationService(windowAccess: access, screenInfo: screens).execute(.retile)

        #expect(frames() == [1: rect(0, 0, 1920, 1080)])
    }

    @Test func fullscreenWindowsAreLeftAlone() {
        access.visibleWindows = [window(1), window(2, fullscreen: true)]

        WindowOperationService(windowAccess: access, screenInfo: screens).execute(.retile)

        #expect(frames() == [1: rect(0, 0, 1920, 1080)])
    }

    @Test func retiledSlotsAreFlashedWhenHighlightIsProvided() {
        access.visibleWindows = [window(1), window(2), window(3)]
        let highlight = FakeWindowHighlight()

        WindowOperationService(windowAccess: access, screenInfo: screens, highlight: highlight).execute(.retile)

        #expect(highlight.flashed == [[leftHalf, rightHalf]])
    }

    @Test func otherActionsDoNotFlash() {
        let highlight = FakeWindowHighlight()

        WindowOperationService(windowAccess: access, screenInfo: screens, highlight: highlight).execute(.leftHalf)

        #expect(highlight.flashed.isEmpty)
    }
}
