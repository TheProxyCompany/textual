import Foundation

/// Protects LaTeX math spans before CommonMark runs, then restores them as ``MathAttachment``
/// runs or readable raw text when the LaTeX expression is incomplete or invalid.
///
/// CommonMark unescapes backslash-escaped ASCII punctuation (`\{` -> `{`, `\}` -> `}`, `\$` -> `$`)
/// and splits `_` and `*` into emphasis runs before post-processing can see the raw LaTeX source.
/// Extracting math outside fenced code blocks, indented code blocks, inline code spans, autolinks,
/// and Markdown link/image destinations preserves exact LaTeX tokens while keeping currency prose
/// (`$20/mo and $50/mo`, `$10 to $25`) untouched.
enum MarkdownMathPreprocessor {
  struct Span: Sendable {
    let style: MathAttachment.DisplayStyle
    let latex: String
    let rawSource: String
  }

  struct Extraction: Sendable {
    let markdown: String
    let spans: [Span]
  }

  private static let placeholderStart: Character = "\u{E000}"
  private static let placeholderEnd: Character = "\u{E001}"

  static func placeholder(for index: Int) -> String {
    "\(placeholderStart)\(index)\(placeholderEnd)"
  }

  static func containsCandidateSyntax(in input: String) -> Bool {
    input.utf8.contains { $0 == UInt8(ascii: "$") || $0 == UInt8(ascii: "\\") }
  }

  static func containsRenderableMath(in input: String) -> Bool {
    guard containsCandidateSyntax(in: input) else {
      return false
    }
    let extraction = extract(from: input, inlineOnly: false)
    if extraction.spans.contains(where: { MathAttachment.validated(latex: $0.latex, style: $0.style) != nil }) {
      return true
    }
    let lower = input.lowercased()
    return lower.contains("```math") || lower.contains("~~~math")
  }


  static func extract(from input: String, inlineOnly: Bool) -> Extraction {
    guard containsCandidateSyntax(in: input) else {
      return Extraction(markdown: input, spans: [])
    }

    if inlineOnly {
      var spans: [Span] = []
      let rewritten = rewriteInlineSegment(input[...], spans: &spans, allowBlockPromotion: false)
      return Extraction(markdown: rewritten, spans: spans)
    }

    let normalized = input.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

    var spans: [Span] = []
    var outLines: [String] = []
    outLines.reserveCapacity(lines.count)

    var lineIndex = 0
    var activeFenceChar: Character?
    var activeFenceLength = 0
    var activeListIndent = 0
    var previousLineWasBlankOrIndentedCode = true

    while lineIndex < lines.count {
      let line = lines[lineIndex]
      let stripped = stripBlockPrefixes(from: line)
      let leadingSpaces = leadingSpaceCount(in: stripped.content)
      let isBlank = stripped.content.trimmingCharacters(in: .whitespaces).isEmpty

      if let fenceChar = activeFenceChar {
        if isClosingFence(stripped.content, char: fenceChar, minLength: activeFenceLength) {
          activeFenceChar = nil
          activeFenceLength = 0
        }
        outLines.append(String(line))
        lineIndex += 1
        continue
      }

      if isBlank {
        outLines.append(String(line))
        previousLineWasBlankOrIndentedCode = true
        lineIndex += 1
        continue
      }

      if let listMarkerWidth = parseListMarkerWidth(stripped.content, maxLeadingSpaces: 3) {
        activeListIndent = leadingSpaces + listMarkerWidth
      } else if leadingSpaces == 0 {
        activeListIndent = 0
      }

      if let fence = parseOpeningFence(stripped.content, maxIndent: max(3, activeListIndent + 3)) {
        activeFenceChar = fence.char
        activeFenceLength = fence.length
        outLines.append(String(line))
        previousLineWasBlankOrIndentedCode = false
        lineIndex += 1
        continue
      }

      let codeIndentThreshold = activeListIndent > 0 ? activeListIndent + 4 : 4
      if previousLineWasBlankOrIndentedCode
        && (stripped.content.hasPrefix("\t") || leadingSpaces >= codeIndentThreshold)
      {
        outLines.append(String(line))
        previousLineWasBlankOrIndentedCode = true
        lineIndex += 1
        continue
      }
      previousLineWasBlankOrIndentedCode = false

      // Multi-line standalone display math block: `$$` or `\[`
      if let multiBlock = parseMultiLineDisplayBlock(
        lines: lines,
        from: lineIndex,
        expectedPrefixKind: stripped.quoteDepth,
        maxFenceIndent: max(3, activeListIndent + 3)
      ) {
        let index = spans.count
        spans.append(multiBlock.span)
        let leadingWhitespace = String(stripped.content.prefix(while: { $0 == " " }))
        let token = placeholder(for: index)

        if lineIndex > 0, let prev = outLines.last, !isEffectivelyBlank(prev, quoteDepth: stripped.quoteDepth) {
          outLines.append(blankLinePreservingQuotes(from: stripped.prefix))
        }
        outLines.append(stripped.prefix + leadingWhitespace + token)
        if multiBlock.endLine + 1 < lines.count {
          let nextLine = lines[multiBlock.endLine + 1]
          let nextStripped = stripBlockPrefixes(from: nextLine)
          if !nextStripped.content.trimmingCharacters(in: .whitespaces).isEmpty {
            outLines.append(blankLinePreservingQuotes(from: stripped.prefix))
          }
        }
        lineIndex = multiBlock.endLine + 1
        continue
      }

      // Single-line standalone display math block: `$$...$$` or `\[...\]`
      if let singleBlock = parseSingleLineStandaloneDisplayMath(stripped.content) {
        let index = spans.count
        spans.append(singleBlock)
        let leadingWhitespace = String(stripped.content.prefix(while: { $0 == " " }))
        let token = placeholder(for: index)

        if lineIndex > 0, let prev = outLines.last, !isEffectivelyBlank(prev, quoteDepth: stripped.quoteDepth) {
          outLines.append(blankLinePreservingQuotes(from: stripped.prefix))
        }
        outLines.append(stripped.prefix + leadingWhitespace + token)
        if lineIndex + 1 < lines.count {
          let nextStripped = stripBlockPrefixes(from: lines[lineIndex + 1])
          if !nextStripped.content.trimmingCharacters(in: .whitespaces).isEmpty {
            outLines.append(blankLinePreservingQuotes(from: stripped.prefix))
          }
        }
        lineIndex += 1
        continue
      }

      let rewrittenContent = rewriteInlineSegment(
        stripped.content,
        spans: &spans,
        allowBlockPromotion: false
      )
      outLines.append(stripped.prefix + rewrittenContent)
      lineIndex += 1
    }

    return Extraction(markdown: outLines.joined(separator: "\n"), spans: spans)
  }

