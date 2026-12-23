import Foundation

extension AttributedStringMarkdownParser {
  /// A syntax extension that replaces matched tokens during or after Markdown parsing.
  public struct SyntaxExtension: Sendable {
    let cacheIdentifier: String?
    let patterns: [PatternTokenizer.Pattern]
    let replace:
      @Sendable (
        _ token: PatternTokenizer.Token,
        _ attributes: AttributeContainer
      ) -> AttributedString?

    var isMath: Bool {
      cacheIdentifier == "math"
    }
  }
}

extension AttributedStringMarkdownParser.SyntaxExtension {
  /// Replaces `:shortcode:` sequences using the provided custom emoji definitions.
  public static func emoji(_ emoji: Set<Emoji>) -> Self {
    guard !emoji.isEmpty else {
      return Self(cacheIdentifier: nil, patterns: [], replace: { _, _ in nil })
    }

    let emojiMap = Dictionary(
      uniqueKeysWithValues: emoji.map { emoji in
        (emoji.shortcode, emoji)
      }
    )

    return Self(cacheIdentifier: nil, patterns: [.emoji]) { token, attributes in
      guard let shortcode = token.capturedContent, let emoji = emojiMap[shortcode] else {
        return nil
      }

      return AttributedString(
        shortcode,
        attributes: attributes.emojiURL(emoji.url)
      )
    }
  }

  /// Replaces inline and block math expressions with attachments.
  public static var math: Self {
    .init(cacheIdentifier: "math", patterns: [.mathBlock, .mathInline]) { token, attributes in
      guard let latex = token.capturedContent,
        let attachment = MathAttachment.validated(
          latex: latex,
          style: token.type == .mathBlock ? .block : .inline
        )
      else {
        return nil
      }

      return AttributedString("\u{FFFC}", attributes: attributes.attachment(.init(attachment)))
    }
  }
}
