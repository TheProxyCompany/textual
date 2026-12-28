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

  mutating func scanBlocks() {
    var start = 0
    var prose = 0
    var fence: (marker: UInt8, count: Int)?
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
        let blank = spaces(body, end) == end
        if blank {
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
        if body - i < 4, bytes[body] == 62 {
          if matched < containers.count, case .quote = containers[matched] {
            matched += 1
            quoteCount += 1
            i = body + 1
            if i < end && bytes[i] == 32 { i += 1 }
            continue
          }
        }
        break
      }
      if matched < containers.count {
        containers.removeSubrange(matched...)
        quotes.removeSubrange(quoteCount...)
        fence = nil
      }
      while fence == nil && i < end {
        let body = run(32, from: i, to: end)
        guard body - i < 4, body < end else { break }
        if bytes[body] == 62 {
          quotes.append(containers.count)
          containers.append(.quote)
          i = body + 1
          if i < end && bytes[i] == 32 { i += 1 }
        } else if let after = listMarkerEnd(body, end) {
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
      var literal = spaces(body, end) == end
      var heading = false
      if let open = fence {
        literal = true
        if !indented && marker == open.marker {
          let after = run(marker, from: body, to: end)
          if after - body >= open.count && spaces(after, end) == end { fence = nil }
        }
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
      } else if !paragraph && marker == 91 {
        literal = reference(body, end)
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
    guard start < end else { return nil }
    let opener = bytes[start]
    guard opener == 34 || opener == 39 || opener == 40 else { return nil }
    let closer: UInt8 = opener == 40 ? 41 : opener
    var i = max(start + 1, horizons[closer] ?? 0)
    while i < end && bytes[i] != closer && !newline(bytes[i]) {
      i += escaped(i, end) ? 2 : 1
    }
    horizons[closer] = i
    return i < end && bytes[i] == closer ? i + 1 : nil
  }

  func reference(_ start: Int, _ end: Int) -> Bool {
    var i = start + 1
    while i < end && bytes[i] != 93 {
      if bytes[i] == 91 { return false }
      i += escaped(i, end) ? 2 : 1
    }
    guard i + 1 < end, bytes[i + 1] == 58, spaces(start + 1, i) < i else { return false }
    i = spaces(i + 2, end)
    guard i < end else { return false }
    if bytes[i] == 60 {
      guard let after = angleDestination(i, end) else { return false }
      i = after
    } else {
      var depth = 0
      while i < end && bytes[i] > 32 {
        if bytes[i] == 40 { depth += 1 }
        if bytes[i] == 41 { depth -= 1 }
        if depth < 0 || depth > 32 { return false }
        i += escaped(i, end) ? 2 : 1
      }
      guard depth == 0 else { return false }
    }
    let next = spaces(i, end)
    if next == end { return true }
    var horizons: [UInt8: Int] = [:]
    guard next > i, let after = title(next, end, &horizons) else { return false }
    return spaces(after, end) == end
  }

  // Match nested parentheses once per token. Only the innermost unmatched
  // opener can take a title at the following whitespace.
  struct Links {
    var until = 0
    var pending = -1
    var matches: [Int: Int] = [:]
    var horizons: [UInt8: Int] = [:]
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
    if i > after, let close = title(i, end, &links.horizons) { i = whitespace(close, end) }
    return i < end && bytes[i] == 41 ? i + 1 : nil
  }

  func tag(_ start: Int, _ end: Int, _ exhausted: inout Bool) -> Int? {
    guard start < end else { return nil }
    if bytes[start..<end].starts(with: "!--".utf8) {
      guard !exhausted else { return nil }
      var i = start + 3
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

  func http(_ start: Int, _ end: Int) -> Bool {
    guard start + 7 <= end, bytes[start + 1] | 32 == 116, bytes[start + 2] | 32 == 116,
      bytes[start + 3] | 32 == 112
    else { return false }
    let colon = start + (bytes[start + 4] | 32 == 115 ? 5 : 4)
    return bytes[colon..<end].starts(with: "://".utf8)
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
    var links = Links()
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
      case 93 where i + 1 < end && bytes[i + 1] == 40:
        i = destination(i + 1, end, &links) ?? i + 1
      case 104, 72:
        guard http(i, end) else {
          i += 1
          continue
        }
        var depth = 0
        while i < end && bytes[i] > 32 && bytes[i] != 60 && bytes[i] != 62 {
          if bytes[i] == 40 { depth += 1 }
          if bytes[i] == 41 {
            if depth == 0 { break }
            depth -= 1
          }
          i += 1
        }
      default: i += 1
      }
    }
  }
}
