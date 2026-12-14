import Foundation

extension AttributedStringMarkdownParser {
  private enum Container {
    case quote
    case list(Int)
  }

  /// Foundation accepts single tildes as strikethrough delimiters. Escape them only in prose.
  public nonisolated static func neutralizeSingleTildes(
    _ input: String,
    inlineOnly: Bool = false
  ) -> String {
    guard input.utf8.contains(UInt8(ascii: "~")) else { return input }
    if inlineOnly { return protectingInlineTildes(input[...]) }

    var result = ""
    var proseStart = input.startIndex
    var start = proseStart
    var fence: (marker: Character, count: Int, depth: Int)?
    var containers: [Container] = []
    var paragraph = false

    while start < input.endIndex {
      let end = input[start...].firstIndex(where: \.isNewline) ?? input.endIndex
      let next = end == input.endIndex ? end : input.index(after: end)
      var line = input[start..<end]

      var matched = 0
      var blankInList = false
      let limit = fence?.depth ?? containers.count
      for container in containers.prefix(limit) {
        switch container {
        case .quote:
          let spaces = line.prefix(3).prefix(while: { $0 == " " }).count
          let trimmed = line.dropFirst(spaces)
          guard trimmed.first == ">" else { break }
          line = trimmed.dropFirst()
          if line.first == " " { line = line.dropFirst() }
          matched += 1
          continue
        case .list(let indent):
          if line.allSatisfy(\.isWhitespace) {
            blankInList = true
            break
          }
          let spaces = line.prefix(while: { $0 == " " }).count
          guard spaces >= indent else { break }
          line = line.dropFirst(indent)
          matched += 1
          continue
        }
        break
      }

      if blankInList {
        if let quoteIndex = containers[matched...].firstIndex(where: {
          if case .quote = $0 { return true }
          return false
        }) {
          containers.removeSubrange(quoteIndex...)
        }
      } else if matched < containers.count {
        containers.removeSubrange(matched...)
      }
      if let open = fence, containers.count < open.depth {
        fence = nil
      }

      var blockBoundary = false
      while fence == nil {
        let spaces = line.prefix(3).prefix(while: { $0 == " " }).count
        let trimmed = line.dropFirst(spaces)
        if trimmed.first == ">" {
          line = trimmed.dropFirst()
          if line.first == " " { line = line.dropFirst() }
          containers.append(.quote)
          blockBoundary = true
          continue
        }
        if let indent = listMarkerWidth(line) {
          line = line.dropFirst(indent)
          containers.append(.list(indent))
          blockBoundary = true
          continue
        }
        break
      }
      if blockBoundary { paragraph = false }

      let blank = line.allSatisfy(\.isWhitespace)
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
        fence = (marker, run.count, containers.count)
        literal = true
      } else if !paragraph && !blank && (padding.count >= 4 || body.first == "\t") {
        literal = true
      } else if !paragraph && padding.count < 4 && isReferenceLinkDefinition(body) {
        literal = true
      }

      let isHeading: Bool
      if !literal && !blank && padding.count < 4 && body.first == "#" {
        let hashes = body.prefix(while: { $0 == "#" })
        let after = body[hashes.endIndex...]
        isHeading = (1...6).contains(hashes.count)
          && (after.isEmpty || after.first == " " || after.first == "\t")
      } else {
        isHeading = false
      }

      if literal || blank {
        result += protectingInlineTildes(input[proseStart..<start])
        result += input[start..<next]
        proseStart = next
      } else if isHeading {
        result += protectingInlineTildes(input[proseStart..<start])
        result += protectingInlineTildes(input[start..<next])
        proseStart = next
      } else if blockBoundary {
        result += protectingInlineTildes(input[proseStart..<start])
        proseStart = start
      }
      paragraph = !literal && !blank && !isHeading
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
    return line.distance(from: line.startIndex, to: rest.startIndex)
      + (padding.count > 4 ? 1 : padding.count)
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
        i = tagOrAutolinkEnd(text[next...]) ?? next
      case "]" where text[next...].first == "(":
        i = linkDestinationEnd(text[text.index(after: next)...]) ?? next
      case "h", "H":
        let prefix = text[i...].prefix(8).lowercased()
        if prefix.hasPrefix("https://") || prefix.hasPrefix("http://") {
          var depth = 0
          while i < text.endIndex {
            let char = text[i]
            if char.isWhitespace || char == "<" || char == ">" || (char == ")" && depth == 0) {
              break
            }
            if char == "(" { depth += 1 }
            if char == ")" { depth -= 1 }
            i = text.index(after: i)
          }
        } else {
          i = next
        }
      default:
        i = next
      }
    }
    result += text[copied...]
    return result
  }

  private nonisolated static func tagOrAutolinkEnd(_ rest: Substring) -> String.Index? {
    if rest.hasPrefix("!--") {
      guard let close = rest[rest.index(rest.startIndex, offsetBy: 3)...].range(of: "-->") else {
        return nil
      }
      return close.upperBound
    }
    let tag = rest.prefix(while: { !$0.isNewline && $0 != "<" && $0 != ">" })
    guard let first = tag.first, rest[tag.endIndex...].first == ">" else { return nil }
    let end = rest.index(after: tag.endIndex)
    if first == "!" || first == "?" { return end }
    let nameStart = first == "/" ? tag.index(after: tag.startIndex) : tag.startIndex
    guard nameStart < tag.endIndex, tag[nameStart].isASCII, tag[nameStart].isLetter else {
      return nil
    }
    let tagName = tag[nameStart...].prefix(while: {
      $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-")
    })
    let afterName = tag[tagName.endIndex...]
    if afterName.isEmpty || afterName.first == "/" || afterName.first == " "
      || afterName.first == "\t"
    {
      return end
    }
    if first != "/", !tag.contains(where: \.isWhitespace) {
      let scheme = tag.prefix(while: {
        $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "." || $0 == "-")
      })
      if (2...32).contains(scheme.count), tag[scheme.endIndex...].first == ":" {
        return end
      }
      if tag.contains("@") { return end }
    }
    return nil
  }

  private nonisolated static func skipHorizontalSpace(_ slice: Substring) -> Substring {
    slice.drop(while: { $0 == " " || $0 == "\t" })
  }

  private nonisolated static func consumeLinkDestination(
    _ slice: Substring,
    stopAtParen: Bool
  ) -> Substring? {
    guard let first = slice.first else { return nil }
    var i = slice.startIndex
    if first == "<" {
      i = slice.index(after: i)
      while i < slice.endIndex {
        let c = slice[i]
        i = slice.index(after: i)
        if c == "\\" {
          if i < slice.endIndex { i = slice.index(after: i) }
        } else if c == ">" {
          return slice[i...]
        } else if c == "<" || c.isNewline {
          return nil
        }
      }
      return nil
    }
    var depth = 0
    while i < slice.endIndex {
      let c = slice[i]
      if c.isWhitespace { break }
      if c == "\\" {
        i = slice.index(after: i)
        if i < slice.endIndex { i = slice.index(after: i) }
        continue
      }
      if c == "(" {
        depth += 1
      } else if c == ")" {
        if depth == 0 {
          if stopAtParen { break }
          return nil
        }
        depth -= 1
      }
      i = slice.index(after: i)
    }
    guard i > slice.startIndex, depth == 0 else { return nil }
    return slice[i...]
  }

  private nonisolated static func consumeLinkTitle(_ slice: Substring) -> Substring? {
    guard let opener = slice.first else { return nil }
    let closer: Character
    switch opener {
    case "\"", "'": closer = opener
    case "(": closer = ")"
    default: return nil
    }
    var i = slice.index(after: slice.startIndex)
    while i < slice.endIndex {
      let c = slice[i]
      i = slice.index(after: i)
      if c == "\\" {
        if i < slice.endIndex { i = slice.index(after: i) }
      } else if c == closer {
        return slice[i...]
      } else if c.isNewline {
        return nil
      }
    }
    return nil
  }

  private nonisolated static func isReferenceLinkDefinition(_ body: Substring) -> Bool {
    guard body.first == "[" else { return false }
    var i = body.index(after: body.startIndex)
    var hasLabel = false
    while i < body.endIndex {
      let c = body[i]
      if c == "\\" {
        i = body.index(after: i)
        if i < body.endIndex { i = body.index(after: i) }
        hasLabel = true
        continue
      }
      if c == "[" { return false }
      if c == "]" { break }
      if !c.isWhitespace { hasLabel = true }
      i = body.index(after: i)
    }
    guard hasLabel, i < body.endIndex else { return false }
    let afterBracket = body.index(after: i)
    guard body[afterBracket...].first == ":" else { return false }
    let afterColon = skipHorizontalSpace(body[body.index(after: afterBracket)...])
    guard let afterDest = consumeLinkDestination(afterColon, stopAtParen: false) else {
      return false
    }
    let afterSpace = skipHorizontalSpace(afterDest)
    if afterSpace.isEmpty { return true }
    guard afterSpace.startIndex > afterDest.startIndex,
      let afterTitle = consumeLinkTitle(afterSpace)
    else {
      return false
    }
    return skipHorizontalSpace(afterTitle).isEmpty
  }

  private nonisolated static func linkDestinationEnd(_ text: Substring) -> String.Index? {
    let start = skipHorizontalSpace(text)
    if start.first == ")" { return text.index(after: start.startIndex) }
    guard let afterDest = consumeLinkDestination(start, stopAtParen: true) else { return nil }
    let afterSpace = skipHorizontalSpace(afterDest)
    if afterSpace.first == ")" { return text.index(after: afterSpace.startIndex) }
    guard afterSpace.startIndex > afterDest.startIndex,
      let afterTitle = consumeLinkTitle(afterSpace)
    else {
      return nil
    }
    let end = skipHorizontalSpace(afterTitle)
    guard end.first == ")" else { return nil }
    return text.index(after: end.startIndex)
  }
}
