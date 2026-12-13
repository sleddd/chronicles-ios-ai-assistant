import SwiftUI

/// Wins on Home: today's wins, each ticked, and a line to add another.
struct WinsWidget: View {
    let wins: [(id: String, text: String)]
    let onAdd: (String) async -> String?
    /// Takes a win off the list, by its id.
    var onRemove: ((String) -> Void)? = nil
    /// Starts a fresh wins list; nil when saved, else why not. No button when nil.
    var onNewList: (() async -> String?)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Wins") { symbol("trophy") } trailing: {
                HStack(spacing: 20) {
                    SmithText("\(wins.count) today", .widgetNote).lineLimit(1).fixedSize()
                    if let onNewList { NewListButton(listName: "wins", onStart: onNewList) }
                }
            }
            DividedRows(rowPadding: 14) {
                ForEach(wins, id: \.id) { win in
                    HStack(spacing: 24) {
                        TickCircle(isDone: true).frame(width: 32)
                        SmithText(win.text, .focusTitle).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .removable("Remove \(win.text)", remove: onRemove.map { remove in { remove(win.id) } })
                }
                AddLineField(placeholder: "Add a win", onAdd: onAdd)
            }
            .padding(.top, 4)
        }
    }
}

/// One habit on Home: whether today's done, and the last few days.
struct HabitRowModel: Identifiable, Equatable {
    let id: String
    let name: String
    let isDoneToday: Bool
    /// Oldest first, today last.
    let recentDays: [Bool]
}

/// Habits on Home: each habit with its tick for today and its last four days.
struct HabitsWidget: View {
    let habits: [HabitRowModel]
    var canTick = true
    let onToggle: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Habits") { symbol("repeat") } trailing: {
                SmithText("\(habits.filter(\.isDoneToday).count)/\(habits.count)", .widgetNote).lineLimit(1).fixedSize()
            }
            if habits.isEmpty { SmithText("No habits for today.", .widgetDetail).padding(.top, 18) }
            DividedRows(rowPadding: 12) {
                ForEach(habits) { habit in
                    HStack(spacing: 24) {
                        Button { onToggle(habit.id) } label: { TickCircle(isDone: habit.isDoneToday).frame(width: 32, height: 32).contentShape(Rectangle()) }
                            .buttonStyle(.tap).disabled(!canTick)
                            .accessibilityLabel(habit.isDoneToday ? "\(habit.name), done today" : "\(habit.name), not done today")
                        SmithText(habit.name, .focusTitle).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        DayStrip(days: habit.recentDays)
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}

/// The shopping list on Home: its items to tick off, a line to add one, and (with more than one
/// list) a choice of which list it shows, in its header.
struct ShoppingWidget: View {
    let title: String
    let items: [(id: String, name: String, isGot: Bool)]
    var canTick = true
    var lists: [(id: String, title: String)] = []
    var chosenListID: String? = nil
    var onChooseList: (String) -> Void = { _ in }
    let onToggle: (String) -> Void
    /// Adds an item to the list showing; nil when there's no list to add to.
    var onAdd: ((String) async -> String?)? = nil
    /// Takes an item off the list showing, by its id.
    var onRemove: ((String) -> Void)? = nil
    @State private var showsAll = false
    /// How many show before "N more" (which opens the rest in place).
    private let shown = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: title) { symbol("checklist") } trailing: {
                // Which list it shows, to switch (with more than one), where the count used to be
                if lists.count > 1 { listSwitcher }
            }
            if items.isEmpty, onAdd == nil { SmithText("Nothing on the list.", .widgetDetail).padding(.top, 18) }
            DividedRows(rowPadding: 11) {
                ForEach(showsAll ? Array(items) : Array(items.prefix(shown)), id: \.id) { item in
                    Button { onToggle(item.id) } label: {
                        HStack(spacing: 24) {
                            TickSquare(isDone: item.isGot).frame(width: 32)
                            SmithText(item.name, .focusTitle, color: item.isGot ? Theme.planSecondary : Theme.planText)
                                .strikethrough(item.isGot, color: Theme.planSecondary).lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.tap).disabled(!canTick)
                    .removable("Remove \(item.name)", enabled: canTick, remove: onRemove.map { remove in { remove(item.id) } })
                }
                if items.count > shown {
                    Button { withAnimation(.easeInOut(duration: 0.25)) { showsAll.toggle() } } label: {
                        SmithText(showsAll ? "Show fewer" : "\(items.count - shown) more", .widgetNote, color: Theme.planAccent)
                    }
                    .buttonStyle(.tap)
                }
                if let onAdd { AddLineField(placeholder: "Add an item", onAdd: onAdd) }
            }
            .padding(.top, 4)
        }
    }
}

