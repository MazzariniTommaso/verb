import CoreGraphics
import XCTest
@testable import VerbCore

final class WindowLayoutTests: XCTestCase {
    private let main = WindowLayout.Limits(min: CGSize(width: 720, height: 560), max: CGSize(width: 1600, height: 1200))

    func testTheLimitsStayWithinTheScreen() {
        // A 14-inch MacBook: the largest window is the screen's room, the smallest is unchanged.
        let laptop = WindowLayout.limits(main, room: CGSize(width: 1512, height: 890))
        XCTAssertEqual(laptop.max, CGSize(width: 1512, height: 890))
        XCTAssertEqual(laptop.min, main.min)
        // A large display keeps the largest window as designed.
        XCTAssertEqual(WindowLayout.limits(main, room: CGSize(width: 2560, height: 1400)).max, main.max)
        // A small display with Larger Text: even the smallest window gives way to the screen.
        let tiny = WindowLayout.limits(main, room: CGSize(width: 1024, height: 500))
        XCTAssertEqual(tiny.min, CGSize(width: 720, height: 500))
        XCTAssertEqual(tiny.max, CGSize(width: 1024, height: 500))
    }

    func testASavedSizeIsBroughtWithinTheLimits() {
        XCTAssertEqual(WindowLayout.fit(CGSize(width: 2400, height: 1300), in: main), CGSize(width: 1600, height: 1200))
        XCTAssertEqual(WindowLayout.fit(CGSize(width: 500, height: 300), in: main), CGSize(width: 720, height: 560))
        XCTAssertEqual(WindowLayout.fit(CGSize(width: 1080, height: 780), in: main), CGSize(width: 1080, height: 780))
    }

}

final class PageLayoutTests: XCTestCase {
    /// Verb's own sizes: margins 32, 40, 48 and 56, gutters 16, 24, 24 and 32.
    private let spec = PageLayout.Spec(mediumFrom: 640, largeFrom: 1040, extraLargeFrom: 1360, margins: [32, 40, 48, 56], gutters: [16, 24, 24, 32])

    func testEachSizeHasItsMarginAndGutter() {
        let small = PageLayout(room: 499, spec: spec), medium = PageLayout(room: 859, spec: spec)
        let large = PageLayout(room: 1219, spec: spec), extraLarge = PageLayout(room: 1379, spec: spec)
        XCTAssertEqual([small.size, medium.size, large.size, extraLarge.size], [.small, .medium, .large, .extraLarge])
        XCTAssertEqual([small.margin, medium.margin, large.margin, extraLarge.margin], [32, 40, 48, 56])
        XCTAssertEqual([small.gutter, medium.gutter, large.gutter, extraLarge.gutter], [16, 24, 24, 32])
        XCTAssertFalse(medium.sideBySide)
        XCTAssertTrue(large.sideBySide)
    }

    func testAWiderWindowNeverMakesThePageMuchNarrower() {
        // Point by point from the narrowest room to the widest: a column grows, or loses at most
        // 16 pt where the margins step up.
        var previous = PageLayout(room: 400, spec: spec).column()
        for room in stride(from: CGFloat(401), through: 1600, by: 1) {
            let column = PageLayout(room: room, spec: spec).column()
            XCTAssertGreaterThanOrEqual(column, previous - 16, "at \(room) pt of room")
            previous = column
        }
    }

    func testAColumnStopsAtItsCap() {
        let wide = PageLayout(room: 1379, spec: spec)
        XCTAssertEqual(wide.column(), 1267)
        XCTAssertEqual(wide.column(cap: 880), 880)
        XCTAssertEqual(PageLayout(room: 499, spec: spec).column(cap: 880), 435)
        XCTAssertEqual(PageLayout(room: 20, spec: spec).column(), 0)
    }

    func testAPaneTakesItsShareWithinBounds() {
        XCTAssertEqual(PageLayout.pane(of: 600, share: 0.28, least: 240, most: 320), 240)
        XCTAssertEqual(PageLayout.pane(of: 1000, share: 0.28, least: 240, most: 320), 280)
        XCTAssertEqual(PageLayout.pane(of: 1400, share: 0.28, least: 240, most: 320), 320)
    }