  static func expand(_ attributedString: AttributedString, spans: [Span]) -> AttributedString {
    guard !spans.isEmpty else {
      return attributedString
    }

    var output = AttributedString()

    for run in attributedString.runs {
      let runSlice = attributedString[run.range]
      var attributes = run.attributes

      if let link = attributes.link {
        let decoded = link.absoluteString.removingPercentEncoding ?? link.absoluteString
        let restored = restoreRawText(in: decoded, spans: spans)
        if restored != decoded, let updatedURL = URL(string: restored) {
          attributes.link = updatedURL
        }
      }

      if let imageURL = attributes.imageURL {
        let decoded = imageURL.absoluteString.removingPercentEncoding ?? imageURL.absoluteString
        let restored = restoreRawText(in: decoded, spans: spans)
        if restored != decoded, let updatedURL = URL(string: restored) {
          attributes.imageURL = updatedURL
        }
      }

      let text = String(runSlice.characters[...])
      guard text.contains(placeholderStart) else {
        var copy = AttributedString(runSlice)
        copy.link = attributes.link
        copy.imageURL = attributes.imageURL
        output.append(copy)
        continue
      }

      if run.isPreformatted {
        let restored = restoreRawText(in: text, spans: spans)
        output.append(AttributedString(restored, attributes: attributes))
        continue
      }

      var cursor = text.startIndex
      while cursor < text.endIndex {
        guard let open = text[cursor...].firstIndex(of: placeholderStart) else {
          output.append(AttributedString(String(text[cursor...]), attributes: attributes))
          break
        }

        if cursor < open {
          output.append(AttributedString(String(text[cursor..<open]), attributes: attributes))
        }

        let afterOpen = text.index(after: open)
        if let close = text[afterOpen...].firstIndex(of: placeholderEnd),
          let spanIndex = Int(text[afterOpen..<close]),
          spans.indices.contains(spanIndex)
        {
          let span = spans[spanIndex]
          if let attachment = MathAttachment.validated(latex: span.latex, style: span.style) {
            output.append(
              AttributedString(
                "\u{FFFC}",
                attributes: attributes.attachment(.init(attachment))
              )
            )
          } else {
            output.append(AttributedString(span.rawSource, attributes: attributes))
          }
          cursor = text.index(after: close)
        } else {
          output.append(AttributedString(String(text[open]), attributes: attributes))
          cursor = afterOpen
        }
      }
    }

    return output
  }