extension ShoppingWidget {
    /// The list showing, by name, with ⌃⌄: a menu of the active lists, the one showing ticked.
    var listSwitcher: some View {
        Menu {
            ForEach(lists, id: \.id) { list in
                Button { onChooseList(list.id) } label: {
                    if list.id == chosenListID { Label(list.title, systemImage: "checkmark") } else { Text(list.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                SmithText(lists.first { $0.id == chosenListID }?.title ?? "", .widgetNote, color: Theme.planAccent).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.planAccent)
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Choose a shopping list")
    }
}

/// One recent memory on Home.
struct RecentEntryModel: Identifiable, Equatable {
    let id: String
    let label: String
    let text: String
    /// Its topic's icon, shown in the thumbnail when there's no picture.
    let topicIcon: String
    /// Its picture (a JPEG or PNG), when it has one.
    var picture: Data? = nil
}

/// A recent entry's thumbnail: its picture, cropped to a rounded square, or else a dark rounded
/// square with its topic's icon in lavender.
struct EntryThumbnail: View {
    var picture: Data? = nil
    /// The picture as a data URL (as Chronicles keeps an entry's), used when `picture` is nil.
    var pictureDataURL: String? = nil
    let topicIcon: String
    var size: CGFloat = 74
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Group {
            // Decoded at the square's size; a wide photo is cropped, so its longer side gets more
            if let image = decodedPicture {
                Color.clear.overlay { image.resizable().scaledToFill() }.clipShape(shape)
            } else {
                shape.fill(Theme.planCard)
                    .overlay(Image(systemName: topicIcon).font(.system(size: size * 0.36, weight: .light)).foregroundStyle(Theme.planAccent))
            }
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var decodedPicture: Image? {
        let longestSidePixels = size * Self.croppedSideAllowance * displayScale
        if let picture { return DownsampledImage.image(picture, longestSidePixels: longestSidePixels) }
        if let pictureDataURL { return DownsampledImage.image(dataURL: pictureDataURL, longestSidePixels: longestSidePixels) }
        return nil
    }

    /// How much longer than the square a photo's longest side is decoded, so a wide or tall
    /// picture still fills the square sharply once cropped.
    static let croppedSideAllowance: CGFloat = 2
}

/// Recent Entries on Home: the latest things the companion noted, each with its thumbnail, its
/// label and time, and the words; the chevron opens the Journal.
struct RecentEntriesWidget: View {
    let entries: [RecentEntryModel]
    let onOpen: () -> Void
    let onOpenEntry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(title: "Recent Entries") { symbol("doc.text") } trailing: {
                WidgetHeaderNote(text: "Journal", chevron: "chevron.right", action: onOpen)
            }
            DividedRows(rowPadding: 16) {
                ForEach(entries) { entry in
                    Button(action: onOpenEntry) {
                        HStack(alignment: .center, spacing: 16) {
                            EntryThumbnail(picture: entry.picture, topicIcon: entry.topicIcon)
                            VStack(alignment: .leading, spacing: 6) {
                                SmithText(entry.label, .timelineNow)
                                SmithText(entry.text, .focusTitle).lineSpacing(5).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.system(size: 15, weight: .regular)).foregroundStyle(Theme.planText)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.tap)
                }
            }
            .padding(.top, 4)
        }
    }
}

/// A widget header's lavender line icon.
private func symbol(_ name: String) -> some View {
    Image(systemName: name).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.planAccent).accessibilityHidden(true)
}
