import Foundation

extension AttributedStringMarkdownParser {
  /// Foundation accepts single tildes as strikethrough delimiters. Escape them only in prose.
  public nonisolated static func neutralizeSingleTildes(
    _ input: String, inlineOnly: Bool = false
  ) -> String {
    guard input.utf8.contains(126) else { return input }
    var scanner = TildeScanner(bytes: Array(input.utf8))
    if inlineOnly {
      scanner.scanInline(0..<scanner.bytes.count)
    } else {
      scanner.scanBlocks()
    }
    guard !scanner.output.isEmpty else { return input }
    scanner.output += scanner.bytes[scanner.copied...]
    return String(decoding: scanner.output, as: UTF8.self)
  }
}

private struct TildeScanner {
  private static let htmlBlockTags: Set<String> = [
    "address", "article", "aside", "base", "basefont", "blockquote", "body", "caption", "center",
    "col", "colgroup", "dd", "details", "dialog", "dir", "div", "dl", "dt", "fieldset",
    "figcaption", "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5",
    "h6", "head", "header", "hr", "html", "iframe", "legend", "li", "link", "main", "menu",
    "menuitem", "nav", "noframes", "ol", "optgroup", "option", "p", "param", "search", "section",
    "summary", "table", "tbody", "td", "tfoot", "th", "thead", "title", "tr", "track", "ul",
  ]

  let bytes: [UInt8]
  var output: [UInt8] = []
  var copied = 0

  func run(_ marker: UInt8, from start: Int, to end: Int) -> Int {
    var i = start
    while i < end && bytes[i] == marker { i += 1 }
    return i
  }

  func spaces(_ start: Int, _ end: Int) -> Int {
    var i = start
    while i < end && (bytes[i] == 32 || bytes[i] == 9) { i += 1 }
    return i
  }

  func newline(_ byte: UInt8) -> Bool { byte == 10 || byte == 13 }

  func afterNewline(_ i: Int, _ end: Int) -> Int {
    guard i < end else { return end }
    return i + (bytes[i] == 13 && i + 1 < end && bytes[i + 1] == 10 ? 2 : 1)
  }

  func isThematicBreak(
    _ start: Int, _ end: Int, _ fail: inout (marker: UInt8, index: Int)
  ) -> Bool {
    guard start < end else { return false }
    let marker = bytes[start]
    guard marker == 45 || marker == 42 || marker == 95 else { return false }
    if fail.marker == marker && start <= fail.index { return false }
    var count = 0
    for j in start..<end {
      let b = bytes[j]
      if b == marker {
        count += 1
      } else if b != 32 && b != 9 {
        fail = (marker, j)
        return false
      }
    }
    if count >= 3 { return true }
    fail = (marker, end)
    return false
  }

  func setextUnderline(_ start: Int, _ end: Int) -> Bool {
    guard start < end, bytes[start] == 61 || bytes[start] == 45 else { return false }
    return spaces(run(bytes[start], from: start, to: end), end) == end
  }

  func listMarkerEnd(_ start: Int, _ end: Int) -> Int? {
    var i = start
    switch bytes[i] {
    case 45, 42, 43: break
    case 48...57:
      while i < end && (48...57).contains(bytes[i]) { i += 1 }
      guard i - start <= 9, i < end, bytes[i] == 46 || bytes[i] == 41 else { return nil }
    default: return nil
    }
    i += 1
    let next = spaces(i, min(end, i + 5))
    guard next > i else { return nil }
    return next - i > 4 ? i + 1 : next
  }

  enum HTMLBlock {
    case closeTag([UInt8])
    case marker([UInt8])
    case blank
  }

  func containsBytes(_ needle: [UInt8], in range: Range<Int>, foldCase: Bool = false) -> Bool {
    let n = needle.count
    guard n > 0, range.count >= n else { return false }
    for i in range.lowerBound...(range.upperBound - n) {
      var j = 0
      while j < n {
        let b = bytes[i + j]
        if (foldCase && (65...90).contains(b) ? b | 32 : b) != needle[j] { break }
        j += 1
      }
      if j == n { return true }
    }
    return false
  }

  func htmlBlockStart(_ start: Int, _ end: Int) -> HTMLBlock? {
    guard start + 1 < end, bytes[start] == 60 else { return nil }
    let slice = bytes[(start + 1)..<end]
    if slice.starts(with: "!--".utf8) { return .marker(Array("-->".utf8)) }
    if slice.starts(with: "?".utf8) { return .marker(Array("?>".utf8)) }
    if slice.starts(with: "![CDATA[".utf8) { return .marker(Array("]]>".utf8)) }
    if bytes[start + 1] == 33, start + 2 < end, (97...122).contains(bytes[start + 2] | 32) {
      return .marker([62])
    }
    let closing = bytes[start + 1] == 47
    var i = start + (closing ? 2 : 1)
    let nameStart = i
    while i < end && ((97...122).contains(bytes[i] | 32) || (48...57).contains(bytes[i])) {
      i += 1
    }
    guard i > nameStart, i - nameStart <= 10 else { return nil }
    let next = i < end ? bytes[i] : 0
    let name = String(decoding: bytes[nameStart..<i], as: UTF8.self).lowercased()
    if !closing, next == 0 || next == 32 || next == 9 || next == 62,
      name == "pre" || name == "script" || name == "style" || name == "textarea"
    {
      return .closeTag(Array("</\(name)>".utf8))
    }
    let delim =
      next == 0 || next == 32 || next == 9 || next == 62
      || (next == 47 && i + 1 < end && bytes[i + 1] == 62)
    return delim && Self.htmlBlockTags.contains(name) ? .blank : nil
  }