    func testTheIconSidebarCentresTheWindowButtons() {
        // Close, minimise and zoom 9 pt from the left edge, 54 pt across.
        let buttons = WindowButtons(frame: CGRect(x: 9, y: 6, width: 54, height: 16))
        XCTAssertEqual(buttons.railWidth, 72)
        XCTAssertEqual(buttons.railWidth - buttons.frame.maxX, buttons.frame.minX)
        XCTAssertEqual(buttons.center, CGPoint(x: 36, y: 14))
        // Wider buttons, as another macOS draws them, widen the sidebar to match.
        XCTAssertEqual(WindowButtons(frame: CGRect(x: 9, y: 9, width: 60, height: 14)).railWidth, 78)
    }
}

final class OverlayScreenTests: XCTestCase {
    func testTheOverlayStandsOnTheScreenOfTheFieldsWindow() {
        let mac = CGRect(x: 0, y: 0, width: 1512, height: 982), external = CGRect(x: 1512, y: -98, width: 1920, height: 1080)
        let screens = [mac, external]
        XCTAssertEqual(OverlayScreen.index(window: CGRect(x: 1700, y: 100, width: 800, height: 600), pointer: CGPoint(x: 100, y: 100), screens: screens), 1, "the window, not the pointer")
        XCTAssertEqual(OverlayScreen.index(window: CGRect(x: 1300, y: 100, width: 600, height: 500), pointer: CGPoint(x: 1600, y: 100), screens: screens), 1, "mostly on the external display")
        XCTAssertEqual(OverlayScreen.index(window: CGRect(x: 1000, y: 100, width: 600, height: 500), pointer: CGPoint(x: 1600, y: 100), screens: screens), 0, "mostly on the Mac")
        XCTAssertEqual(OverlayScreen.index(window: nil, pointer: CGPoint(x: 1600, y: 100), screens: screens), 1, "no field: the pointer's screen")
        XCTAssertEqual(OverlayScreen.index(window: CGRect(x: 9000, y: 9000, width: 100, height: 100), pointer: CGPoint(x: 10, y: 10), screens: screens), 0, "a window on no screen")
        XCTAssertNil(OverlayScreen.index(window: nil, pointer: CGPoint(x: -5000, y: 0), screens: screens))
        XCTAssertNil(OverlayScreen.index(window: nil, pointer: .zero, screens: []))
    }

    func testTheOverlayFrameStaysInsideTheVisibleScreen() {
        let size = CGSize(width: 440, height: 253)
        let mac = CGRect(x: 0, y: 95, width: 1512, height: 850)
        // Centred, above the Dock by the gap.
        // gap(visible:) is a share of the height: 850 pt of room puts it 59.5 pt up, 95 pt of Dock below.
        let gap = OverlayScreen.gap(visible: mac, screen: CGRect(x: 0, y: 0, width: 1512, height: 982))
        XCTAssertEqual(OverlayScreen.frame(size: size, visible: mac, gap: gap), CGRect(x: 536, y: 95 + gap, width: 440, height: 253))
        // A screen stacked above, left or below another, whose origin is not zero.
        for visible in [CGRect(x: 0, y: 982, width: 1920, height: 1055), CGRect(x: -1920, y: 0, width: 1920, height: 1055), CGRect(x: 100, y: -1080, width: 1920, height: 1040)] {
            let frame = OverlayScreen.frame(size: size, visible: visible, gap: OverlayScreen.gap(visible: visible, screen: visible))
            XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
            XCTAssertEqual(frame.minY, visible.minY + OverlayScreen.gap(visible: visible, screen: visible))
            XCTAssertTrue(visible.insetBy(dx: 8, dy: 8).contains(frame))
        }
        // Too tall for the room: shrunk to fit.
        let short = CGRect(x: 0, y: 0, width: 1000, height: 200)
        let tall = OverlayScreen.frame(size: size, visible: short, gap: 38)
        XCTAssertTrue(short.insetBy(dx: 8, dy: 8).contains(tall))
        XCTAssertEqual(tall.height, 184)
        // Wider than the screen: capped.
        let narrow = CGRect(x: 0, y: 0, width: 300, height: 800)
        let wide = OverlayScreen.frame(size: size, visible: narrow, gap: 38)
        XCTAssertTrue(narrow.insetBy(dx: 8, dy: 8).contains(wide))
        XCTAssertEqual(wide.width, 284)
    }

