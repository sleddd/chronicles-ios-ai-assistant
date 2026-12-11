import Foundation

/// The quote of the day on Home: the same list Chronicles' dashboard draws from (its daily quote
/// widget), each with its author. The day picks one; ‹ › step to the ones before and after.
enum DailyThought {
    struct Quote: Equatable {
        let text: String
        let author: String
    }

    static let quotes: [Quote] = [
        Quote(text: "The secret of getting ahead is getting started.", author: "Mark Twain"),
        Quote(text: "It does not matter how slowly you go as long as you do not stop.", author: "Confucius"),
        Quote(text: "You are never too old to set another goal or to dream a new dream.", author: "C.S. Lewis"),
        Quote(text: "Start where you are. Use what you have. Do what you can.", author: "Arthur Ashe"),
        Quote(text: "Believe you can and you’re halfway there.", author: "Theodore Roosevelt"),
        Quote(text: "Act as if what you do makes a difference. It does.", author: "William James"),
        Quote(text: "Success is not final, failure is not fatal: it is the courage to continue that counts.", author: "Winston Churchill"),
        Quote(text: "The only way to do great work is to love what you do.", author: "Steve Jobs"),
        Quote(text: "In the middle of every difficulty lies opportunity.", author: "Albert Einstein"),
        Quote(text: "It always seems impossible until it’s done.", author: "Nelson Mandela"),
        Quote(text: "Don’t watch the clock; do what it does. Keep going.", author: "Sam Levenson"),
        Quote(text: "Keep your face always toward the sunshine, and shadows will fall behind you.", author: "Walt Whitman"),
        Quote(text: "You miss 100% of the shots you don’t take.", author: "Wayne Gretzky"),
        Quote(text: "Whether you think you can or you think you can’t, you’re right.", author: "Henry Ford"),
        Quote(text: "The best time to plant a tree was 20 years ago. The second best time is now.", author: "Chinese Proverb"),
        Quote(text: "An unexamined life is not worth living.", author: "Socrates"),
        Quote(text: "Spread love everywhere you go. Let no one ever come to you without leaving happier.", author: "Mother Teresa"),
        Quote(text: "When you reach the end of your rope, tie a knot in it and hang on.", author: "Franklin D. Roosevelt"),
        Quote(text: "Always remember that you are absolutely unique. Just like everyone else.", author: "Margaret Mead"),
        Quote(text: "Do not go where the path may lead, go instead where there is no path and leave a trail.", author: "Ralph Waldo Emerson"),
        Quote(text: "You will face many defeats in life, but never let yourself be defeated.", author: "Maya Angelou"),
        Quote(text: "The greatest glory in living lies not in never falling, but in rising every time we fall.", author: "Nelson Mandela"),
        Quote(text: "In the end, it’s not the years in your life that count. It’s the life in your years.", author: "Abraham Lincoln"),
        Quote(text: "Life is what happens when you’re busy making other plans.", author: "John Lennon"),
        Quote(text: "Spread your wings and let the fairy in you fly.", author: "Unknown"),
        Quote(text: "You have brains in your head. You have feet in your shoes. You can steer yourself any direction you choose.", author: "Dr. Seuss"),
        Quote(text: "If life were predictable it would cease to be life, and be without flavor.", author: "Eleanor Roosevelt"),
        Quote(text: "If you look at what you have in life, you’ll always have more.", author: "Oprah Winfrey"),
        Quote(text: "If you want to live a happy life, tie it to a goal, not to people or things.", author: "Albert Einstein"),
        Quote(text: "Never let the fear of striking out keep you from playing the game.", author: "Babe Ruth"),
        Quote(text: "Money and success don’t change people; they merely amplify what is already there.", author: "Will Smith"),
        Quote(text: "Your time is limited, so don’t waste it living someone else’s life.", author: "Steve Jobs"),
        Quote(text: "Not how long, but how well you have lived is the main thing.", author: "Seneca"),
        Quote(text: "If life is not a great adventure, it is nothing.", author: "Helen Keller"),
        Quote(text: "Many of life’s failures are people who did not realize how close they were to success when they gave up.", author: "Thomas A. Edison"),
        Quote(text: "You only live once, but if you do it right, once is enough.", author: "Mae West"),
    ]

    /// The quote for a day, stepped `offset` places on (‹ › on Home): chosen by the day of the year.
    static func quote(on date: Date = Date(), offset: Int = 0) -> Quote {
        let dayNumber = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 0
        let place = ((dayNumber + offset) % quotes.count + quotes.count) % quotes.count
        return quotes[place]
    }

    /// The day's quote in words alone.
    static func text(on date: Date = Date()) -> String { quote(on: date).text }
}
