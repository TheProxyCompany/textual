import Foundation
import Testing

@testable import Textual

extension AttributedStringMarkdownParser {
  struct MarkdownStrongNormalizerTests {
    @MainActor
    @Test func tightensLeadingSpaceInsideListStrongSpan() throws {
      let input = """
        - **Valve (Gabe Newell):** Private studio with zero public shareholders.
        - ** Epic Games / Patagonia / Rolex / Bloomberg / Koch / Chick-fil-A / SpaceX:** Private institutions that pay out massive cash distributions.
        """

      let parser = AttributedStringMarkdownParser.markdown()
      let parsed = try parser.attributedString(for: input)

      let plain = String(parsed.characters)
      #expect(!plain.contains("**"))

      let target = "Epic Games / Patagonia / Rolex / Bloomberg / Koch / Chick-fil-A / SpaceX:"
      let range = try #require(parsed.range(of: target))
      #expect(parsed[range].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @MainActor
    @Test func prewarmAndLiveStructuredTextParseProduceIdenticalOutput() throws {
      let input =
        "- ** Epic Games / Patagonia / Rolex / Bloomberg / Koch / Chick-fil-A / SpaceX:** Private institutions..."
      #expect(StructuredText.prewarm(markdown: input))

      let cached = try #require(ParsedMarkupCache.shared.value(forKey: input))
      let direct = try AttributedStringMarkdownParser.markdown().attributedString(for: input)
      #expect(cached == direct)

      let target = "Epic Games / Patagonia / Rolex / Bloomberg / Koch / Chick-fil-A / SpaceX:"
      let range = try #require(cached.range(of: target))
      #expect(cached[range].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @MainActor
    @Test func inlineMarkdownTightensLeadingTrailingAndBothSideSpaces() throws {
      let parser = AttributedStringMarkdownParser.inlineMarkdown()

      for sample in [
        "word ** bold** tail",
        "word **bold ** tail",
        "word ** bold ** tail",
      ] {
        let parsed = try parser.attributedString(for: sample)
        #expect(String(parsed.characters) == "word bold tail")
        let boldRange = try #require(parsed.range(of: "bold"))
        #expect(parsed[boldRange].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
      }
    }

    @MainActor
    @Test func preservesAdjacentStrongSpansWithoutCrossPairing() throws {
      let parser = AttributedStringMarkdownParser.markdown()

      let clean = try parser.attributedString(for: "**a** and **b**")
      #expect(String(clean.characters) == "a and b")
      let cleanA = try #require(clean.range(of: "a"))
      let cleanAnd = try #require(clean.range(of: " and "))
      let cleanB = try #require(clean.range(of: "b", options: .backwards))
      #expect(clean[cleanA].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
      #expect(clean[cleanAnd].inlinePresentationIntent?.contains(.stronglyEmphasized) != true)
      #expect(clean[cleanB].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)

      let mixed = try parser.attributedString(for: "**first** and ** second** and **third **")
      #expect(String(mixed.characters) == "first and second and third")
      for word in ["first", "second", "third"] {
        let r = try #require(mixed.range(of: word))
        #expect(mixed[r].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
      }
      for connector in [" and "] {
        let r = try #require(mixed.range(of: connector))
        #expect(mixed[r].inlinePresentationIntent?.contains(.stronglyEmphasized) != true)
      }
    }

    @MainActor
    @Test func preservesPunctuationFlankingAdjacentToWords() throws {
      let parser = AttributedStringMarkdownParser.inlineMarkdown()

      let quoted = try parser.attributedString(for: #"word** "quoted"**"#)
      let quotedRange = try #require(quoted.range(of: #""quoted""#))
      #expect(quoted[quotedRange].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)

      let colonSuffix = try parser.attributedString(for: "**Label: **value")
      let labelRange = try #require(colonSuffix.range(of: "Label:"))
      #expect(
        colonSuffix[labelRange].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @MainActor
    @Test func doesNotTouchInlineCodeOrFencedOrIndentedCodeBlocks() throws {
      let input = """
        Inline `** not bold **` and `` `** also code **` `` stay literal, while ** real bold** renders.

        ```python
        x = "** not bold in backtick fence **"
        ```

        ~~~markdown
        - ** not bold in tilde fence **
        ~~~

            ** not bold in indented code block **
        """

      let normalized = MarkdownStrongNormalizer.normalize(input)
      #expect(normalized.contains("`** not bold **`"))
      #expect(normalized.contains("`` `** also code **` ``"))
      #expect(normalized.contains("while **real bold** renders."))
      #expect(normalized.contains(#"x = "** not bold in backtick fence **""#))
      #expect(normalized.contains("- ** not bold in tilde fence **"))
      #expect(normalized.contains("    ** not bold in indented code block **"))

      let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: input)
      let realBold = try #require(parsed.range(of: "real bold"))
      #expect(parsed[realBold].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    }

    @MainActor
    @Test func preservesHorizontalRulesUnorderedBulletsAndMathExpressions() throws {
      let input = """
        * * *

        ** **

        - * nested bullet item
        * single-asterisk bullet with ** spaced bold**

        Inline math $a ** b$ and display math $$x ** y$$ plus arithmetic 2 ** 3 ** 4 stay intact.
        Currency prose $20 and ** spaced bold ** for $50 still normalizes bold.
        """

      let normalized = MarkdownStrongNormalizer.normalize(input)
      #expect(normalized.contains("* * *"))
      #expect(normalized.contains("** **"))
      #expect(normalized.contains("- * nested bullet item"))
      #expect(normalized.contains("* single-asterisk bullet with **spaced bold**"))
      #expect(normalized.contains("$a ** b$"))
      #expect(normalized.contains("$$x ** y$$"))
      #expect(normalized.contains("2 ** 3 ** 4"))
      #expect(normalized.contains("$20 and **spaced bold** for $50"))
    }

    @Test func leavesStreamingPartialTokensAndEscapedDelimitersUntouched() {
      let partialOpen = "- ** Epic Games / Patagonia"
      #expect(MarkdownStrongNormalizer.normalize(partialOpen) == partialOpen)

      let partialTrailingStar = "- ** Epic Games *"
      #expect(MarkdownStrongNormalizer.normalize(partialTrailingStar) == partialTrailingStar)

      let escaped = #"\** not bold** and ** escaped \** inside **"#
      let normalizedEscaped = MarkdownStrongNormalizer.normalize(escaped)
      #expect(normalizedEscaped == #"\** not bold** and **escaped \** inside**"#)

      let linkURL = "[link](https://example.com/**a**/**b**) with ** bold**"
      #expect(
        MarkdownStrongNormalizer.normalize(linkURL)
          == "[link](https://example.com/**a**/**b**) with **bold**"
      )
    }
  }
}

extension AttributedStringMarkdownParser.MarkdownStrongNormalizerTests {
  @MainActor
  @Test func handlesMultipleWordAdjacentSpacedStrongSpansAndStreamingSequence() throws {
    let multiWord = #"word1** "one"** and word2** "two"**"#
    let parsedMulti = try AttributedStringMarkdownParser.inlineMarkdown().attributedString(
      for: multiWord
    )
    let oneRange = try #require(parsedMulti.range(of: #""one""#))
    let twoRange = try #require(parsedMulti.range(of: #""two""#))
    let andRange = try #require(parsedMulti.range(of: " and "))
    #expect(parsedMulti[oneRange].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    #expect(parsedMulti[twoRange].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
    #expect(parsedMulti[andRange].inlinePresentationIntent?.contains(.stronglyEmphasized) != true)

    // Streaming token-by-token progression into the exact bug string:
    let chunks = [
      "- ",
      "**",
      " Epic Games / Patagonia / Rolex / Bloomberg / Koch / Chick-fil-A / SpaceX:",
      "*",
      "*",
      " Private institutions that pay out massive cash distributions.",
    ]
    var buffer = ""
    for (idx, chunk) in chunks.enumerated() {
      buffer.append(chunk)
      let parsed = try AttributedStringMarkdownParser.markdown().attributedString(for: buffer)
      if idx == 4 || idx == 5 {
        let boldTarget = "Epic Games / Patagonia / Rolex / Bloomberg / Koch / Chick-fil-A / SpaceX:"
        let range = try #require(parsed.range(of: boldTarget))
        #expect(parsed[range].inlinePresentationIntent?.contains(.stronglyEmphasized) == true)
        #expect(!String(parsed.characters).contains("**"))
      }
    }
  }
}
