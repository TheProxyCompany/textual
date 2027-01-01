import Foundation

extension MarkdownMathPreprocessor {
  static func rewriteInlineSegment(
    _ segment: Substring,
    extraction: inout Extraction
  ) -> String {
    var output = ""
    output.reserveCapacity(segment.count)
    var cursor = segment.startIndex

    while cursor < segment.endIndex {
      let ch = segment[cursor]

      if ch == "\\" {
        let next = segment.index(after: cursor)
        guard next < segment.endIndex else {
          output.append(ch)
          cursor = next
          continue
        }
        let escaped = segment[next]
        if escaped == "(" || escaped == "[" {
          let contentStart = segment.index(after: next)
          let closer = escaped == "(" ? "\\)" : "\\]"
          if let closeRange = findUnescapedSequence(closer, in: segment, from: contentStart) {
            let inner = segment[contentStart..<closeRange.lowerBound].trimmingCharacters(
              in: .whitespacesAndNewlines)
            if !inner.isEmpty {
              output.append(
                extraction.store(
                  Span(
                    style: .inline, latex: inner,
                    rawSource: String(segment[cursor..<closeRange.upperBound])
                  )))
              cursor = closeRange.upperBound
              continue
            }
          }
        }

        output.append(ch)
        output.append(escaped)
        cursor = segment.index(after: next)
        continue
      }

      if ch == "`" {
        var tickEnd = cursor
        while tickEnd < segment.endIndex, segment[tickEnd] == "`" {
          tickEnd = segment.index(after: tickEnd)
        }
        let tickCount = segment.distance(from: cursor, to: tickEnd)
        let closingTicks = String(repeating: "`", count: tickCount)
        if let closeRange = findExactBackticks(closingTicks, in: segment, from: tickEnd) {
          output.append(contentsOf: segment[cursor..<closeRange.upperBound])
          cursor = closeRange.upperBound
        } else {
          output.append(contentsOf: segment[cursor..<tickEnd])
          cursor = tickEnd
        }
        continue
      }

      if ch == "<", let angleEnd = scanAngleBracketSpan(in: segment, from: cursor) {
        output.append(contentsOf: segment[cursor..<angleEnd])
        cursor = angleEnd
        continue
      }

      if ch == "[", let linkParts = scanMarkdownLink(in: segment, from: cursor) {
        output.append("[")
        output.append(
          rewriteInlineSegment(linkParts.label, extraction: &extraction)
        )
        output.append("]")
        output.append(contentsOf: linkParts.destinationWithParens)
        cursor = linkParts.endIndex
        continue
      }

      if ch == "$" {
        let next = segment.index(after: cursor)
        if next < segment.endIndex, segment[next] == "$" {
          let afterOpen = segment.index(after: next)
          if afterOpen < segment.endIndex, segment[afterOpen] != "$",
            let closeRange = findClosingDoubleDollar(in: segment, from: afterOpen)
          {
            let inner = String(segment[afterOpen..<closeRange.lowerBound])
            if !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              output.append(
                extraction.store(
                  Span(
                    style: .inline,
                    latex: inner.trimmingCharacters(in: .whitespacesAndNewlines),
                    rawSource: String(segment[cursor..<closeRange.upperBound])
                  )
                ))
              cursor = closeRange.upperBound
              continue
            }
          }
          var dollarEnd = afterOpen
          while dollarEnd < segment.endIndex, segment[dollarEnd] == "$" {
            dollarEnd = segment.index(after: dollarEnd)
          }
          output.append(contentsOf: segment[cursor..<dollarEnd])
          cursor = dollarEnd
          continue
        }

        if let inlineMatch = matchInlineSingleDollar(in: segment, at: cursor) {
          output.append(extraction.store(inlineMatch.span))
          cursor = inlineMatch.endIndex
          continue
        }
      }

      output.append(ch)
      cursor = segment.index(after: cursor)
    }

