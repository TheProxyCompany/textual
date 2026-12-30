import SwiftUI
import Testing

import Textual

extension StructuredText {
  @MainActor
  struct ManyInlineRunsTests {
    // A paragraph with thousands of styled runs used to overflow the stack
    // while SwiftUI resolved the joined Text.
    @Test func paragraphWithThousandsOfRunsRenders() {
      let markdown = (0..<3000).map { "**b\($0)** `c\($0)`" }.joined(separator: " ")
      let view = StructuredText(markdown: markdown).frame(width: 800)
      let renderer = ImageRenderer(content: view)
      #expect(renderer.cgImage != nil)
    }

    @Test func paragraphWithThousandsOfLinkRunsRenders() {
      let markdown = (0..<2500).map { "[l\($0)](https://example.com/\($0)) **b\($0)**" }.joined(separator: " ")
      let view = StructuredText(markdown: markdown).frame(width: 800)
      let renderer = ImageRenderer(content: view)
      #expect(renderer.cgImage != nil)
    }

    @Test func paragraphWithOverOneThousandInlineBacktickSpansPreservesCodeAndRenders() throws {
      let spanCount = 1200
      let markdown = (0..<spanCount).map { "`span_\($0)`" }.joined(separator: " ")
      #expect(markdown.utf8.count > 10_000)

      let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: markdown)
      let codeRunCount = parsed.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.count
      #expect(codeRunCount == spanCount)
      #expect(!String(parsed.characters).contains("'"))

      let structuredView = StructuredText(markdown: markdown)
        .textual.structuredTextStyle(.gitHub)
        .textual.textSelection(.enabled)
        .frame(width: 800)
      let structuredRenderer = ImageRenderer(content: structuredView)
      #expect(structuredRenderer.cgImage != nil)

      let inlineView = InlineText(markdown: markdown).frame(width: 800)
      let inlineRenderer = ImageRenderer(content: inlineView)
      #expect(inlineRenderer.cgImage != nil)
    }

    @Test func paragraphWithOverOneThousandBacktickSpansInterleavedWithLinksRenders() {
      let spanCount = 1100
      let markdown = (0..<spanCount)
        .map { "`code_\($0)` [ref\($0)](https://example.com/\($0))" }
        .joined(separator: " ")
      #expect(markdown.utf8.count > 10_000)

      let view = StructuredText(markdown: markdown)
        .textual.structuredTextStyle(.gitHub)
        .frame(width: 800)
      let renderer = ImageRenderer(content: view)
      #expect(renderer.cgImage != nil)
    }
  }
}
