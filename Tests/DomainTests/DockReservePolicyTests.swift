import Testing
import Foundation
@testable import WindowManagerDomain

@Suite("DockReservePolicy")
struct DockReservePolicyTests {

    let primaryFrame = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let leftFrame = CGRect(x: -2560, y: -95, width: 2560, height: 1440)

    func primary(visible: CGRect) -> ScreenInfo {
        ScreenInfo(id: 1, frame: primaryFrame, visibleFrame: visible, isPrimary: true)
    }

    func left(visible: CGRect) -> ScreenInfo {
        ScreenInfo(id: 2, frame: leftFrame, visibleFrame: visible, isPrimary: false)
    }

    @Test func movesLeftReserveToTheScreenThatHoldsTheDock() {
        let screens = [
            primary(visible: CGRect(x: 61, y: 30, width: 1859, height: 1050)),
            left(visible: leftFrame),
        ]

        let corrected = DockReservePolicy.correct(screens, dockWindowFrame: leftFrame)

        #expect(corrected[0].visibleFrame == CGRect(x: 0, y: 30, width: 1920, height: 1050))
        #expect(corrected[1].visibleFrame == CGRect(x: -2499, y: -95, width: 2499, height: 1440))
    }

    @Test func movesBottomReserveToTheScreenThatHoldsTheDock() {
        let screens = [
            primary(visible: CGRect(x: 0, y: 30, width: 1920, height: 980)),
            left(visible: leftFrame),
        ]

        let corrected = DockReservePolicy.correct(screens, dockWindowFrame: leftFrame)

        #expect(corrected[0].visibleFrame == CGRect(x: 0, y: 30, width: 1920, height: 1050))
        #expect(corrected[1].visibleFrame == CGRect(x: -2560, y: -95, width: 2560, height: 1370))
    }

    @Test func movesRightReserveToTheScreenThatHoldsTheDock() {
        let screens = [
            primary(visible: primaryFrame),
            left(visible: CGRect(x: -2560, y: -95, width: 2499, height: 1440)),
        ]

        let corrected = DockReservePolicy.correct(screens, dockWindowFrame: primaryFrame)

        #expect(corrected[0].visibleFrame == CGRect(x: 0, y: 0, width: 1859, height: 1080))
        #expect(corrected[1].visibleFrame == leftFrame)
    }

    @Test func keepsReportedFramesWhenReserveIsAlreadyOnTheDockScreen() {
        let screens = [
            primary(visible: CGRect(x: 61, y: 30, width: 1859, height: 1050)),
            left(visible: leftFrame),
        ]

        let corrected = DockReservePolicy.correct(screens, dockWindowFrame: primaryFrame)

        #expect(corrected.map(\.visibleFrame) == screens.map(\.visibleFrame))
    }

    @Test func keepsReportedFramesWhenDockLocationIsUnknown() {
        let screens = [
            primary(visible: CGRect(x: 61, y: 30, width: 1859, height: 1050)),
            left(visible: leftFrame),
        ]

        let corrected = DockReservePolicy.correct(screens, dockWindowFrame: nil)

        #expect(corrected.map(\.visibleFrame) == screens.map(\.visibleFrame))
    }

    @Test func keepsReportedFramesWhenNoScreenReservesDockSpace() {
        let screens = [
            primary(visible: CGRect(x: 0, y: 30, width: 1920, height: 1050)),
            left(visible: leftFrame),
        ]

        let corrected = DockReservePolicy.correct(screens, dockWindowFrame: leftFrame)

        #expect(corrected.map(\.visibleFrame) == screens.map(\.visibleFrame))
    }
}
