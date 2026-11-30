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

    /// The overlay's frame on a screen's visible area: centred, `gap` above its bottom edge, and
    /// never outside it by less than `margin`, whatever the size asked for.
    public static func frame(size: CGSize, visible: CGRect, gap: CGFloat = 38, margin: CGFloat = 8) -> CGRect {
        let room = visible.insetBy(dx: margin, dy: margin)
        let width = min(size.width, room.width), height = min(size.height, room.height)
        let x = min(max((visible.midX - width / 2).rounded(), room.minX), room.maxX - width)
        let y = min(max(visible.minY + gap, room.minY), room.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