    return output
  }

  private static func matchInlineSingleDollar(
    in segment: Substring,
    at openIndex: String.Index
  ) -> (span: Span, endIndex: String.Index)? {
    if openIndex > segment.startIndex {
      let prev = segment[segment.index(before: openIndex)]
      if prev == "\\" || prev == "$" || prev.isLetter || prev.isNumber {
        return nil
      }
    }

    let contentStart = segment.index(after: openIndex)
    guard contentStart < segment.endIndex else { return nil }

    let firstChar = segment[contentStart]
    if firstChar.isWhitespace || firstChar == "$" {
      return nil
    }

    let startsWithNumber = firstChar.isASCII && firstChar.isNumber
    var depth = 0
    var bars = 0
    var escapedPrevious = false
    var scan = contentStart
    while scan < segment.endIndex {
      let c = segment[scan]
      if c == "\n" || c == "`" {
        return nil
      }
      if c == "\\" {
        let escaped = segment.index(after: scan)
        guard escaped < segment.endIndex else { return nil }
        escapedPrevious = true
        scan = segment.index(after: escaped)
        continue
      }
      if c == "$" {
        let afterClose = segment.index(after: scan)
        if afterClose < segment.endIndex, segment[afterClose] == "$" {
          return nil
        }

        let beforeClose = segment[segment.index(before: scan)]
        if depth != 0 || beforeClose.isWhitespace { return nil }
        if !escapedPrevious
          && ("([{,:;\u{2013}\u{2014}".contains(beforeClose)
            || (beforeClose == "|" && !bars.isMultiple(of: 2)))
        {
          return nil
        }

        if afterClose < segment.endIndex {
          let nextChar = segment[afterClose]
          if nextChar.isASCII && (nextChar.isNumber || nextChar.isLetter) {
            return nil
          }
        }

        let inner = String(segment[contentStart..<scan])
        return (
          Span(
            style: .inline,
            latex: inner,
            rawSource: String(segment[openIndex..<afterClose])
          ),
          afterClose
        )
      }
      escapedPrevious = false
      switch c {
      case "(", "[": depth += 1
      case ")", "]":
        guard depth > 0 else { return nil }
        depth -= 1
      case "|":
        if startsWithNumber { return nil }
        bars += 1
      default: break
      }
      // A rate or a word after a price belongs to prose. Keep TeX arguments and coefficients.
      if startsWithNumber, c.isWhitespace || (c.isPunctuation && !"{([".contains(c)) {
        let word = segment[segment.index(after: scan)...].prefix(2)
        if word.count == 2 && word.allSatisfy({ $0.isASCII && $0.isLetter }) { return nil }
      }
      scan = segment.index(after: scan)
    }

    return nil
  }

  private static func findClosingDoubleDollar(
    in segment: Substring,
    from start: String.Index
  ) -> Range<String.Index>? {
    var scan = start
    while scan < segment.endIndex {
      let c = segment[scan]
      if c == "\\" {
        let next = segment.index(after: scan)
        scan = next < segment.endIndex ? segment.index(after: next) : next
        continue
      }
      if c == "$" {
        let next = segment.index(after: scan)
        if next < segment.endIndex, segment[next] == "$" {
          return scan..<segment.index(after: next)
        }
      }
      scan = segment.index(after: scan)
    }
    return nil
  }

  private static func findUnescapedSequence(
    _ target: String,
    in segment: Substring,
    from start: String.Index
  ) -> Range<String.Index>? {
    var scan = start
    while let range = segment.range(of: target, range: scan..<segment.endIndex) {
      var backslashes = 0
      var check = range.lowerBound
      while check > segment.startIndex {
        check = segment.index(before: check)
        if segment[check] == "\\" {
          backslashes += 1
        } else {
          break
        }
      }
      if backslashes.isMultiple(of: 2) {
        return range
      }
      scan = segment.index(after: range.lowerBound)
    }
    return nil
  }

  private static func findExactBackticks(
    _ closingTicks: String,
    in segment: Substring,
    from start: String.Index
  ) -> Range<String.Index>? {
    let targetCount = closingTicks.count
    var scan = start
    while scan < segment.endIndex {
      if segment[scan] == "`" {
        var runEnd = scan
        while runEnd < segment.endIndex, segment[runEnd] == "`" {
          runEnd = segment.index(after: runEnd)
        }
        if segment.distance(from: scan, to: runEnd) == targetCount {
          return scan..<runEnd
        }
        scan = runEnd
      } else {
        scan = segment.index(after: scan)
      }
    }
    return nil
  }

  private static func scanAngleBracketSpan(
    in segment: Substring,
    from openAngle: String.Index
  ) -> String.Index? {
    let innerStart = segment.index(after: openAngle)
    guard innerStart < segment.endIndex else { return nil }
    let first = segment[innerStart]
    guard first.isASCII && (first.isLetter || first == "/") else { return nil }
    guard let closeAngle = segment[innerStart...].firstIndex(of: ">") else { return nil }
    let content = segment[innerStart..<closeAngle]
    if content.contains("://") || content.contains("@") || !content.contains("$") {
      return segment.index(after: closeAngle)
    }
    return nil
  }

  private static func scanMarkdownLink(
    in segment: Substring,
    from openBracket: String.Index
  ) -> (label: Substring, destinationWithParens: Substring, endIndex: String.Index)? {
    var scan = segment.index(after: openBracket)
    var bracketDepth = 1

    while scan < segment.endIndex {
      let c = segment[scan]
      if c == "\\" {
        let next = segment.index(after: scan)
        scan = next < segment.endIndex ? segment.index(after: next) : next
        continue
      }
      if c == "`" {
        var tickEnd = scan
        while tickEnd < segment.endIndex, segment[tickEnd] == "`" {
          tickEnd = segment.index(after: tickEnd)
        }
        let ticks = String(repeating: "`", count: segment.distance(from: scan, to: tickEnd))
        if let close = findExactBackticks(ticks, in: segment, from: tickEnd) {
          scan = close.upperBound
          continue
        }
        scan = tickEnd
        continue
      }
      if c == "[" {
        bracketDepth += 1
      } else if c == "]" {
        bracketDepth -= 1
        if bracketDepth == 0 { break }
      }
      scan = segment.index(after: scan)
    }

    guard bracketDepth == 0, scan < segment.endIndex else { return nil }
    let closeBracket = scan
    let openParen = segment.index(after: closeBracket)
    guard openParen < segment.endIndex, segment[openParen] == "(" else { return nil }

    var parenScan = segment.index(after: openParen)
    var parenDepth = 1
    while parenScan < segment.endIndex {
      let c = segment[parenScan]
      if c == "\\" {
        let next = segment.index(after: parenScan)
        parenScan = next < segment.endIndex ? segment.index(after: next) : next
        continue
      }
      if c == "(" {
        parenDepth += 1
      } else if c == ")" {
        parenDepth -= 1
        if parenDepth == 0 {
          let endIndex = segment.index(after: parenScan)
          return (
            label: segment[segment.index(after: openBracket)..<closeBracket],
            destinationWithParens: segment[openParen..<endIndex],
            endIndex: endIndex
          )
        }
      }
      parenScan = segment.index(after: parenScan)
    }

    return nil
  }
}
