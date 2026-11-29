import AppKit
import SwiftUI
import VerbCore

/// Whether a view is drawn on the island under the notch, which gives it its black: the
/// overlay's own surface stays off.
private struct OnIslandKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var onIsland: Bool {
        get { self[OnIslandKey.self] }
        set { self[OnIslandKey.self] = newValue }
    }
}

/// The overlay's own surface over other apps, or none on the island.
struct OverlaySurface<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.onIsland) private var onIsland
    func body(content: Content) -> some View {
        if onIsland { content }
        else { content.background(Palette.surfaceOverlay, in: shape).overlay(shape.strokeBorder(Palette.borderStrong.opacity(0.45))) }
    }
}

extension NSScreen {
    /// Where the notch style sits on this screen: under its notch, or from its top edge.
    var island: IslandGeometry {
        IslandGeometry.screen(width: frame.width, left: auxiliaryTopLeftArea?.size, right: auxiliaryTopRightArea?.size,
                              safeTop: safeAreaInsets.top, menuBar: frame.maxY - visibleFrame.maxY)
    }
}

/// Where the notch is from the overlay's left edge, when the overlay is not centred on it: the
/// panel is then placed by the notch, not by its own middle.
struct OverlayAnchorKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = nextValue() }
}

/// The overlay at the top of the screen, as one scene. On a screen with a notch it is a black
/// island: at rest the notch alone, which a click turns into a hands-free dictation; beside the
/// notch only symbols, numbers and keys, what is happening on the left and how much or how on the
/// right; and when there are words to say it opens below, one rectangle with the notch inside it.
/// On a screen without one it is the same scene as a capsule on the overlay's own surface, a few
/// points below the menu bar, and at rest nothing shows.
struct NotchOverlay: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var hover: OverlayHover
    let meter: LevelMeter
    @State private var fresh = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let island = hover.island, t = model.lang
        let scene = OverlayScene.of(model.overlayFacts(hovering: hover.inside, fresh: fresh))
        Group {
            if scene.isOpen { open(scene, island) }
            else if !scene.isEmpty { closed(scene, island) }
            else { rest(island) }
        }
        .fixedSize()
        // Black in both themes under the notch; on the overlay's own surface elsewhere.
        .environment(\.colorScheme, island.hasNotch ? .dark : scheme)
        .environment(\.onIsland, island.hasNotch)
        .preference(key: OverlayAnchorKey.self, value: anchor(scene, island))
        .modifier(MessageFreshness(fresh: $fresh))
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: scene)
        .contentShape(Rectangle())
        // At rest, a click dictates hands-free.
        .onTapGesture { if scene.isEmpty || scene.lead == .mark { model.toggle() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(scene.isEmpty || scene.lead == .mark ? t("Verb is ready. Click to dictate.", "Verb è pronto. Clicca per dettare.") : "Verb, " + model.compactTitle(t))
    }

    /// The notch alone, drawn over it so the pointer finds it. On a screen without one, nothing.
    @ViewBuilder private func rest(_ island: IslandGeometry) -> some View {
        if let notch = island.notch {
            UnevenRoundedRectangle(bottomLeadingRadius: Self.notchRadius, bottomTrailingRadius: Self.notchRadius, style: .continuous).fill(Palette.surfaceNotch)
                .frame(width: notch.width, height: notch.height)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private func leftWidth(_ scene: OverlayScene) -> CGFloat { scene.lead == .editing || scene.behind ? 64 : Sizing.islandWing }
    /// Whether the left symbol fits between the menus of the app in front and the notch.
    private func fits(_ scene: OverlayScene) -> Bool {
        scene.lead != nil && MenuRoom.leftFits(Double(leftWidth(scene)), free: hover.leftRoom.map(Double.init))
    }
    /// Closed with the symbol moved to the right: no wing is drawn on the left, so the panel is
    /// placed by the notch, which is then at its left edge.
    private func anchor(_ scene: OverlayScene, _ island: IslandGeometry) -> CGFloat? {
        guard let notch = island.notch, !scene.isOpen, !scene.isEmpty, scene.lead != nil, !fits(scene) else { return nil }
        return notch.width / 2
    }

    /// Closed: a wing on each side of the notch, as tall as the menu bar. The left one moves to the
    /// right when the menus of the app in front leave no room for it. Without a notch, a capsule.
    @ViewBuilder private func closed(_ scene: OverlayScene, _ island: IslandGeometry) -> some View {
        if let notch = island.notch {
            let fits = fits(scene), band = island.band
            let right = scene.trail != .none || (scene.lead != nil && !fits)
            let centre = UnevenRoundedRectangle(bottomLeadingRadius: fits ? 0 : Self.notchRadius, bottomTrailingRadius: right ? 0 : Self.notchRadius, style: .continuous)
                .fill(Palette.surfaceNotch).frame(width: notch.width, height: max(notch.height, band))
            let rightWing = HStack(spacing: Space.sm) {
                if !fits, scene.lead != nil { SceneLead(scene: scene, meter: meter) }
                TrailContent(trail: scene.trail)
            }
            .padding(.leading, right ? 12 : 0).padding(.trailing, right ? (scene.trail == .none || scene.trail == .time ? 14 : 6) : 0)
            .frame(minWidth: right ? Sizing.islandWing : 0)
            .frame(height: band)
            .background(UnevenRoundedRectangle(bottomTrailingRadius: Radius.lg, style: .continuous).fill(Palette.surfaceNotch))
            if fits {
                IslandRow {
                    Group { if scene.lead != nil { SceneLead(scene: scene, meter: meter).frame(minWidth: leftWidth(scene)) } }
                        .frame(height: band)
                        .background(UnevenRoundedRectangle(bottomLeadingRadius: Radius.lg, style: .continuous).fill(Palette.surfaceNotch))
                    centre
                    rightWing
                }
            } else {
                // Nothing is drawn, or reserved, over the menus.
                HStack(alignment: .top, spacing: 0) { centre; rightWing }
            }
        } else {
            HStack(spacing: Space.sm) {
                if scene.lead != nil { SceneLead(scene: scene, meter: meter) }
                TrailContent(trail: scene.trail)
            }
            .padding(.horizontal, scene.trail == .none ? 0 : 12)
            .frame(minWidth: Self.capsuleHeight + 8, minHeight: Self.capsuleHeight)
            .overlaySurface(Capsule())
        }
    }

    /// Open: one rectangle from the top edge, wider than the notch, over the menu bar while it
    /// lasts; without a notch, a rounded one on the overlay's own surface. Beside the notch the
    /// same symbols as when closed; the words below.
    private func open(_ scene: OverlayScene, _ island: IslandGeometry) -> some View {
        let box = scene.body == .paste || scene.body == .answer
        return VStack(spacing: 0) {
            HStack(spacing: Space.sm) {
                if scene.lead != nil { SceneLead(scene: scene, meter: meter) }
                Spacer(minLength: 0)
                TrailContent(trail: scene.trail)
            }
            .padding(.leading, 20).padding(.trailing, scene.trail == .none || scene.trail == .time ? 20 : 8)
            .frame(height: island.hasNotch ? island.band : Self.capsuleHeight)
            OverlayBody(body_: scene.body)
                .padding(.horizontal, 20).padding(.top, Space.xs).padding(.bottom, Space.base)
                .frame(maxWidth: .infinity, maxHeight: box ? .infinity : nil, alignment: .topLeading)
        }
        .frame(width: Sizing.overlayOpenWidth, height: box ? Sizing.overlayBoxHeight : nil, alignment: .top)
        .modifier(OpenShape(island: island.hasNotch))
    }

    /// The bottom corners of the Mac's notch, drawn the same so nothing shows past them.
    static let notchRadius: CGFloat = 10
    /// The capsule on a screen without a notch, the same height as at the bottom.
    static let capsuleHeight: CGFloat = 36
}

/// The open overlay's shape: black from the top edge under the notch, or a rounded card of its own.
private struct OpenShape: ViewModifier {
    let island: Bool
    func body(content: Content) -> some View {
        if island { content.background(UnevenRoundedRectangle(bottomLeadingRadius: Radius.xl, bottomTrailingRadius: Radius.xl, style: .continuous).fill(Palette.surfaceNotch)) }
        else { content.overlaySurface(RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)) }
    }
}

/// The wings and the notch between them: the notch stays in the middle whatever each wing
/// holds, so the island never slides sideways as it changes.
struct IslandRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let side = max(sizes[0].width, sizes[2].width)
        return CGSize(width: side * 2 + sizes[1].width, height: sizes.map(\.height).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let side = max(sizes[0].width, sizes[2].width)
        subviews[0].place(at: CGPoint(x: bounds.minX + side - sizes[0].width, y: bounds.minY), proposal: ProposedViewSize(sizes[0]))
        subviews[1].place(at: CGPoint(x: bounds.minX + side, y: bounds.minY), proposal: ProposedViewSize(sizes[1]))
        subviews[2].place(at: CGPoint(x: bounds.minX + side + sizes[1].width, y: bounds.minY), proposal: ProposedViewSize(sizes[2]))
    }
}