  func htmlBlockClosed(_ block: HTMLBlock, in range: Range<Int>, blank: Bool) -> Bool {
    switch block {
    case .closeTag(let needle): return containsBytes(needle, in: range, foldCase: true)
    case .marker(let needle): return containsBytes(needle, in: range)
    case .blank: return blank
    }
  }

  mutating func scanBlocks() {
    var start = 0
    var prose = 0
    var fence: (marker: UInt8, count: Int)?
    var htmlBlock: HTMLBlock?
    enum Container {
      case quote
      case list(Int)
    }
    var containers: [Container] = []
    var quotes: [Int] = []
    var paragraph = false
    while start < bytes.count {
      var end = start
      while end < bytes.count && !newline(bytes[end]) { end += 1 }
      let next = afterNewline(end, bytes.count)
      var i = start
      var matched = 0
      var quoteCount = 0
      var boundary = false
      while true {
        let body = run(32, from: i, to: end)
        if spaces(body, end) == end {
          matched = quoteCount < quotes.count ? quotes[quoteCount] : containers.count
          i = end
          break
        }
        while matched < containers.count, case .list(let indent) = containers[matched],
          body - i >= indent
        {
          matched += 1
          i += indent
        }
        if body - i < 4, bytes[body] == 62, matched < containers.count,
          case .quote = containers[matched]
        {
          matched += 1
          quoteCount += 1
          i = body + 1
          if i < end && bytes[i] == 32 { i += 1 }
          continue
        }
        break
      }
      if matched < containers.count {
        containers.removeSubrange(matched...)
        quotes.removeSubrange(quoteCount...)
        fence = nil
        htmlBlock = nil
      }
      var thematicFail: (marker: UInt8, index: Int) = (0, -1)
      while fence == nil && htmlBlock == nil && i < end {
        let body = run(32, from: i, to: end)
        guard body - i < 4, body < end else { break }
        if bytes[body] == 62 {
          quotes.append(containers.count)
          containers.append(.quote)
          i = body + 1
          if i < end && bytes[i] == 32 { i += 1 }
        } else if !isThematicBreak(body, end, &thematicFail), let after = listMarkerEnd(body, end) {
          containers.append(.list(after - i))
          i = after
        } else {
          break
        }
        boundary = true
      }
      if boundary { paragraph = false }
      let body = run(32, from: i, to: end)
      let marker = body < end ? bytes[body] : 0
      let indented = body - i >= 4 || marker == 9
      let isBlank = spaces(body, end) == end
      var literal = isBlank
      var heading = false
      if let open = fence {
        literal = true
        if !indented && marker == open.marker {
          let after = run(marker, from: body, to: end)
          if after - body >= open.count && spaces(after, end) == end { fence = nil }
        }
      } else if let open = htmlBlock {
        literal = true
        if htmlBlockClosed(open, in: i..<end, blank: isBlank) { htmlBlock = nil }
      } else if !paragraph && indented {
        literal = true
      } else if !indented && (marker == 96 || marker == 126) {
        let after = run(marker, from: body, to: end)
        if after - body >= 3 && (marker != 96 || !bytes[after..<end].contains(96)) {
          fence = (marker, after - body)
          literal = true
        }
      } else if !indented && marker == 35 {
        let after = run(marker, from: body, to: end)
        heading = after - body <= 6 && (after == end || spaces(after, end) > after)
      } else if !indented
        && ((paragraph && setextUnderline(body, end)) || isThematicBreak(body, end, &thematicFail))
      {
        literal = true
      } else if !indented && marker == 60, let open = htmlBlockStart(body, end) {
        literal = true
        if !htmlBlockClosed(open, in: body..<end, blank: false) { htmlBlock = open }
      }
      if literal || heading || boundary {
        scanInline(prose..<start)
        if heading { scanInline(start..<end) }
        prose = literal || heading ? next : start
      }
      paragraph = !literal && !heading
      start = next
    }
    scanInline(prose..<bytes.count)
  }

  func escaped(_ i: Int, _ end: Int) -> Bool {
    guard bytes[i] == 92, i + 1 < end else { return false }
    switch bytes[i + 1] {
    case 33...47, 58...64, 91...96, 123...126: return true
    default: return false
    }
  }

