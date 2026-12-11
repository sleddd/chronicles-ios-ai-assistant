import SwiftUI
import SmithCore

/// A media item's cover: its picture filling the space, or the type's mark on a dark wash.
struct MediaCoverImage: View {
    let card: JournalLibrary.MediaCard

    var body: some View {
        ZStack {
            if let image = MediaCoverField.image(card.coverDataURL) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Color.white.opacity(0.07), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom)
                Image(systemName: Self.symbol(card.type)).font(.system(size: 34, weight: .ultraLight)).foregroundStyle(Theme.planSecondary)
            }
        }
        .clipped()
    }

    static func symbol(_ type: String) -> String { ["book": "book", "movie": "film", "tv": "tv", "music": "headphones"][type] ?? "book" }
}

/// The rating as the cards show it: an amber star and the number ("4.5").
struct MediaRating: View {
    let rating: Double
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "star.fill").font(.system(size: 14)).foregroundStyle(Theme.amber)
            Text(verbatim: rating.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.1f", rating) : String(rating))
                .font(Theme.openSans(15)).foregroundStyle(Theme.planText)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Rated \(rating) of 5")
    }
}

/// How far through it is: a thin accent line over a faint track.
struct MediaProgressLine: View {
    let progress: Int
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Theme.planAccent).frame(width: geometry.size.width * CGFloat(progress) / 100)
            }
        }
        .frame(height: 4)
        .accessibilityLabel("\(progress)% through")
    }
}

/// One card on the media shelf: the cover on top, how far through it is, then its title,
/// "Film · Sci-Fi" and its rating.
struct MediaCardView: View {
    let card: JournalLibrary.MediaCard
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MediaCoverImage(card: card)
                .frame(maxWidth: .infinity).aspectRatio(1.4, contentMode: .fit)
                .clipped()
            VStack(alignment: .leading, spacing: 6) {
                // The same room on every card, so cards side by side are the same height
                MediaProgressLine(progress: card.progress).padding(.bottom, 8)
                    .opacity(card.progress > 0 && card.shelf != "done" ? 1 : 0)
                    .accessibilityHidden(!(card.progress > 0 && card.shelf != "done"))
                Text(verbatim: card.title.isEmpty ? "Untitled" : card.title)
                    .font(Theme.openSans(18, weightValue: 600)).foregroundStyle(Theme.planText).lineLimit(2, reservesSpace: true)
                Text(verbatim: card.subtitle).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).lineLimit(1)
                MediaRating(rating: card.rating).padding(.top, 4).opacity(card.rating > 0 ? 1 : 0).accessibilityHidden(card.rating == 0)
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.035), in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

/// One media item as a line: a small cover, its title, "Film · Sci-Fi", its rating and progress.
struct MediaRowView: View {
    let card: JournalLibrary.MediaCard

    var body: some View {
        HStack(spacing: 16) {
            MediaCoverImage(card: card)
                .frame(width: card.type == "music" ? 64 : 48, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: card.title.isEmpty ? "Untitled" : card.title)
                    .font(Theme.openSans(17, weightValue: 600)).foregroundStyle(Theme.planText).lineLimit(1)
                Text(verbatim: card.subtitle).font(Theme.openSans(14)).foregroundStyle(Theme.planSecondary).lineLimit(1)
                if card.progress > 0, card.shelf != "done" { MediaProgressLine(progress: card.progress).frame(maxWidth: 160).padding(.top, 3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if card.rating > 0 { MediaRating(rating: card.rating) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
