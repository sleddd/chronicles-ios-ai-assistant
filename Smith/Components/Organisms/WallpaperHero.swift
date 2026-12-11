import SwiftUI

/// The picture behind Home's greeting. With a wallpaper chosen in Chronicles (Settings →
/// Theme → Background) it is that photo, shaded so the white greeting reads on any picture
/// and faded into the black page below; without one, or while the photo loads or if it
/// can't, it is the drawn sunrise.
struct WallpaperHero: View {
    /// The wallpaper's id as Chronicles names it, or nil for none.
    var wallpaperID: String?
    /// The Chronicles server the photos are served from.
    var server: String
    /// Their own photo (a JPEG), shown instead when they've made it their background.
    var ownPhoto: Data? = nil
    @Environment(\.displayScale) private var displayScale

    /// The longest side the photo is decoded at, in points: the widest screen Smith fills.
    private static let photoLongestSide: CGFloat = 1366

    private var photoAddress: URL? {
        guard let wallpaperID, let base = URL(string: server), base.scheme == "https" || base.host == "localhost" else { return nil }
        return base.appendingPathComponent("wallpapers").appendingPathComponent("\(wallpaperID).jpg")
    }

    var body: some View {
        ZStack {
            SunriseHero()
            if let ownPhoto, let picture = DownsampledImage.image(ownPhoto, longestSidePixels: Self.photoLongestSide * displayScale) {
                filling(picture)
            } else if let photoAddress {
                AsyncImage(url: photoAddress) { phase in
                    if let photo = phase.image { filling(photo).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.4), value: photoAddress)
            }
        }
        .clipped()
        // Fades into the page below, as the sunrise does
        // Melts into the page below (and whatever glows on it), over most of its height
        .mask(fade)
        .accessibilityHidden(true)
    }

    /// A photo filling the hero's own size, cropped to it: never larger, so it can't run on
    /// behind what comes after it.
    private func filling(_ photo: Image) -> some View {
        Color.clear
            .overlay { photo.resizable().scaledToFill() }
            .clipped()
            .overlay(shade)
    }

    /// Into the page below: the picture thins out smoothly over its whole height (a long eased
    /// curve, steepest near the top and easing to nothing at the bottom), so there's no line.
    private var fade: some View {
        LinearGradient(stops: Self.fadeStops, startPoint: .top, endPoint: .bottom)
    }

    /// Opacity down the picture: (1 − t)², with t running from a tenth of the way down to the
    /// bottom, in twenty steps so the curve has no corners.
    private static let fadeStops: [Gradient.Stop] = (0...20).map { step in
        let location = Double(step) / 20
        let progress = max(0, (location - 0.1) / 0.9)
        let opacity = pow(1 - progress, 2)
        return Gradient.Stop(color: .black.opacity(opacity), location: location)
    }

    /// A shade over the whole photo, deeper at the top where the greeting sits.
    private var shade: some View {
        LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.3), .black.opacity(0.2)], startPoint: .top, endPoint: .bottom)
    }
}
