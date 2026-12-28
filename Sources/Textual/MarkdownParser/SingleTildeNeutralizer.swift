import Foundation

extension AttributedStringMarkdownParser {
  /// Foundation accepts single tildes as strikethrough delimiters. Escape them only in prose.
  public nonisolated static func neutralizeSingleTildes(
    _ input: String, inlineOnly: Bool = false
  ) -> String {
    guard input.utf8.contains(126) else { return input }
    var scanner = TildeScanner(bytes: Array(input.utf8))
    if inlineOnly { scanner.scanInline(0..<scanner.bytes.count) } else { scanner.scanBlocks() }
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

  func isThematicBreak(_ start: Int, _ end: Int, _ fail: inout Int) -> Bool {
    guard start >= fail, start < end, [45, 42, 95].contains(bytes[start]) else { return false }
    var count = 0
    fail = start
    while fail < end {
      if bytes[fail] == bytes[start] { count += 1 } else if bytes[fail] != 32 && bytes[fail] != 9 { return false }
      fail += 1
    }
    if count >= 3 { fail = start; return true }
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
    return i < end && (bytes[i] == 32 || bytes[i] == 9) ? i : nil
  }

  enum HTMLBlock { case closeTag([UInt8]), marker([UInt8]), blank }

  func htmlBlockStart(_ start: Int, _ end: Int, paragraph: Bool) -> HTMLBlock? {
    guard start + 1 < end, bytes[start] == 60 else { return nil }
    let slice = bytes[(start + 1)..<end]
    if slice.starts(with: "!--".utf8) { return .marker(Array("-->".utf8)) }
    if slice.starts(with: "?".utf8) { return .marker(Array("?>".utf8)) }
    if slice.starts(with: "![CDATA[".utf8) { return .marker(Array("]]>".utf8)) }
    if slice.first == 33, slice.count > 1, letter(bytes[start + 2]) { return .marker([62]) }
    let closing = slice.first == 47
    let rest = closing ? slice.dropFirst() : slice
    let word = rest.prefix { letter($0) || digit($0) }
    let next = rest[word.endIndex...]
    let delim = next.first.map { [9, 32, 62].contains($0) } ?? true
    let name = String(decoding: word, as: UTF8.self).lowercased()
    if !closing, delim, ["pre", "script", "style", "textarea"].contains(name) {
      return .closeTag(Array("</\(name)>".utf8))
    }
    if delim || next.starts(with: "/>".utf8), Self.htmlBlockTags.contains(name) { return .blank }
    if !paragraph, let after = element(start + 1, end), spaces(after, end) == end { return .blank }
    return nil
  }

  func htmlBlockClosed(_ block: HTMLBlock, in range: Range<Int>, blank: Bool) -> Bool {
    switch block {
    case .closeTag(let needle): return bytes[range].lazy.map { $0 | 32 }.contains(needle)
    case .marker(let needle): return bytes[range].contains(needle)
    case .blank: return blank
    }
  }

  mutating func scanBlocks() {
    var start = 0, prose = 0
    var fence: (marker: UInt8, count: Int)?
    var htmlBlock: HTMLBlock?
    enum Container { case quote, list(Int) }
    var containers: [Container] = []
    var quotes: [Int] = []
    var paragraph = false
    while start < bytes.count {
      var end = start
      while end < bytes.count && !newline(bytes[end]) { end += 1 }
      let next = afterNewline(end, bytes.count)
      var i = start
      var matched = 0, quoteCount = 0
      var boundary = false
      var column = 0, indent = 0
      func skipIndent() {
        while i < end && (bytes[i] == 9 || bytes[i] == 32) {
          let width = bytes[i] == 9 ? 4 - column % 4 : 1
          column += width
          indent += width
          i += 1
        }
      }
      func consumeQuote() {
        i += 1
        column += 1
        indent = 0
        skipIndent()
        indent = max(0, indent - 1)
      }
      skipIndent()
      matching: while matched < containers.count {
        if i == end {
          matched = quoteCount < quotes.count ? quotes[quoteCount] : containers.count
          break
        }
        switch containers[matched] {
        case .list(let width) where indent >= width: indent -= width
        case .quote where indent < 4 && bytes[i] == 62:
          consumeQuote()
          quoteCount += 1
        default: break matching
        }
        matched += 1
      }
      if matched < containers.count {
        containers.removeSubrange(matched...)
        quotes.removeSubrange(quoteCount...)
        fence = nil
        htmlBlock = nil
      }
      var thematicFail = start
      while fence == nil && htmlBlock == nil && i < end {
        guard indent < 4 else { break }
        if bytes[i] == 62 {
          quotes.append(containers.count)
          containers.append(.quote)
          consumeQuote()
        } else if !isThematicBreak(i, end, &thematicFail), let after = listMarkerEnd(i, end) {
          let width = indent + after - i
          column += after - i
          i = after
          indent = 0
          skipIndent()
          let padding = indent > 4 ? 1 : indent
          containers.append(.list(width + padding))
          indent -= padding
        } else {
          break
        }
        boundary = true
      }
      if boundary { paragraph = false }
      let body = i, marker = i < end ? bytes[i] : 0
      let indented = indent >= 4, isBlank = body == end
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
      } else if !indented && marker == 60, let open = htmlBlockStart(body, end, paragraph: paragraph) {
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

  func whitespace(_ start: Int, _ end: Int) -> Int {
    let i = spaces(start, end)
    guard i < end && newline(bytes[i]) else { return i }
    return spaces(afterNewline(i, end), end)
  }

  func angleDestination(_ start: Int, _ end: Int) -> Int? {
    var i = start + 1
    while i < end {
      if bytes[i] == 62 { return i + 1 }
      if bytes[i] == 60 || newline(bytes[i]) { break }
      i += escaped(i, end) ? 2 : 1
    }
    return nil
  }

  func title(_ start: Int, _ end: Int, _ horizons: inout [UInt8: Int]) -> Int? {
    guard start < end, [34, 39, 40].contains(bytes[start]) else { return nil }
    let closer: UInt8 = bytes[start] == 40 ? 41 : bytes[start]
    var i = max(start + 1, horizons[closer] ?? 0)
    while i < end && bytes[i] != closer { i += escaped(i, end) ? 2 : 1 }
    horizons[closer] = i
    return i < end && bytes[i] == closer ? i + 1 : nil
  }

  // Match nested parentheses once per token. Only the innermost unmatched
  // opener can take a title at the following whitespace.
  struct Links {
    var until = 0, pending = -1
    var matches: [Int: Int] = [:]
    var horizons: [UInt8: Int] = [:]
    var titleEnd = -1, afterTitle = -1
  }

  func destination(_ open: Int, _ end: Int, _ links: inout Links) -> Int? {
    let start = whitespace(open + 1, end)
    guard start < end else { return nil }
    let after: Int
    if bytes[start] == 60 {
      guard let close = angleDestination(start, end) else { return nil }
      after = close
    } else {
      if start >= links.until {
        links.matches.removeAll()
        var stack = [(open: open, depth: 0)]
        var i = start
        while i < end && bytes[i] > 32 {
          if bytes[i] == 40 {
            stack.append((i, 0))
          } else if bytes[i] == 41, let top = stack.popLast() {
            if top.depth <= 32 { links.matches[top.open] = i + 1 }
            if stack.isEmpty {
              links.until = i + 1
              links.pending = -1
              return links.matches[open]
            }
            let parent = stack.count - 1
            stack[parent].depth = max(stack[parent].depth, top.depth + 1)
          }
          i += escaped(i, end) ? 2 : 1
        }
        links.until = i
        links.pending = stack.last!.depth <= 32 ? stack.last!.open : -1
      }
      if let close = links.matches[open] { return close }
      guard open == links.pending else { return nil }
      after = links.until
    }
    var i = whitespace(after, end)
    if i > after, let close = title(i, end, &links.horizons) {
      if close != links.titleEnd {
        links.titleEnd = close
        links.afterTitle = whitespace(close, end)
      }
      i = links.afterTitle
    }
    return i < end && bytes[i] == 41 ? i + 1 : nil
  }

  func letter(_ b: UInt8) -> Bool { (97...122).contains(b | 32) }
  func digit(_ b: UInt8) -> Bool { (48...57).contains(b) }
  func attribute(_ b: UInt8) -> Bool { letter(b) || b == 95 || b == 58 }

  func element(_ start: Int, _ end: Int) -> Int? {
    guard start < end else { return nil }
    let closing = bytes[start] == 47
    var i = closing ? start + 1 : start
    guard i < end, letter(bytes[i]) else { return nil }
    while i < end && (letter(bytes[i]) || digit(bytes[i]) || bytes[i] == 45) { i += 1 }
    while i < end {
      let name = spaces(i, end)
      guard name < end else { break }
      if bytes[name] == 62 { return name + 1 }
      if closing { break }
      if bytes[name] == 47 { return name + 1 < end && bytes[name + 1] == 62 ? name + 2 : nil }
      guard name > i, attribute(bytes[name]) else { break }
      i = name + 1
      while i < end && (attribute(bytes[i]) || digit(bytes[i]) || bytes[i] == 45 || bytes[i] == 46) { i += 1 }
      let equals = spaces(i, end)
      guard equals < end, bytes[equals] == 61 else { continue }
      i = spaces(equals + 1, end)
      guard i < end else { break }
      let first = bytes[i]
      if first == 34 || first == 39 {
        i += 1
        while i < end && bytes[i] != first && !newline(bytes[i]) { i += 1 }
        guard i < end, bytes[i] == first else { break }
        i += 1
      } else {
        let value = i
        while i < end && bytes[i] > 32 && ![34, 39, 61, 60, 62, 96].contains(bytes[i]) { i += 1 }
        if value == i { break }
      }
    }
    return nil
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
    if let after = element(start, end) { return after }
    var i = start
    while i < end && bytes[i] != 60 && bytes[i] != 62 && !newline(bytes[i]) { i += 1 }
    guard i < end, bytes[i] == 62 else { return nil }
    if bytes[start] == 33 || bytes[start] == 63 { return i + 1 }
    let tag = bytes[start..<i]
    guard !tag.contains(where: { $0 <= 32 }) else { return nil }
    if tag.contains(64) { return i + 1 }
    let scheme = tag.prefix { letter($0) || digit($0) || [43, 45, 46].contains($0) }
    return letter(bytes[start]) && (2...32).contains(scheme.count) && tag[scheme.endIndex...].first == 58 ? i + 1 : nil
  }

  func autolinkEnd(_ start: Int, _ rangeStart: Int, _ end: Int, _ rejected: inout Int) -> Int? {
    let bodyStart: Int
    let lead = bytes[start] | 32
    let prev = start > rangeStart ? bytes[start - 1] : 0
    guard start + 6 <= end else { return nil }
    if lead == 104 || lead == 102 {
      guard !digit(prev), !letter(prev), prev != 91, bytes[start + 1] | 32 == 116 else { return nil }
      let p = start + (lead == 102 ? 2 : 3)
      guard bytes[p - 1] | 32 == 116, bytes[p] | 32 == 112 else { return nil }
      let colon = p + (lead == 104 && bytes[p + 1] | 32 == 115 ? 2 : 1)
      guard bytes[colon..<end].starts(with: "://".utf8) else { return nil }
      bodyStart = colon + 3
    } else {
      guard start >= rejected, prev <= 32 || [40, 42, 95, 126].contains(prev), bytes[start + 1] | 32 == 119,
        bytes[start + 2] | 32 == 119, bytes[start + 3] == 46 else { return nil }
      bodyStart = start + 4
      // Foundation counts the dot in www. itself. Only the last two labels forbid underscores.
      var host = bytes[bodyStart..<end].makeIterator(), decoder = UTF8(), offset = bodyStart
      var label = 0, underscore = -2, hasName = false
      while case .scalarValue(let scalar) = decoder.decode(&host) {
        offset += scalar.utf8.count
        if scalar == "." { label += 1; continue }
        if scalar == "_" { underscore = label }
        if scalar.isASCII {
          let b = UInt8(scalar.value)
          guard letter(b) || digit(b) || [36, 43, 45, 61, 94, 95, 124, 126].contains(b) else { break }
        } else if CharacterSet.punctuationCharacters.contains(scalar) || scalar.properties.isWhitespace
          || scalar.properties.generalCategory == .control { break }
        hasName = true
      }
      if label - underscore < 2 { rejected = offset - 1; return nil }
      guard hasName else { return nil }
    }
    var i = bodyStart, depth = 0
    while i < end && bytes[i] > 32 && bytes[i] != 60 {
      if bytes[i] == 40 { depth += 1 }
      if bytes[i] == 41 { depth -= 1 }
      i += 1
    }
    trim: while i > bodyStart {
      switch bytes[i - 1] {
      case 41 where depth < 0: depth += 1
      case 63, 33, 46, 44, 58, 42, 95, 39, 34: break
      case 59:
        var j = i - 1
        while j > bodyStart && (letter(bytes[j - 1]) || digit(bytes[j - 1])) { j -= 1 }
        if j > bodyStart && bytes[j - 1] == 38 { i = j }
      default: break trim
      }
      i -= 1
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
    // Resolve labels before deciding which URL-like text is bare.
    var noClosingComment = false, links = Links()
    var brackets: [Int] = [], labels: [Int: Int] = [:], jumps: [Range<Int>] = []
    var i = range.lowerBound
    while i < end {
      let start = i
      switch bytes[i] {
      case 92: i += escaped(i, end) ? 2 : 1
      case 96:
        let after = run(96, from: i, to: end), length = after - i
        while let next = ticks[length]?.last, next < after { ticks[length]?.removeLast() }
        i = (ticks[length]?.last).map { $0 + length } ?? after
      case 60: i = tag(i + 1, end, &noClosingComment) ?? i + 1
      case 91: brackets.append(i); i += 1
      case 93:
        if let open = brackets.popLast(), i + 1 < end, bytes[i + 1] == 40,
          let after = destination(i + 1, end, &links)
        {
          labels[open] = i
          i = after
        } else {
          i += 1
        }
      default: i += 1
      }
      if i > start + 1 { jumps.append(start..<i) }
    }
    i = range.lowerBound
    var mutedUntil = i, jump = 0, rejected = 0
    while i < end {
      switch bytes[i] {
      case 91: mutedUntil = max(mutedUntil, labels[i] ?? i); i += 1
      case 92, 96, 60, 93:
        while jump < jumps.count && jumps[jump].lowerBound < i { jump += 1 }
        i = jump < jumps.count && jumps[jump].lowerBound == i ? jumps[jump].upperBound : i + 1
      case 126:
        let after = run(126, from: i, to: end)
        if after == i + 1 {
          if output.isEmpty { output.reserveCapacity(bytes.count + bytes.count / 4) }
          output += bytes[copied..<i]
          output.append(92)
          copied = i
        }
        i = after
      case 104, 72, 119, 87, 102, 70:
        if i < mutedUntil { i += 1; continue }
        i = autolinkEnd(i, range.lowerBound, end, &rejected) ?? i + 1
      default: i += 1
      }
    }
  }
}
