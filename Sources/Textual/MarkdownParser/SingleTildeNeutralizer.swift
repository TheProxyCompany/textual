import Foundation

extension AttributedStringMarkdownParser {
  /// Foundation accepts single tildes as strikethrough delimiters. Escape them only in prose.
  public nonisolated static func neutralizeSingleTildes(_ input: String, inlineOnly: Bool = false) -> String {
    guard input.utf8.contains(UInt8(ascii: "~")) else { return input }
    if inlineOnly { return protectingInlineTildes(input[...]) }

    var result = ""
    var proseStart = input.startIndex
    var start = proseStart
    var fence: (marker: Character, count: Int, quotes: Int)?
    var listIndent = 0
    var quoteDepth = 0
    var paragraph = false

    while start < input.endIndex {
      let end = input[start...].firstIndex(where: \.isNewline) ?? input.endIndex
      let next = end == input.endIndex ? end : input.index(after: end)
      var line = input[start..<end]
      var quotes = 0
      while fence.map({ quotes < $0.quotes }) ?? true {
        let trimmed = line.dropFirst(line.prefix(3).prefix(while: { $0 == " " }).count)
        guard trimmed.first == ">" else { break }
        line = trimmed.dropFirst()
        if line.first == " " { line = line.dropFirst() }
        quotes += 1
      }
      if quotes != quoteDepth {
        paragraph = false
        listIndent = 0
        fence = nil
        quoteDepth = quotes
      }
      let spaces = line.prefix(while: { $0 == " " }).count
      let blank = line.allSatisfy(\.isWhitespace)
      if !blank && spaces < listIndent {
        listIndent = 0
        fence = nil
      }
      line = line.dropFirst(min(spaces, listIndent))
      if fence == nil, let indent = listMarkerWidth(line) {
        listIndent += indent
        line = line.dropFirst(indent)
        paragraph = false
      }

      let padding = line.prefix(while: { $0 == " " })
      let body = line[padding.endIndex...]
      let marker = body.first
      let run = body.prefix(while: { $0 == marker })
      var literal = false
      if let open = fence {
        literal = true
        if padding.count < 4, marker == open.marker, run.count >= open.count,
          body[run.endIndex...].allSatisfy(\.isWhitespace)
        {
          fence = nil
        }
      } else if padding.count < 4, let marker, marker == "`" || marker == "~", run.count >= 3,
        marker != "`" || !body[run.endIndex...].contains("`")
      {
        fence = (marker, run.count, quotes)
        literal = true
      } else if !paragraph && (padding.count >= 4 || body.first == "\t") {
        literal = true
      } else if padding.count < 4, body.first == "[", let bracket = body.firstIndex(of: "]"),
        body[body.index(after: bracket)...].hasPrefix(":")
      {
        literal = true
      }

      if literal || blank {
        result += protectingInlineTildes(input[proseStart..<start])
        result += input[start..<next]
        proseStart = next
      }
      paragraph = !literal && !blank
      start = next
    }
    result += protectingInlineTildes(input[proseStart...])
    return result
  }

  private nonisolated static func listMarkerWidth(_ line: Substring) -> Int? {
    let spaces = line.prefix(while: { $0 == " " })
    guard spaces.count <= 3 else { return nil }
    var rest = line[spaces.endIndex...]
    if let first = rest.first, "-*+".contains(first) {
      rest = rest.dropFirst()
    } else {
      let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
      guard (1...9).contains(digits.count) else { return nil }
      rest = rest[digits.endIndex...]
      guard rest.first == "." || rest.first == ")" else { return nil }
      rest = rest.dropFirst()
    }
    let padding = rest.prefix(while: { $0 == " " || $0 == "\t" })
    guard !padding.isEmpty else { return nil }
    return line.distance(from: line.startIndex, to: rest.startIndex) + (padding.count > 4 ? 1 : padding.count)
  }

  private nonisolated static func protectingInlineTildes(_ text: Substring) -> String {
    guard text.utf8.contains(UInt8(ascii: "~")) else { return String(text) }
    // An unmatched opener must not rescan the paragraph for each subsequent tick run.
    var nextTickEnd: [String.Index: String.Index] = [:]
    var previous: [Int: String.Index] = [:]
    var i = text.startIndex
    while let start = text[i...].firstIndex(of: "`") {
      let run = text[start...].prefix(while: { $0 == "`" })
      if let earlier = previous.updateValue(start, forKey: run.count) {
        nextTickEnd[earlier] = run.endIndex
      }
      i = run.endIndex
    }

    var result = ""
    var copied = text.startIndex
    i = copied
    while i < text.endIndex {
      let c = text[i]
      let next = text.index(after: i)
      switch c {
      case "\\":
        i = next < text.endIndex ? text.index(after: next) : next
      case "`":
        i = nextTickEnd[i] ?? text[i...].prefix(while: { $0 == "`" }).endIndex
      case "~":
        let end = text[i...].prefix(while: { $0 == "~" }).endIndex
        if next == end {
          result += text[copied..<i]
          result += "\\"
          copied = i
        }
        i = end
      case "<":
        let tag = text[next...].prefix(while: { !$0.isNewline && $0 != "<" && $0 != ">" })
        if let first = tag.first, first.isLetter || "/!?".contains(first),
          text[tag.endIndex...].first == ">"
        {
          i = text.index(after: tag.endIndex)
        } else { i = next }
      case "]" where text[next...].first == "(":
        i = linkDestinationEnd(text[text.index(after: next)...]) ?? next
      case "h", "H":
        let prefix = text[i...].prefix(8).lowercased()
        if prefix.hasPrefix("https://") || prefix.hasPrefix("http://") {
          var depth = 0
          while i < text.endIndex {
            let char = text[i]
            if char.isWhitespace || char == "<" || char == ">" || (char == ")" && depth == 0) { break }
            if char == "(" { depth += 1 }
            if char == ")" { depth -= 1 }
            i = text.index(after: i)
          }
        } else { i = next }
      default: i = next
      }
    }
    result += text[copied...]
    return result
  }

  private nonisolated static func linkDestinationEnd(_ text: Substring) -> String.Index? {
    var depth = 1
    var quoted: Character?
    var i = text.startIndex
    while i < text.endIndex {
      let c = text[i]
      i = text.index(after: i)
      if c == "\\" {
        if i < text.endIndex { i = text.index(after: i) }
      } else if let close = quoted {
        if c == close { quoted = nil }
      } else if c == "<" {
        quoted = ">"
      } else if c == "\"" || c == "'" {
        quoted = c
      } else if c == "(" {
        depth += 1
      } else if c == ")" {
        depth -= 1
        if depth == 0 { return i }
      } else if c.isNewline { break }
    }
    return nil
  }
}
