import SwiftUI

/// Fills its frame with a 3:2 scene but crops toward the upper part instead of the centre,
/// so the mascot's face survives in short banners. `focusY` 0 = top-anchored, 0.5 = centred.
struct FocusedSceneImage: View {
    let name: String
    var aspectRatio: CGFloat = 1.5
    var focusY: CGFloat = 0.3
    /// For cards: a copy of this size is decoded instead of the whole scene. Headers leave it out.
    var size: RemoteImageSize?
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    /// What a card in a row needs. The same card is much wider on an iPad.
    static var cardSize: RemoteImageSize { UIDevice.current.userInterfaceIdiom == .pad ? .card : .tile }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, proxy.size.height * aspectRatio)
            let height = width / aspectRatio
            let overflowX = width - proxy.size.width
            let overflowY = max(0, height - proxy.size.height)

            picture
                .frame(width: width, height: height)
                .offset(x: -overflowX / 2, y: -overflowY * focusY)
        }
        .cropped()
        .overlay { FestiveForeground(name: name) }
    }

    @ViewBuilder private var picture: some View {
        // Without a painted winter version the frost is worked out from the whole scene, which FestiveImage does.
        if let size, !(festiveDecor && FestiveSeason.isSeasonNow) || WinterRecolor.isPainted(name) {
            BundledPicture(name: SeasonalImage.assetName(name, festiveDecor: festiveDecor), size: size)
        } else {
            FestiveImage(name: name)
        }
    }
}

extension View {
    /// The shadow of a card with a moving picture. It is cast by a still shape behind the card: a shadow of the
    /// picture itself would be worked out again on every frame.
    func stillShadow(_ shape: some Shape, color: Color, radius: CGFloat, y: CGFloat) -> some View {
        background {
            shape
                .fill(JourneyVisual.pageBackground)
                .shadow(color: color, radius: radius, y: y)
        }
    }
}

/// Illustrated moment where the mascot acts out what a screen is for (logging in, moving in,
/// learning German…). Rounded card that sits above a screen's title, replacing generic glyphs.
/// Assets are named `story-<name>`.
struct StoryScene: View {
    let name: String
    var height: CGFloat = 200
    var cornerRadius: CGFloat = 28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        // Slow breathing zoom, the same life the home hero has.
        SlowZoom(scale: 1.05, duration: 14, anchor: .init(x: 0.62, y: 0.35), repeats: true, isMoving: !reduceMotion) {
            FocusedSceneImage(name: "story-\(name)")
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .cropped(to: shape)
        .overlay(shape.stroke(JourneyVisual.softBorder, lineWidth: 1))
        .stillShadow(shape, color: JourneyVisual.black.opacity(0.08), radius: 16, y: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
