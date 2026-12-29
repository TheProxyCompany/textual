import Foundation

extension MarkdownMathPreprocessor {
  struct StrippedLine {
    let prefix: String
    let content: Substring
    let quoteDepth: Int
  }

  static func stripBlockPrefixes(from line: Substring, limit: Int = .max) -> StrippedLine {
    var cursor = line.startIndex
    var quoteDepth = 0

    while quoteDepth < limit, cursor < line.endIndex {
      var spaceScan = cursor
      var spaces = 0
      while spaceScan < line.endIndex, line[spaceScan] == " ", spaces < 3 {
        spaceScan = line.index(after: spaceScan)
        spaces += 1
      }
      if spaceScan < line.endIndex, line[spaceScan] == ">" {
        quoteDepth += 1
        cursor = line.index(after: spaceScan)
        if cursor < line.endIndex, line[cursor] == " " {
          cursor = line.index(after: cursor)
        }
      } else {
        break
      }
    }

    return StrippedLine(
      prefix: String(line[..<cursor]),
      content: line[cursor...],
      quoteDepth: quoteDepth
    )
  }

  static func leadingSpaceCount(in content: Substring) -> Int {
    var count = 0
    for ch in content {
      if ch == " " {
        count += 1
      } else if ch == "\t" {
        count += 4
      } else {
        break
      }
    }
    return count
  }

  static func parseListMarkerWidth(_ content: Substring, maxLeadingSpaces: Int) -> Int? {
    var idx = content.startIndex
    var spaces = 0
    while idx < content.endIndex, content[idx] == " " {
      spaces += 1
      if spaces > maxLeadingSpaces { return nil }
      idx = content.index(after: idx)
    }
    guard idx < content.endIndex else { return nil }

    let first = content[idx]
    if first == "-" || first == "*" || first == "+" {
      let afterMarker = content.index(after: idx)
      if afterMarker < content.endIndex, content[afterMarker] == " " {
        return 2
      }
      return nil
    }

    if first.isASCII && first.isNumber {
      var digitScan = idx
      var digits = 0
      while digitScan < content.endIndex, content[digitScan].isASCII, content[digitScan].isNumber {
        digits += 1
        if digits > 9 { return nil }
        digitScan = content.index(after: digitScan)
      }
      if digitScan < content.endIndex, content[digitScan] == "." || content[digitScan] == ")" {
        let afterPunct = content.index(after: digitScan)
        if afterPunct < content.endIndex, content[afterPunct] == " " {
          return digits + 2
        }
      }
    }

    return nil
  }

  static func blankLinePreservingQuotes(from prefix: String) -> String {
    guard prefix.contains(">") else { return "" }
    return prefix.trimmingCharacters(in: .whitespaces)
  }

  static func isEffectivelyBlank(_ line: String, quoteDepth: Int) -> Bool {
    if quoteDepth == 0 {
      return line.trimmingCharacters(in: .whitespaces).isEmpty
    }
    let stripped = stripBlockPrefixes(from: line[...])
    return stripped.content.trimmingCharacters(in: .whitespaces).isEmpty
  }

  static func parseOpeningFence(
    _ content: Substring,
    maxIndent: Int = 3
  ) -> (char: Character, length: Int, isMath: Bool)? {
    let trimmed = content.drop(while: { $0 == " " })
    guard content.distance(from: content.startIndex, to: trimmed.startIndex) <= maxIndent,
      let first = trimmed.first,
      first == "`" || first == "~"
    else {
      return nil
    }
    let fenceRun = trimmed.prefix(while: { $0 == first })
    guard fenceRun.count >= 3 else { return nil }
    let rest = trimmed.dropFirst(fenceRun.count)
    if first == "`" && rest.contains("`") {
      return nil
    }
    return (first, fenceRun.count, rest.trimmingCharacters(in: .whitespaces).lowercased() == "math")
  }

