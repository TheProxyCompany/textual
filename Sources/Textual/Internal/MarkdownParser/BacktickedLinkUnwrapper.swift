import Foundation

/// Unwraps single-backtick inline code spans whose entire content is one Markdown link
/// (`[label](http://...)`, `[label](https://...)`, `[label](mailto:...)`, or `[label](proxy://...)`),
/// leaving fenced/indented code blocks, multi-backtick spans, images, mixed code spans, escaped
/// backticks, and unclosed streaming backticks untouched.
enum BacktickedLinkUnwrapper {
  static func unwrap(_ input: String, inlineOnly: Bool = false) -> String {
    guard input.utf8.contains(UInt8(ascii: "`")),
          input.utf8.contains(UInt8(ascii: "[")),
          input.utf8.contains(UInt8(ascii: ":"))
    else { return input }
    if inlineOnly { return rewriteLines(input, unwrapInlineLine) }

    var activeFence: (marker: Character, length: Int, quoteDepth: Int)?
    var listIndent = 0
    var canStartIndentedCode = true

    return rewriteLines(input) { rawLine in
      let (quotePrefix, quoteDepth, content) = stripBlockQuotes(rawLine)
      if let fence = activeFence {
        if quoteDepth < fence.quoteDepth {
          activeFence = nil
        } else {
          if isClosingFence(content, marker: fence.marker, minLength: fence.length) { activeFence = nil }
          return String(rawLine)
        }
      }
      if content.allSatisfy(isSpaceOrTab) {
        canStartIndentedCode = true
        return String(rawLine)
      }
      let indent = indentWidth(content)
      if let marker = listMarkerWidth(content) { listIndent = indent + marker }
      else if indent == 0 { listIndent = 0 }

      if let fence = openingFence(content, maxIndent: max(3, listIndent + 3)) {
        activeFence = (fence.marker, fence.length, quoteDepth)
        canStartIndentedCode = false
        return String(rawLine)
      }
      if canStartIndentedCode && indent >= (listIndent > 0 ? listIndent + 4 : 4) { return String(rawLine) }
      canStartIndentedCode = false
      return content.utf8.contains(UInt8(ascii: "`"))
        ? quotePrefix + unwrapInlineLine(content) : String(rawLine)
    }
  }

  private static func isSpaceOrTab(_ character: Character) -> Bool { character == " " || character == "\t" }

  private static func rewriteLines(_ input: String, _ transform: (Substring) -> String) -> String {
    var result = ""
    result.reserveCapacity(input.utf8.count)
    var index = input.startIndex
    while index < input.endIndex {
      let lineEnd = input[index...].firstIndex(where: { $0 == "\n" || $0 == "\r" }) ?? input.endIndex
      result.append(transform(input[index..<lineEnd]))
      guard lineEnd < input.endIndex else { break }
      var next = input.index(after: lineEnd)
      if input[lineEnd] == "\r", next < input.endIndex, input[next] == "\n" { next = input.index(after: next) }
      result.append(contentsOf: input[lineEnd..<next])
      index = next
    }
    return result
  }

  private static func unwrapInlineLine(_ line: Substring) -> String {
    var result = ""
    result.reserveCapacity(line.utf8.count)
    var index = line.startIndex
    while index < line.endIndex {
      if line[index] == "\\" {
        let next = line.index(after: index)
        result.append(contentsOf: next < line.endIndex ? line[index...next] : line[index..<next])
        index = next < line.endIndex ? line.index(after: next) : next
        continue
      }
      guard line[index] == "`" else {
        result.append(line[index])
        index = line.index(after: index)
        continue
      }
      let openEnd = line[index...].prefix(while: { $0 == "`" }).endIndex
      let openCount = line.distance(from: index, to: openEnd)
      guard let (closeStart, closeEnd) = matchingBackticks(in: line, from: openEnd, count: openCount) else {
        result.append(contentsOf: line[index..<openEnd])
        index = openEnd
        continue
      }
      let inner = line[openEnd..<closeStart]
      result.append(contentsOf: (openCount == 1 && isSingleLink(inner)) ? inner : line[index..<closeEnd])
      index = closeEnd
    }
    return result
  }

  private static func matchingBackticks(
    in line: Substring, from start: String.Index, count: Int
  ) -> (String.Index, String.Index)? {
    var index = start
    while let tick = line[index...].firstIndex(of: "`") {
      let runEnd = line[tick...].prefix(while: { $0 == "`" }).endIndex
      if line.distance(from: tick, to: runEnd) == count { return (tick, runEnd) }
      index = runEnd
    }
    return nil
  }

