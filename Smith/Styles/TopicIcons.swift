import Foundation

/// Chronicles' topic icons (its IconPicker names) as the nearest SF Symbols, for showing a topic's
/// own icon in Smith. A topic with no icon, or one not listed here, shows a book, as in Chronicles.
enum TopicIcons {
    static func symbol(for name: String?) -> String {
        guard let name, let symbol = symbols[name] else { return "book.closed" }
        return symbol
    }

    private static let symbols: [String: String] = [
        "receipt": "doc.plaintext", "wallet": "wallet.bifold", "check": "checkmark", "circle-check": "checkmark.circle", "clipboard-list": "list.clipboard", "calendar-check": "calendar.badge.checkmark",
        "calendar": "calendar", "bullseye": "target", "flag": "flag", "book": "book.closed", "book-open": "book", "pen": "pencil",
        "magnifying-glass": "magnifyingglass", "heart": "heart", "star": "star", "lightbulb": "lightbulb", "bolt": "bolt",
        "quote-left": "quote.opening", "briefcase": "briefcase", "graduation-cap": "graduationcap",
        "code": "chevron.left.forwardslash.chevron.right", "chart-line": "chart.xyaxis.line", "brain": "brain.head.profile",
        "pills": "pills", "flask": "flask", "triangle-exclamation": "exclamationmark.triangle", "dumbbell": "dumbbell",
        "person-running": "figure.run", "bicycle": "bicycle", "person-swimming": "figure.pool.swim", "person-hiking": "figure.hiking",
        "bed": "bed.double", "hands-praying": "hands.and.sparkles", "utensils": "fork.knife", "apple-whole": "apple.logo",
        "mug-saucer": "cup.and.saucer", "wine-glass": "wineglass", "music": "music.note", "guitar": "guitars",
        "headphones": "headphones", "camera": "camera", "paint-brush": "paintbrush", "gamepad": "gamecontroller", "film": "film",
        "media": "play.rectangle", "tv": "tv", "basketball": "basketball", "football": "football", "volleyball": "volleyball",
        "baseball": "baseball", "golf-ball-tee": "figure.golf", "leaf": "leaf", "tree": "tree", "mountain": "mountain.2",
        "sun": "sun.max", "moon": "moon", "cloud": "cloud", "fire": "flame", "water": "drop", "plane": "airplane", "car": "car",
        "home": "house", "users": "person.3", "user-group": "person.2", "baby": "figure.and.child.holdinghands",
        "hand-holding-heart": "hand.raised", "dog": "pawprint", "cat": "pawprint", "money-bill-wave": "banknote",
        "credit-card": "creditcard", "cart-shopping": "cart", "gift": "gift", "trophy": "trophy", "medal": "medal",
        "gem": "diamond", "crown": "crown", "envelope": "envelope", "phone": "phone", "comments": "bubble.left.and.bubble.right",
        "checklist": "checklist", "clock": "clock", "stopwatch": "stopwatch", "alarm": "alarm", "bookmark": "bookmark",
        "tag": "tag", "pin": "pin", "sticky-note": "note.text", "folder": "folder", "inbox": "tray", "feather": "pencil.and.scribble",
        "stories": "books.vertical", "library": "books.vertical", "puzzle": "puzzlepiece", "palette": "paintpalette", "sparkles": "sparkles",
    ]
}
