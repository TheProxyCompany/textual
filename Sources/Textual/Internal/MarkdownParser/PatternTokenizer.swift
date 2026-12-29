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
        guard let matched = try pattern.regex.prefixMatch(in: input[currentIndex...]) else {
          continue
        }

        tokens.append(
          .init(
            type: pattern.tokenType,
            content: String(input[currentIndex..<matched.range.upperBound]),
            capturedContent: String(matched.1)
          )
        )

        currentIndex = matched.range.upperBound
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
  struct Pattern: @unchecked Sendable {
    let regex: Regex<(Substring, Substring)>
    let tokenType: TokenType
  }
}

extension PatternTokenizer.Pattern {
  static var emoji: Self {
    .init(regex: /:([a-zA-Z0-9_+-]+):/, tokenType: .emoji)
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
}
