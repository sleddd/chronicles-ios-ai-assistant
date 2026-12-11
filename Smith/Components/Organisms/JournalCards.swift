import SwiftUI
import SmithCore

/// One entry as a card: its picture (or its topic's icon), its name, its day and topic, a line or
/// two of it, its star, and ⋯ (Edit, Delete).
struct JournalEntryCard: View {
    let item: JournalLibrary.Item
    let icon: String
    /// Two lines of it (a wide page), or one (a phone).
    var excerptLines = 2
    let onOpen: () -> Void
    let onFavorite: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            EntryThumbnail(pictureDataURL: item.picture, topicIcon: icon, size: 84)
                .opacity(0.85)
            VStack(alignment: .leading, spacing: 4) {
                // A little faded into the page
                Text(verbatim: item.title.isEmpty ? "Untitled" : item.title)
                    .font(Theme.openSans(18, weightValue: 600)).foregroundStyle(Theme.planText.opacity(0.9)).lineLimit(1)
                Text(verbatim: "\(item.created.formatted(.dateTime.month(.abbreviated).day().year())) · \(item.topicName)")
                    .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary.opacity(0.85))
                if !item.excerpt.isEmpty {
                    Text(verbatim: item.excerpt).font(Theme.openSans(14)).foregroundStyle(Theme.planText.opacity(0.68))
                        .lineLimit(excerptLines).lineSpacing(2).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                Button(action: onFavorite) {
                    Image(systemName: item.isFavorite ? "star.fill" : "star").font(.system(size: 17, weight: .light))
                        .foregroundStyle(item.isFavorite ? Theme.planAccent : Theme.planSecondary)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.tap).accessibilityLabel(item.isFavorite ? "Take the star off" : "Star this entry")
                Menu {
                    Button { onOpen() } label: { Label("Edit", systemImage: "pencil") }
                    Button(role: .destructive) { onDelete() } label: { Label("Delete", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(Theme.planSecondary).frame(width: 32, height: 32)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More for \(item.title)")
            }
        }
        // No card: the entries sit on the page, a line between them (see the list)
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityAction(named: "Open", onOpen)
    }
}

/// One entry as a tile in the grid: its picture across the top, then its name, day and topic.
struct JournalEntryTile: View {
    let item: JournalLibrary.Item
    let icon: String
    let onOpen: () -> Void
    let onFavorite: () -> Void
    @Environment(\.displayScale) private var displayScale
    /// The longest side the tile's picture is decoded at, in points: room for the widest tile,
    /// with a tall photo cropped to it.
    private static let pictureLongestSide: CGFloat = 640

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Color.white.opacity(0.04)
                .frame(maxWidth: .infinity).aspectRatio(1.6, contentMode: .fit)
                .overlay {
                    if let pictureURL = item.picture,
                       let picture = DownsampledImage.image(dataURL: pictureURL, longestSidePixels: Self.pictureLongestSide * displayScale) {
                        Color.clear.overlay { picture.resizable().scaledToFill() }.clipped()
                    } else {
                        Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.planAccent)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button(action: onFavorite) {
                        Image(systemName: item.isFavorite ? "star.fill" : "star").font(.system(size: 15))
                            .foregroundStyle(item.isFavorite ? Theme.planAccent : .white)
                            .frame(width: 32, height: 32).background(.black.opacity(0.3), in: Circle())
                    }
                    .buttonStyle(.tap).padding(8).accessibilityLabel(item.isFavorite ? "Take the star off" : "Star this entry")
                }
                .clipped()
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: item.title.isEmpty ? "Untitled" : item.title)
                    .font(Theme.openSans(16, weightValue: 600)).foregroundStyle(Theme.planText).lineLimit(2, reservesSpace: true)
                Text(verbatim: "\(item.created.formatted(.dateTime.month(.abbreviated).day())) · \(item.topicName)")
                    .font(Theme.openSans(13)).foregroundStyle(Theme.planSecondary).lineLimit(1)
            }
            .padding(14)
        }
        .background(Color.white.opacity(0.035), in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .contentShape(shape)
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Open", onOpen)
    }
}

/// The topics beside the entries (a wide page): each with its icon, its name, how many entries it
/// has, and its entries a tap away; View all opens Topics.
struct JournalTopicsCard: View {
    let topics: [(id: Int, name: String, count: Int, icon: String)]
    let onTopic: (Int) -> Void
    let onViewAll: () -> Void

    var body: some View {
        WidgetPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("Topics", systemImage: "square.3.layers.3d").font(Theme.workSans(22, .light)).foregroundStyle(Theme.planText)
                    Spacer()
                    Button(action: onViewAll) {
                        HStack(spacing: 6) { Text(verbatim: "View all"); Image(systemName: "arrow.right") }
                            .font(Theme.openSans(14, weightValue: 500)).foregroundStyle(Theme.planAccent)
                    }
                    .buttonStyle(.tap)
                }
                .padding(.bottom, 12)
                DividedRows(rowPadding: 9) {
                    ForEach(topics.prefix(8), id: \.id) { topic in
                        Button { onTopic(topic.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: topic.icon).font(.system(size: 17, weight: .light)).foregroundStyle(Theme.planAccent).frame(width: 24)
                                Text(verbatim: topic.name).font(Theme.openSans(15)).foregroundStyle(Theme.planText).lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(verbatim: "\(topic.count)").font(Theme.openSans(14)).foregroundStyle(Theme.planText).frame(minWidth: 26, alignment: .trailing)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.planSecondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.tap)
                        .accessibilityLabel("\(topic.name), \(topic.count) entries")
                    }
                }
            }
        }
    }
}

/// Explore by Topic: their wallpaper behind a line about browsing by topic, and the way there.
struct ExploreTopicsCard: View {
    let onExplore: () -> Void
    @Environment(AppModel.self) private var app

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button(action: onExplore) {
            ZStack(alignment: .bottomLeading) {
                WallpaperHero(wallpaperID: app.store.settings.chroniclesWallpaper,
                              server: app.store.settings.chroniclesServer ?? ChroniclesConnection.defaultServer,
                              ownPhoto: app.chronicles.wallpaperPhoto)
                    .opacity(0.8)
                LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: "Explore by Topic").font(Theme.workSans(22, .light)).foregroundStyle(.white)
                        Text(verbatim: "Browse entries by themes, interests, and ongoing areas of focus.")
                            .font(Theme.openSans(14)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                        .frame(width: 42, height: 42).overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                }
                .padding(20)
            }
            .frame(height: 200)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.tap)
    }
}