  func tag(_ start: Int, _ end: Int, _ exhausted: inout Bool) -> Int? {
    guard start < end else { return nil }
    if bytes[start..<end].starts(with: "!--".utf8) {
      guard !exhausted else { return nil }
      var i = start + 1
      while i + 2 < end {
        if bytes[i] == 45 && bytes[i + 1] == 45 && bytes[i + 2] == 62 { return i + 3 }
        i += 1
      }
      exhausted = true
      return nil
    }
    var i = start
    while i < end && bytes[i] != 60 && !newline(bytes[i]) {
      if bytes[i] == 62 {
        let tag = bytes[start..<i]
        if tag.first == 33 || tag.first == 63 { return i + 1 }
        let name = tag.first == 47 ? tag.dropFirst() : tag
        if let first = name.first, (97...122).contains(first | 32) {
          let rest = name.drop {
            (97...122).contains($0 | 32) || (48...57).contains($0) || $0 == 45
          }
          if rest.isEmpty || rest.first == 47 || rest.first == 32 || rest.first == 9 {
            return i + 1
          }
          let scheme = tag.prefix {
            (97...122).contains($0 | 32) || (48...57).contains($0) || [43, 45, 46].contains($0)
          }
          if (2...32).contains(scheme.count), tag[scheme.endIndex...].first == 58,
            !tag.contains(where: { $0 <= 32 })
          {
            return i + 1
          }
        }
        if tag.contains(64), !tag.contains(where: { $0 <= 32 }) { return i + 1 }
        break
      }
      i += 1
    }
    return nil
  }

  func autolinkEnd(_ start: Int, _ rangeStart: Int, _ end: Int) -> Int? {
    let bodyStart: Int
    let lead = bytes[start] | 32
    if lead == 104 {
      if start > rangeStart {
        let prev = bytes[start - 1]
        if (48...57).contains(prev) || (97...122).contains(prev | 32) || prev == 91 { return nil }
      }
      guard start + 8 <= end, bytes[start + 1] | 32 == 116, bytes[start + 2] | 32 == 116,
        bytes[start + 3] | 32 == 112
      else { return nil }
      let colon = start + (bytes[start + 4] | 32 == 115 ? 5 : 4)
      guard bytes[colon..<end].starts(with: "://".utf8) else { return nil }
      bodyStart = colon + 3
    } else if lead == 119 {
      if start > rangeStart {
        let prev = bytes[start - 1]
        guard prev <= 32 || prev == 40 || prev == 42 || prev == 95 || prev == 126 else {
          return nil
        }
      }
      guard start + 6 <= end, bytes[start + 1] | 32 == 119, bytes[start + 2] | 32 == 119,
        bytes[start + 3] == 46
      else { return nil }
      var d = start + 4
      var hasDot = false
      while d < end {
        let b = bytes[d]
        if b == 46 {
          if d == start + 4 || bytes[d - 1] == 46 { break }
          if d + 1 < end {
            let n = bytes[d + 1]
            if (97...122).contains(n | 32) || (48...57).contains(n) || n == 45 || n == 95 {
              hasDot = true
            }
          }
        } else if !((97...122).contains(b | 32) || (48...57).contains(b) || b == 45 || b == 95) {
          break
        }
        d += 1
      }
      guard hasDot else { return nil }
      bodyStart = start + 4
    } else {
      return nil
    }
    var i = bodyStart
    var depth = 0
    while i < end && bytes[i] > 32 && bytes[i] != 60 && bytes[i] != 62 {
      if bytes[i] == 40 { depth += 1 }
      if bytes[i] == 41 {
        if depth == 0 { break }
        depth -= 1
      }
      i += 1
    }
    return i > bodyStart ? i : nil
  }

  mutating func scanInline(_ range: Range<Int>) {
    guard bytes[range].contains(126) else { return }
    let end = range.upperBound
    var ticks: [Int: [Int]] = [:]
    var cursor = end
    // Index from the right: backslashes inside code never escape its closer.
    while cursor > range.lowerBound {
      cursor -= 1
      if bytes[cursor] != 96 { continue }
      let last = cursor
      while cursor > range.lowerBound && bytes[cursor - 1] == 96 { cursor -= 1 }
      ticks[last - cursor + 1, default: []].append(cursor)
    }
    var noClosingComment = false
    var i = range.lowerBound
    while i < end {
      switch bytes[i] {
      case 92: i += escaped(i, end) ? 2 : 1
      case 96:
        let after = run(96, from: i, to: end)
        let length = after - i
        while let next = ticks[length]?.last, next < after { ticks[length]?.removeLast() }
        i = (ticks[length]?.last).map { $0 + length } ?? after
      case 126:
        let after = run(126, from: i, to: end)
        if after == i + 1 {
          if output.isEmpty { output.reserveCapacity(bytes.count + bytes.count / 4) }
          output += bytes[copied..<i]
          output.append(92)
          copied = i
        }
        i = after
      case 60: i = tag(i + 1, end, &noClosingComment) ?? i + 1
      case 104, 72, 119, 87:
        i = autolinkEnd(i, range.lowerBound, end) ?? i + 1
      default: i += 1
      }
    }
  }
}
