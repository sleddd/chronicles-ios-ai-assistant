import Foundation
import Testing
@testable import SmithCore

@Suite struct NewsTests {
    let now = ISO8601DateFormatter().date(from: "2026-12-07T01:00:00Z")!

    let feed = Data("""
        <?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel><title><![CDATA[BBC Sport]]></title>
        <item><title><![CDATA[Driver wins the season finale]]></title>
        <description><![CDATA[A <b>great</b> drive under the lights.]]></description>
        <pubDate>Sun, 06 Dec 2026 16:00:00 GMT</pubDate></item>
        <item><title>Team announces new car</title><description>Testing starts in February.</description>
        <pubDate>Sun, 06 Dec 2026 12:00:00 GMT</pubDate></item>
        <item><description>No title, left out</description></item>
        </channel></rss>
        """.utf8)

    @Test func feedsAreReadAsHeadlines() {
        let items = NewsFeeds.parse(feed, source: "BBC")
        #expect(items.count == 2)
        #expect(items[0].title == "Driver wins the season finale" && items[0].summary == "A great drive under the lights.")
        #expect(items[0].published == ISO8601DateFormatter().date(from: "2026-12-06T16:00:00Z"))
        #expect(items[0].source == "BBC")
    }

    @Test func headlinesAreNewestFirstAndNarrowedByWords() {
        let items = NewsFeeds.parse(feed, source: "BBC")
        let all = NewsFeeds.text(items.reversed(), topic: "Formula 1", now: now, query: nil)
        #expect(all.hasPrefix("Formula 1 headlines:\n- Driver wins"))
        #expect(all.contains("(BBC, 9 hr. ago)") || all.contains("(BBC, 9 hours ago)"))
        let won = NewsFeeds.text(items, topic: "Formula 1", now: now, query: "who wins")
        #expect(won.contains("Driver wins") && !won.contains("new car"))
        #expect(NewsFeeds.text(items, topic: "Formula 1", now: now, query: "tennis").contains("No Formula 1 headline mentions"))
    }

    @Test func theToolSaysWhenTheFeedsCantBeReached() async throws {
        let tool = NewsTool(fetch: { _ in [] })
        #expect(try await tool.run(["topic": "top"]).contains("couldn't be reached"))
        #expect(tool.readsUntrustedText && !tool.changesData)
    }

    /// Headlines are other people's words: after reading them, nothing is changed in the same reply.
    @Test func nothingIsChangedAfterReadingTheNews() async throws {
        struct Write: LocalTool {
            var changesData: Bool { true }
            var name: String { "write" }
            var description: String { "write" }
            var inputSchema: JSONValue { ["type": "object"] }
            func run(_ input: JSONValue) async throws -> String { Issue.record("should not run"); return "" }
        }
        let news = NewsTool(fetch: { _ in NewsFeeds.parse(self.feed, source: "BBC") }, now: { self.now })
        let transport = RecordingTransport(replies: [
            SSE.toolCall(id: "t1", name: "news", input: #"{"topic": "formula1"}"#),
            SSE.toolCall(id: "t2", name: "write", input: #"{}"#),
            SSE.textReply("Done."),
        ])
        let turnResult = try await ChatRunner(transport: transport, tools: [news, Write()]).run(
            ClaudeRequest(model: .opus, system: [], messages: [["role": "user", "content": "who won?"]])) { _ in }
        #expect(turnResult.readTheWeb && !turnResult.changedData)
        #expect(turnResult.messages[4]["content"]?.array?.first?["content"]?.string?.hasPrefix("Not done.") == true)
    }
}
