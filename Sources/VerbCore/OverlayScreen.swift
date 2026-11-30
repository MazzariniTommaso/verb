import Foundation

/// Which screen the overlay stands on for a dictation.
public enum OverlayScreen {
    /// The screen the field's window is mostly on; with no window, or one off every screen, the
    /// screen under the pointer. Frames and the pointer are in the same coordinates. Nil when the
    /// pointer is on none either: the caller takes the main screen. It is asked once, as the
    /// dictation begins, and the overlay stays on that screen until it hides.
    public static func index(window: CGRect?, pointer: CGPoint, screens: [CGRect]) -> Int? {
        if let window {
            let overlaps = screens.map { screen -> CGFloat in let common = screen.intersection(window); return common.isNull ? 0 : common.width * common.height }
            if let best = overlaps.max(), best > 0, let index = overlaps.firstIndex(of: best) { return index }
        }
        return screens.firstIndex { $0.contains(pointer) }
    }

    /// How big the opened overlay is on a screen with `visible` room: its width and the height of
    /// the box for an answer, a share of the room (30% each), never below what stays readable (340
    /// by 220 pt) and never above what is comfortable on a large display (560 by 320 pt). A
    /// 13-inch MacBook gets 454 by 267; a 27-inch display, the largest. The closed capsule has
    /// no size to pick: it is as large as its symbols.
    public static func openSize(visible: CGSize) -> CGSize {
        CGSize(width: min(max(visible.width * 0.30, 340), 560), height: min(max(visible.height * 0.30, 220), 320))
    }

    /// How far above the bottom of the visible area the overlay stands: 7% of its height, from 38
    /// to 80 pt, so it sits clear of the Dock on a laptop and not adrift on a large display. When
    /// the visible area reaches the screen's bottom edge the Dock is hidden (or at the side), and
    /// it slides up over that edge: 24 pt more keeps the overlay out of its way.
    public static func gap(visible: CGRect, screen: CGRect) -> CGFloat {
        let base = min(max(visible.height * 0.07, 38), 80)
        return visible.minY <= screen.minY + 1 ? base + 24 : base
    }

    /// The overlay's frame on a screen's visible area: centred, `gap` above its bottom edge, and
    /// never outside it by less than `margin`, whatever the size asked for.
    public static func frame(size: CGSize, visible: CGRect, gap: CGFloat, margin: CGFloat = 8) -> CGRect {
        let room = visible.insetBy(dx: margin, dy: margin)
        let width = min(size.width, room.width), height = min(size.height, room.height)
        let x = min(max((visible.midX - width / 2).rounded(), room.minX), room.maxX - width)
        let y = min(max(visible.minY + gap, room.minY), room.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// Rounded shapes inside rounded shapes.
public enum Corner {
    /// The radius of a shape that sits `padding` inside another of radius `outer`, so that both
    /// curves share a centre. One point less than the difference: the hairline and the optical
    /// gap of a curve drawn with anti-aliasing make an exact match look pinched. Never below zero.
    public static func inner(outer: CGFloat, padding: CGFloat) -> CGFloat { max(0, outer - padding - 1) }
}
