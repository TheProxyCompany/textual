extension AttributedStringMarkdownParser {
  /// Visits prose and code block lines in order, omitting fence delimiters.
  public nonisolated static func forEachMarkdownLine(
    in input: String, _ visit: (_ line: String, _ isCode: Bool) -> Void
  ) {
    var scanner = TildeScanner(bytes: Array(input.utf8))
    withoutActuallyEscaping(visit) { scanner.scanBlocks(visit: $0) }
  }

  public enum MarkdownSegment: Sendable, Equatable {
    case prose(String)
    case codeBlock(info: String, content: String)
  }

  /// Preserves source Markdown outside fences. Returns nil for an unfenced document.
  public nonisolated static func fencedSegments(in input: String) -> [MarkdownSegment]? {
    guard input.utf8.contains(96) || input.utf8.contains(126),
      input.contains("```") || input.contains("~~~")
    else { return nil }

    var scanner = TildeScanner(bytes: Array(input.utf8))
    var segments: [MarkdownSegment] = []
    var info: String?
    var lines: [String] = []
    func flush() {
      if let info {
        segments.append(.codeBlock(info: info, content: lines.joined(separator: "\n")))
      } else if !lines.isEmpty {
        segments.append(.prose(lines.joined(separator: "\n")))
      }
      lines.removeAll(keepingCapacity: true)
    }
    scanner.scanBlocks(
      visit: { line, _ in lines.append(line) },
      fenceBoundary: { next in
        flush()
        info = next
      }
    )
    guard info != nil || !segments.isEmpty else { return nil }
    flush()
    return segments
  }
}

extension TildeScanner {
  mutating func scanBlocks(
    visit: ((String, Bool) -> Void)? = nil,
    fenceBoundary: ((String?) -> Void)? = nil
  ) {
    var start = 0, prose = 0
    var fence: (marker: UInt8, count: Int)?
    var fenceIndent = 0
    var htmlBlock: HTMLBlock?
    enum Container { case quote, list(width: Int, emptyFirstLine: Bool) }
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
      var content = start, contentColumn = 0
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
        content = i
        contentColumn = column
        indent = 0
        skipIndent()
        indent = max(0, indent - 1)
      }
      skipIndent()
      matching: while matched < containers.count {
        if i == end {
          matched = quoteCount < quotes.count ? quotes[quoteCount] : containers.count
          if matched > 0, case .list(_, true) = containers[matched - 1] { matched -= 1 }
          break
        }
        switch containers[matched] {
        case .list(let width, let empty) where indent >= width:
          indent -= width
          if empty { containers[matched] = .list(width: width, emptyFirstLine: false) }
        case .quote where indent < 4 && bytes[i] == 62:
          consumeQuote()
          quoteCount += 1
        default: break matching
        }
        matched += 1
      }
      let lostContainer = matched < containers.count
      if lostContainer {
        containers.removeSubrange(matched...)
        quotes.removeSubrange(quoteCount...)
        if fence != nil { fenceBoundary?(nil) }
        fence = nil
        htmlBlock = nil
      }
      var thematicFail = start
      while fence == nil && htmlBlock == nil && i < end {
        guard indent < 4 else { break }
        let interrupts = paragraph && !boundary && !lostContainer
        if interrupts && setextUnderline(i, end) { break }
        if bytes[i] == 62 {
          quotes.append(containers.count)
          containers.append(.quote)
          consumeQuote()
        } else if !isThematicBreak(i, end, &thematicFail), let after = listMarkerEnd(i, end) {
          if interrupts {
            if spaces(after, end) == end { break }
            if digit(bytes[i]), Int(String(decoding: bytes[i..<(after - 1)], as: UTF8.self)) != 1 { break }
          }
          let width = indent + after - i
          column += after - i
          i = after
          content = i
          contentColumn = column
          indent = 0
          skipIndent()
          let padding = i == end || indent > 4 ? 1 : indent
          containers.append(.list(width: width + padding, emptyFirstLine: i == end))
          indent = max(0, indent - padding)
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
      let insideFence = fence != nil
      let indentedCode = !insideFence && htmlBlock == nil && !paragraph && indented && !isBlank
      if let open = fence {
        literal = true
        if !indented && marker == open.marker {
          let after = run(marker, from: body, to: end)
          if after - body >= open.count && spaces(after, end) == end {
            fenceBoundary?(nil)
            fence = nil
          }
        }
      } else if let open = htmlBlock {
        literal = true
        if htmlBlockClosed(open, in: i..<end, blank: isBlank) { htmlBlock = nil }
      } else if !paragraph && indented {
        literal = true
      } else if !indented && (marker == 96 || marker == 126) {
        let after = run(marker, from: body, to: end)
        if after - body >= 3 && (marker != 96 || !bytes[after..<end].contains(96)) {
          fenceBoundary?(String(decoding: bytes[after..<end], as: UTF8.self))
          fenceIndent = indent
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
      if let visit {
        if (insideFence && fence != nil) || (indentedCode && fenceBoundary == nil) {
          let strip = indentedCode ? 4 : fenceIndent
          let target = column - max(0, indent - strip)
          while content < body && contentColumn < target {
            contentColumn += bytes[content] == 9 ? 4 - contentColumn % 4 : 1
            content += 1
          }
          let padding = String(repeating: " ", count: max(0, contentColumn - target))
          visit(padding + String(decoding: bytes[content..<end], as: UTF8.self), true)
        } else if !insideFence && fence == nil {
          visit(String(decoding: bytes[start..<end], as: UTF8.self), false)
        }
      } else if literal || heading || boundary {
        scanInline(prose..<start)
        if heading { scanInline(start..<end) }
        prose = literal || heading ? next : start
      }
      paragraph = !literal && !heading
      start = next
    }
    if visit == nil { scanInline(prose..<bytes.count) }
  }
}