  private static func isSingleLink(_ span: Substring) -> Bool {
    guard span.first == "[", span.last == ")" else { return false }
    var index = span.index(after: span.startIndex), bracketDepth = 1, hasLabel = false
    while index < span.endIndex {
      let character = span[index]
      if character == "\\" {
        let next = span.index(after: index)
        guard next < span.endIndex else { return false }
        hasLabel = true
        index = span.index(after: next)
        continue
      }
      if character == "[" { bracketDepth += 1 }
      else if character == "]" { bracketDepth -= 1; if bracketDepth == 0 { break } }
      hasLabel = true
      index = span.index(after: index)
    }
    guard bracketDepth == 0, hasLabel, index < span.endIndex else { return false }
    let openParen = span.index(after: index)
    guard openParen < span.endIndex, span[openParen] == "(" else { return false }
    let destination = span[span.index(after: openParen)..<span.index(before: span.endIndex)]
    guard !destination.isEmpty else { return false }

    let angleWrapped = destination.first == "<" && destination.last == ">"
    let url = angleWrapped ? destination.dropFirst().dropLast() : destination
    if angleWrapped {
      guard !url.contains(where: { $0 == "<" || $0 == ">" || $0.isWhitespace }) else { return false }
    } else {
      var parenDepth = 0
      for character in url {
        if character.isWhitespace { return false }
        if character == "(" { parenDepth += 1 }
        else if character == ")" { parenDepth -= 1; if parenDepth < 0 { return false } }
      }
      guard parenDepth == 0 else { return false }
    }
    let lowercased = url.lowercased()
    return ["https://", "http://", "mailto:", "proxy://"].contains {
      lowercased.hasPrefix($0) && url.count > $0.count
    }
  }

  private static func stripBlockQuotes(_ line: Substring) -> (String, Int, Substring) {
    var index = line.startIndex, depth = 0
    while index < line.endIndex {
      let trimmed = line[index...].dropFirst(line[index...].prefix(3).prefix(while: { $0 == " " }).count)
      guard trimmed.first == ">" else { break }
      depth += 1
      index = trimmed.index(after: trimmed.startIndex)
      if index < line.endIndex, line[index] == " " { index = line.index(after: index) }
    }
    return (String(line[..<index]), depth, line[index...])
  }

  private static func indentWidth(_ line: Substring) -> Int {
    line.prefix(while: isSpaceOrTab).reduce(0) { $1 == "\t" ? $0 + 4 - ($0 % 4) : $0 + 1 }
  }

  private static func listMarkerWidth(_ line: Substring) -> Int? {
    let leading = line.prefix(while: { $0 == " " })
    guard leading.count <= 3 else { return nil }
    let rest = line.dropFirst(leading.count)
    if let first = rest.first, first == "-" || first == "*" || first == "+" {
      let padding = rest.dropFirst().prefix(while: isSpaceOrTab)
      return padding.isEmpty ? nil : 1 + padding.count
    }
    let digits = rest.prefix(while: { $0 >= "0" && $0 <= "9" })
    guard !digits.isEmpty, digits.count <= 9,
          let delimiter = rest.dropFirst(digits.count).first, delimiter == "." || delimiter == ")"
    else { return nil }
    let padding = rest.dropFirst(digits.count + 1).prefix(while: isSpaceOrTab)
    return padding.isEmpty ? nil : digits.count + 1 + padding.count
  }

  private static func openingFence(_ line: Substring, maxIndent: Int) -> (marker: Character, length: Int)? {
    guard indentWidth(line) <= maxIndent else { return nil }
    let body = line.drop(while: isSpaceOrTab)
    guard let marker = body.first, marker == "`" || marker == "~" else { return nil }
    let run = body.prefix(while: { $0 == marker })
    guard run.count >= 3, marker != "`" || !body.dropFirst(run.count).contains("`") else { return nil }
    return (marker, run.count)
  }

  private static func isClosingFence(_ line: Substring, marker: Character, minLength: Int) -> Bool {
    guard indentWidth(line) <= 3 else { return false }
    let body = line.drop(while: isSpaceOrTab)
    let run = body.prefix(while: { $0 == marker })
    return run.count >= minLength && body.dropFirst(run.count).allSatisfy(isSpaceOrTab)
  }
}