  static func isClosingFence(_ content: Substring, char: Character, minLength: Int) -> Bool {
    let trimmed = content.drop(while: { $0 == " " })
    let fenceRun = trimmed.prefix(while: { $0 == char })
    guard fenceRun.count >= minLength else { return false }
    return trimmed.dropFirst(fenceRun.count).trimmingCharacters(in: .whitespaces).isEmpty
  }

  static func parseSingleLineStandaloneDisplayMath(_ content: Substring) -> Span? {
    let trimmed = content.trimmingCharacters(in: .whitespaces)
    if trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$"), trimmed.count > 4 {
      let inner = String(trimmed.dropFirst(2).dropLast(2))
      if !containsUnescapedDoubleDollar(in: inner),
        !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return Span(
          style: .block,
          latex: inner.trimmingCharacters(in: .whitespacesAndNewlines),
          rawSource: trimmed
        )
      }
    }
    if trimmed.hasPrefix("\\["), trimmed.hasSuffix("\\]"), trimmed.count > 4 {
      let inner = String(trimmed.dropFirst(2).dropLast(2))
      if !inner.contains("\\]"),
        !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return Span(
          style: .block,
          latex: inner.trimmingCharacters(in: .whitespacesAndNewlines),
          rawSource: trimmed
        )
      }
    }
    return nil
  }

  private static func containsUnescapedDoubleDollar(in text: String) -> Bool {
    var index = text.startIndex
    while index < text.endIndex {
      if text[index] == "\\" {
        let next = text.index(after: index)
        index = next < text.endIndex ? text.index(after: next) : next
        continue
      }
      if text[index] == "$" {
        let next = text.index(after: index)
        if next < text.endIndex && text[next] == "$" {
          return true
        }
      }
      index = text.index(after: index)
    }
    return false
  }

  static func parseMultiLineDisplayBlock(
    lines: [Substring],
    from startLine: Int,
    expectedPrefixKind quoteDepth: Int,
    maxFenceIndent: Int
  ) -> (span: Span, endLine: Int)? {
    let firstStripped = stripBlockPrefixes(from: lines[startLine])
    let trimmedFirst = firstStripped.content.trimmingCharacters(in: .whitespaces)

    let opener: String
    let closer: String
    if trimmedFirst.hasPrefix("$$") {
      opener = "$$"
      closer = "$$"
      if trimmedFirst.count > 4 && trimmedFirst.hasSuffix("$$") {
        return nil
      }
      if trimmedFirst.dropFirst(2).first == "$" {
        return nil
      }
    } else if trimmedFirst.hasPrefix("\\[") {
      opener = "\\["
      closer = "\\]"
      if trimmedFirst.count > 4 && trimmedFirst.hasSuffix("\\]") {
        return nil
      }
    } else {
      return nil
    }

    var collectedLatex: [String] = []
    var rawLines: [String] = [String(firstStripped.content)]
    let firstRemainder = String(trimmedFirst.dropFirst(opener.count))
    if !firstRemainder.isEmpty {
      collectedLatex.append(firstRemainder)
    }

    var scanLine = startLine + 1
    while scanLine < lines.count {
      let stripped = stripBlockPrefixes(from: lines[scanLine], limit: quoteDepth)
      if stripped.quoteDepth < quoteDepth {
        return nil
      }
      let trimmed = stripped.content.trimmingCharacters(in: .whitespaces)
      if parseOpeningFence(stripped.content, maxIndent: maxFenceIndent) != nil {
        return nil
      }
      rawLines.append(String(stripped.content))

      if trimmed.hasSuffix(closer) {
        let beforeCloser = String(trimmed.dropLast(closer.count))
        if !beforeCloser.isEmpty {
          collectedLatex.append(beforeCloser)
        }
        let latex = collectedLatex.joined(separator: "\n")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !latex.isEmpty else { return nil }
        return (
          Span(style: .block, latex: latex, rawSource: rawLines.joined(separator: "\n")),
          scanLine
        )
      }

      collectedLatex.append(String(stripped.content))
      scanLine += 1
    }

    return nil
  }
}
