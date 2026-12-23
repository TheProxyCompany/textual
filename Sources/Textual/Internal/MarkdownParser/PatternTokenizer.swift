import Foundation

// MARK: - Overview
//
// `PatternTokenizer` scans source text and splits it into tokens based on a small set of
// patterns.
//
// It’s designed for postprocessing steps that need to rewrite specific constructs (like emoji
// shortcodes) while leaving everything else untouched. Each pattern is applied at the current
// cursor position, keeping the tokenizer simple and predictable.

struct PatternTokenizer: Sendable {
  private let patterns: [Pattern]

  init(patterns: [Pattern]) {
    self.patterns = patterns
  }

  func tokenize(_ input: String) throws -> [Token] {
    guard !patterns.isEmpty else {
      return [.init(type: .text, content: input)]
    }

    var tokens: [Token] = []
    var currentIndex = input.startIndex

    while currentIndex < input.endIndex {
      var matchFound = false

      for pattern in patterns {
        guard let matched = try pattern.match(input, currentIndex) else {
          continue
        }

        tokens.append(
          .init(
            type: pattern.tokenType,
            content: String(input[currentIndex..<matched.endIndex]),
            capturedContent: matched.capturedContent
          )
        )

        currentIndex = matched.endIndex
        matchFound = true
        break
      }

      if !matchFound {
        let nextIndex = input.index(after: currentIndex)
        let content = String(input[currentIndex])

        if let last = tokens.indices.last, tokens[last].type == .text {
          tokens[last].content += content
        } else {
          tokens.append(.init(type: .text, content: content))
        }
        currentIndex = nextIndex
      }
    }

    return tokens
  }
}

extension PatternTokenizer {
  struct MatchResult {
    let endIndex: String.Index
    let capturedContent: String
  }

  struct Pattern: Sendable {
    let tokenType: TokenType
    let match: @Sendable (_ input: String, _ at: String.Index) throws -> MatchResult?

    init(regex: Regex<(Substring, Substring)>, tokenType: TokenType) {
      let sendableRegex = UnsafeSendableRegex(regex: regex)
      self.tokenType = tokenType
      self.match = { input, index in
        guard let prefix = try sendableRegex.regex.prefixMatch(in: input[index...]) else {
          return nil
        }
        return MatchResult(
          endIndex: prefix.range.upperBound,
          capturedContent: String(prefix.1)
        )
      }
    }

    init(
      tokenType: TokenType,
      match: @escaping @Sendable (_ input: String, _ at: String.Index) throws -> MatchResult?
    ) {
      self.tokenType = tokenType
      self.match = match
    }
  }
}

private struct UnsafeSendableRegex: @unchecked Sendable {
  let regex: Regex<(Substring, Substring)>
}

extension PatternTokenizer.Pattern {
  static var emoji: Self {
    .init(regex: /:([a-zA-Z0-9_+-]+):/, tokenType: .emoji)
  }

  static var mathBlock: Self {
    .init(tokenType: .mathBlock) { input, index in
      MarkdownMathPreprocessor.matchBlockToken(in: input, at: index)
    }
  }

  static var mathInline: Self {
    .init(tokenType: .mathInline) { input, index in
      MarkdownMathPreprocessor.matchInlineToken(in: input, at: index)
    }
  }
}

extension PatternTokenizer {
  struct Token: Hashable, Sendable {
    let type: TokenType
    var content: String
    var capturedContent: String?
  }
}

extension PatternTokenizer {
  struct TokenType: Hashable, RawRepresentable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    public init(stringLiteral value: StringLiteralType) {
      self.rawValue = value
    }
  }
}

extension PatternTokenizer.TokenType {
  static let text: Self = "text"
  static let emoji: Self = "emoji"
  static let mathBlock: Self = "mathBlock"
  static let mathInline: Self = "mathInline"
}