  private static func restoreRawText(in text: String, spans: [Span]) -> String {
    guard text.contains(placeholderStart) else {
      return text
    }

    var result = ""
    result.reserveCapacity(text.count)
    var cursor = text.startIndex

    while cursor < text.endIndex {
      guard let open = text[cursor...].firstIndex(of: placeholderStart) else {
        result.append(contentsOf: text[cursor...])
        break
      }
      if cursor < open {
        result.append(contentsOf: text[cursor..<open])
      }
      let afterOpen = text.index(after: open)
      if let close = text[afterOpen...].firstIndex(of: placeholderEnd),
        let spanIndex = Int(text[afterOpen..<close]),
        spans.indices.contains(spanIndex)
      {
        result.append(spans[spanIndex].rawSource)
        cursor = text.index(after: close)
      } else {
        result.append(text[open])
        cursor = afterOpen
      }
    }

    return result
  }

  // MARK: - Block-level helpers

  private struct StrippedLine {
    let prefix: String
    let content: Substring
    let quoteDepth: Int
  }

  private static func stripBlockPrefixes(from line: Substring) -> StrippedLine {
    var cursor = line.startIndex
    var quoteDepth = 0

    while cursor < line.endIndex {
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

  private static func leadingSpaceCount(in content: Substring) -> Int {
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

  private static func parseListMarkerWidth(_ content: Substring, maxLeadingSpaces: Int) -> Int? {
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
      if digitScan < content.endIndex, (content[digitScan] == "." || content[digitScan] == ")") {
        let afterPunct = content.index(after: digitScan)
        if afterPunct < content.endIndex, content[afterPunct] == " " {
          return digits + 2
        }
      }
    }

    return nil
  }

  private static func blankLinePreservingQuotes(from prefix: String) -> String {
    guard prefix.contains(">") else { return "" }
    return prefix.trimmingCharacters(in: .whitespaces)
  }

  private static func isEffectivelyBlank(_ line: String, quoteDepth: Int) -> Bool {
    if quoteDepth == 0 {
      return line.trimmingCharacters(in: .whitespaces).isEmpty
    }
    let stripped = stripBlockPrefixes(from: line[...])
    return stripped.content.trimmingCharacters(in: .whitespaces).isEmpty
  }

  private static func parseOpeningFence(
    _ content: Substring,
    maxIndent: Int = 3
  ) -> (char: Character, length: Int)? {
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
    return (first, fenceRun.count)
  }

  private static func isClosingFence(_ content: Substring, char: Character, minLength: Int) -> Bool {
    let trimmed = content.drop(while: { $0 == " " })
    let fenceRun = trimmed.prefix(while: { $0 == char })
    guard fenceRun.count >= minLength else { return false }
    return trimmed.dropFirst(fenceRun.count).trimmingCharacters(in: .whitespaces).isEmpty
  }

  private static func parseSingleLineStandaloneDisplayMath(_ content: Substring) -> Span? {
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

  private static func parseMultiLineDisplayBlock(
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
      let stripped = stripBlockPrefixes(from: lines[scanLine])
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

  // MARK: - Inline scanner

  private static func rewriteInlineSegment(
    _ segment: Substring,
    spans: inout [Span],
    allowBlockPromotion: Bool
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
        if escaped == "(" {
          let contentStart = segment.index(after: next)
          if let closeRange = findUnescapedSequence("\\)", in: segment, from: contentStart) {
            let inner = String(segment[contentStart..<closeRange.lowerBound])
            if !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              let idx = spans.count
              spans.append(
                Span(
                  style: .inline,
                  latex: inner.trimmingCharacters(in: .whitespacesAndNewlines),
                  rawSource: String(segment[cursor..<closeRange.upperBound])
                )
              )
              output.append(placeholder(for: idx))
              cursor = closeRange.upperBound
              continue
            }
          }
        } else if escaped == "[" {
          let contentStart = segment.index(after: next)
          if let closeRange = findUnescapedSequence("\\]", in: segment, from: contentStart) {
            let inner = String(segment[contentStart..<closeRange.lowerBound])
            if !inner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              let idx = spans.count
              spans.append(
                Span(
                  style: allowBlockPromotion ? .block : .inline,
                  latex: inner.trimmingCharacters(in: .whitespacesAndNewlines),
                  rawSource: String(segment[cursor..<closeRange.upperBound])
                )
              )
              output.append(placeholder(for: idx))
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
          rewriteInlineSegment(linkParts.label, spans: &spans, allowBlockPromotion: false)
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
              let idx = spans.count
              spans.append(
                Span(
                  style: allowBlockPromotion ? .block : .inline,
                  latex: inner.trimmingCharacters(in: .whitespacesAndNewlines),
                  rawSource: String(segment[cursor..<closeRange.upperBound])
                )
              )
              output.append(placeholder(for: idx))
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
          let idx = spans.count
          spans.append(inlineMatch.span)
          output.append(placeholder(for: idx))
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

    var scan = contentStart
    while scan < segment.endIndex {
      let c = segment[scan]
      if c == "\n" || c == "`" {
        return nil
      }
      if c == "\\" {
        let escaped = segment.index(after: scan)
        guard escaped < segment.endIndex else { return nil }
        scan = segment.index(after: escaped)
        continue
      }
      if c == "$" {
        let afterClose = segment.index(after: scan)
        if afterClose < segment.endIndex, segment[afterClose] == "$" {
          return nil
        }

        let beforeClose = segment[segment.index(before: scan)]
        if beforeClose.isWhitespace {
          return nil
        }

        if afterClose < segment.endIndex {
          let nextChar = segment[afterClose]
          if nextChar.isASCII && (nextChar.isNumber || nextChar.isLetter) {
            return nil
          }
        }

        let inner = String(segment[contentStart..<scan])
        if looksLikeCurrencyProse(inner) {
          return nil
        }

        return (
          Span(
            style: .inline,
            latex: inner,
            rawSource: String(segment[openIndex..<afterClose])
          ),
          afterClose
        )
      }
      scan = segment.index(after: scan)
    }

    return nil
  }

  private static func looksLikeCurrencyProse(_ inner: String) -> Bool {
    guard let first = inner.first, first.isASCII && first.isNumber else {
      return false
    }

    var idx = inner.startIndex
    var consecutiveLetters = 0
    while idx < inner.endIndex {
      let c = inner[idx]
      if c == "\\" {
        consecutiveLetters = 0
        idx = inner.index(after: idx)
        while idx < inner.endIndex, inner[idx].isLetter {
          idx = inner.index(after: idx)
        }
        continue
      }
      if c.isASCII && c.isLetter {
        consecutiveLetters += 1
        if consecutiveLetters >= 2 {
          return true
        }
      } else {
        consecutiveLetters = 0
      }
      idx = inner.index(after: idx)
    }

    return false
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

  static func matchBlockToken(
    in input: String,
    at index: String.Index
  ) -> PatternTokenizer.MatchResult? {
    let segment = input[index...]
    if segment.hasPrefix("$$") {
      let afterOpen = input.index(index, offsetBy: 2)
      guard afterOpen < input.endIndex, input[afterOpen] != "$",
        let closeRange = findClosingDoubleDollar(in: input[...], from: afterOpen)
      else {
        return nil
      }
      let inner = String(input[afterOpen..<closeRange.lowerBound])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !inner.isEmpty else { return nil }
      return PatternTokenizer.MatchResult(
        endIndex: closeRange.upperBound,
        capturedContent: inner
      )
    }
    if segment.hasPrefix("\\[") {
      let afterOpen = input.index(index, offsetBy: 2)
      guard afterOpen < input.endIndex,
        let closeRange = findUnescapedSequence("\\]", in: input[...], from: afterOpen)
      else {
        return nil
      }
      let inner = String(input[afterOpen..<closeRange.lowerBound])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !inner.isEmpty else { return nil }
      return PatternTokenizer.MatchResult(
        endIndex: closeRange.upperBound,
        capturedContent: inner
      )
    }
    return nil
  }

  static func matchInlineToken(
    in input: String,
    at index: String.Index
  ) -> PatternTokenizer.MatchResult? {
    let segment = input[index...]
    if segment.hasPrefix("\\(") {
      let afterOpen = input.index(index, offsetBy: 2)
      guard afterOpen < input.endIndex,
        let closeRange = findUnescapedSequence("\\)", in: input[...], from: afterOpen)
      else {
        return nil
      }
      let inner = String(input[afterOpen..<closeRange.lowerBound])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      guard !inner.isEmpty else { return nil }
      return PatternTokenizer.MatchResult(
        endIndex: closeRange.upperBound,
        capturedContent: inner
      )
    }
    if input[index] == "$",
      let matched = matchInlineSingleDollar(in: input[...], at: index)
    {
      return PatternTokenizer.MatchResult(
        endIndex: matched.endIndex,
        capturedContent: matched.span.latex
      )
    }
    return nil
  }
}

extension AttributedString.Runs.Run {
  var isPreformatted: Bool {
    if self.inlinePresentationIntent?.isPreformatted ?? false {
      return true
    }
    if self.presentationIntent?.isPreformatted ?? false {
      return true
    }
    return false
  }
}

extension InlinePresentationIntent {
  fileprivate var isPreformatted: Bool {
    contains(.code) || contains(.inlineHTML) || contains(.blockHTML)
  }
}

extension PresentationIntent {
  fileprivate var isPreformatted: Bool {
    components.first?.kind.isPreformatted ?? false
  }
}

extension PresentationIntent.Kind {
  fileprivate var isPreformatted: Bool {
    switch self {
    case .codeBlock:
      return true
    default:
      return false
    }
  }
}