    // The screens the overlay is made for, as the room they leave: a 13-inch MacBook (menu bar above,
    // Dock below), a 27-inch 2560 × 1440 external display such as the BenQ, and a 5K display as macOS
    // scales it (2560 × 1440 points of a 5120 × 2880 panel, here with a taller menu bar and Dock).
    private let macbook = CGSize(width: 1512, height: 890), benq = CGSize(width: 2560, height: 1415), fiveK = CGSize(width: 2560, height: 1440)

    func testTheOpenOverlayIsAShareOfTheScreenWithinALimit() {
        let mac = OverlayScreen.openSize(visible: macbook)
        XCTAssertEqual(mac.width, 453.6, accuracy: 0.1)
        XCTAssertEqual(mac.height, 267, accuracy: 0.1)
        XCTAssertEqual(OverlayScreen.openSize(visible: benq), CGSize(width: 560, height: 320), "capped on a large screen")
        XCTAssertEqual(OverlayScreen.openSize(visible: fiveK), CGSize(width: 560, height: 320))
        // A small screen still has room for it, and a smaller one than that is the frame's to hold.
        XCTAssertEqual(OverlayScreen.openSize(visible: CGSize(width: 1024, height: 600)), CGSize(width: 340, height: 220))
        XCTAssertEqual(OverlayScreen.openSize(visible: CGSize(width: 1280, height: 720)).width, 384, accuracy: 0.1)
    }

    func testTheGapAboveTheDockGrowsWithTheScreenAndIsKeptWhenTheDockIsHidden() {
        let macScreen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        // With the Dock showing (the visible area starts above the screen's bottom): 7% of the room, from 38 to 80 pt.
        let withDock = CGRect(x: 0, y: 70, width: 1512, height: 890)
        XCTAssertEqual(OverlayScreen.gap(visible: withDock, screen: macScreen), 62.3, accuracy: 0.1, "visibly higher than the old 38")
        XCTAssertEqual(OverlayScreen.gap(visible: CGRect(x: 0, y: 70, width: 800, height: 300), screen: macScreen), 38, "never lower than 38")
        XCTAssertEqual(OverlayScreen.gap(visible: CGRect(x: 0, y: 70, width: 2560, height: 1415), screen: CGRect(x: 0, y: 0, width: 2560, height: 1440)), 80, "never higher than 80")
        // A hidden Dock slides up over the bottom: the visible area reaches the screen's edge, and the overlay keeps clear of it.
        let hidden = CGRect(x: 0, y: 0, width: 1512, height: 949)
        XCTAssertEqual(OverlayScreen.gap(visible: hidden, screen: macScreen), 66.4 + 24, accuracy: 0.1)
        // On a screen not at the origin, the same: it is the edges that count, not the coordinates.
        XCTAssertEqual(OverlayScreen.gap(visible: hidden.offsetBy(dx: 1512, dy: -98), screen: macScreen.offsetBy(dx: 1512, dy: -98)), 90.4, accuracy: 0.1)
    }

    func testANestedShapeIsConcentricWithTheOneAroundIt() {
        XCTAssertEqual(Corner.inner(outer: 20, padding: 12), 7)
        XCTAssertEqual(Corner.inner(outer: 20, padding: 8), 11)
        XCTAssertEqual(Corner.inner(outer: 14, padding: 14), 0, "clamped at zero")
        XCTAssertEqual(Corner.inner(outer: 6, padding: 20), 0)
        XCTAssertEqual(Corner.inner(outer: 18, padding: 0), 17, "the 1 pt that the hairline and the optical gap take")
    }
}
