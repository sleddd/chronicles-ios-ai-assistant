import Testing
@testable import SmithCore

@Suite struct ReplyMarkdownTests {
    @Test func plainTextIsOneParagraphKeepingItsLineBreaks() {
        #expect(ReplyMarkdown.blocks("First line\nsecond line") == [.paragraph("First line\nsecond line")])
        #expect(ReplyMarkdown.blocks("One.\n\nTwo.") == [.paragraph("One."), .paragraph("Two.")])
    }

    @Test func bulletsNumbersAndNesting() {
        let reply = "Here:\n- apples\n  - green ones\n* pears\n1. first\n2) second"
        #expect(ReplyMarkdown.blocks(reply) == [
            .paragraph("Here:"),
            .bullet(depth: 0, text: "apples"),
            .bullet(depth: 1, text: "green ones"),
            .bullet(depth: 0, text: "pears"),
            .numbered(depth: 0, number: 1, text: "first"),
            .numbered(depth: 0, number: 2, text: "second"),
        ])
    }

    @Test func aVoiceCueAtTheStartOfALineIsNotABullet() {
        #expect(ReplyMarkdown.blocks("*laughs* That one got me.") == [.paragraph("*laughs* That one got me.")])
        #expect(ReplyMarkdown.blocks("2026 was a year.") == [.paragraph("2026 was a year.")])
    }

    @Test func headingsQuotesDividersAndCode() {
        let reply = "## Plan\n> a quote\n> goes on\n---\n```\nlet x = 1\n```\nAfter"
        #expect(ReplyMarkdown.blocks(reply) == [
            .heading(level: 2, text: "Plan"),
            .quote("a quote\ngoes on"),
            .divider,
            .code("let x = 1"),
            .paragraph("After"),
        ])
        #expect(ReplyMarkdown.blocks("#hashtag") == [.paragraph("#hashtag")])
    }

    @Test func aReplyStillBeingWrittenShowsAnOpenCodeBlock() {
        #expect(ReplyMarkdown.blocks("Look:\n```\nline one") == [.paragraph("Look:"), .code("line one")])
    }
}
