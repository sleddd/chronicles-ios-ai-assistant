import Foundation

/// How a new letter is read aloud: paragraph by paragraph, each paragraph's lines
/// appearing on the page as its audio starts.
struct LetterReading {
    struct Paragraph {
        /// What is spoken (a single space for a paragraph with no words, so its turn still comes).
        let said: String
        /// How many of the letter's lines are showing once this paragraph starts.
        let upToLine: Int
    }

    let lineCount: Int
    let paragraphs: [Paragraph]

    init(_ text: String) {
        let lines = text.components(separatedBy: "\n")
        var paragraphs: [Paragraph] = []
        var current: [String] = []
        for (lineIndex, line) in lines.enumerated() {
            current.append(line)
            let endOfParagraph = lineIndex == lines.count - 1 || lines[lineIndex + 1].trimmingCharacters(in: .whitespaces).isEmpty
            guard endOfParagraph else { continue }
            let said = current.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            current = []
            paragraphs.append(Paragraph(said: said.isEmpty ? " " : said, upToLine: lineIndex + 1))
        }
        lineCount = lines.count
        self.paragraphs = paragraphs
    }
}
