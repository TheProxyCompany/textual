import Foundation

// MARK: - Overview
//
// `MarkdownStrongNormalizer` repairs intra-line spaced strong delimiters (`** text**`,
// `**text **`, `** text **`) into CommonMark-valid `**text**` prior to parsing.
//
// CommonMark requires an opening `**` delimiter run to be left-flanking (not followed by
// whitespace) and a closing `**` delimiter run to be right-flanking (not preceded by
// whitespace). Language models occasionally emit a space immediately inside `**`, causing
// `AttributedString(markdown:)` to leave literal `**` characters on screen.
//
// This pass tracks delimiter parity along each non-code line so adjacent spans such as
// `**first** and **second**` never pair the closing `**` of the first span with the opening
// `**` of the second. Fenced code blocks (` ``` ` / `~~~`), indented code blocks, inline code
// spans, autolinks, thematic breaks (`* * *`, `** **`), unordered list markers (`* item`),
// math spans (`$...$`, `$$...$$`), escaped delimiters (`\**`), and streaming/unclosed trailing
// `**` runs remain untouched.

enum MarkdownStrongNormalizer {
  static func normalize(_ input: String, inlineOnly: Bool = false) -> String {
    guard input.contains("**") else {
      return input
    }

    if inlineOnly {
      let lines = input.split(
        omittingEmptySubsequences: false,
        whereSeparator: \.isNewline
      )
      guard lines.count > 1 else {
        return normalizeInlineLine(input[...])
      }
      return rewritePreservingLineEndings(in: input) { line in
        normalizeInlineLine(line)
      }
    }

    var activeFenceChar: Character?
    var activeFenceLength = 0
    var activeListIndent = 0
    var previousLineWasBlankOrIndentedCode = true

    return rewritePreservingLineEndings(in: input) { rawLine in
      let stripped = stripBlockQuotePrefixes(from: rawLine)
      let content = stripped.content
      let leadingSpaces = leadingIndentWidth(in: content)
      let isBlank = content.allSatisfy(\.isHorizontalSpace)

      if let fenceChar = activeFenceChar {
        if isClosingFence(content, char: fenceChar, minLength: activeFenceLength) {
          activeFenceChar = nil
          activeFenceLength = 0
        }
        return String(rawLine)
      }

      if isBlank {
        previousLineWasBlankOrIndentedCode = true
        return String(rawLine)
      }

      if let markerWidth = parseListMarkerWidth(content, maxLeadingSpaces: 3) {
        activeListIndent = leadingSpaces + markerWidth
      } else if leadingSpaces == 0 {
        activeListIndent = 0
      }

      if let fence = parseOpeningFence(content, maxIndent: max(3, activeListIndent + 3)) {
        activeFenceChar = fence.char
        activeFenceLength = fence.length
        previousLineWasBlankOrIndentedCode = false
        return String(rawLine)
      }

      let codeIndentThreshold = activeListIndent > 0 ? activeListIndent + 4 : 4
      if previousLineWasBlankOrIndentedCode && leadingSpaces >= codeIndentThreshold {
        previousLineWasBlankOrIndentedCode = true
        return String(rawLine)
      }
      previousLineWasBlankOrIndentedCode = false

      if isThematicBreak(content) {
        return String(rawLine)
      }

      guard content.contains("**") else {
        return String(rawLine)
      }

      return stripped.prefix + normalizeInlineLine(content)
    }
  }

  // MARK: - Line-ending-preserving line walker

  private static func rewritePreservingLineEndings(
    in input: String,
    transform: (Substring) -> String
  ) -> String {
    var result = ""
    result.reserveCapacity(input.utf8.count)

    var cursor = input.startIndex
    while cursor < input.endIndex {
      var lineEnd = cursor
      while lineEnd < input.endIndex, input[lineEnd] != "\n", input[lineEnd] != "\r" {
        lineEnd = input.index(after: lineEnd)
      }

      result.append(transform(input[cursor..<lineEnd]))

      if lineEnd < input.endIndex {
        let breakStart = lineEnd
        if input[lineEnd] == "\r" {
          lineEnd = input.index(after: lineEnd)
          if lineEnd < input.endIndex, input[lineEnd] == "\n" {
            lineEnd = input.index(after: lineEnd)
          }
        } else {
          lineEnd = input.index(after: lineEnd)
        }
        result.append(contentsOf: input[breakStart..<lineEnd])
      }

      cursor = lineEnd
    }

    return result
  }

  // MARK: - Block structure helpers

  private struct StrippedBlockQuote {
    let prefix: String
    let content: Substring
  }

  private static func stripBlockQuotePrefixes(from line: Substring) -> StrippedBlockQuote {
    var cursor = line.startIndex
    while cursor < line.endIndex {
      var scan = cursor
      var spaces = 0
      while scan < line.endIndex, line[scan] == " ", spaces < 3 {
        scan = line.index(after: scan)
        spaces += 1
      }
      if scan < line.endIndex, line[scan] == ">" {
        cursor = line.index(after: scan)
        if cursor < line.endIndex, line[cursor] == " " {
          cursor = line.index(after: cursor)
        }
      } else {
        break
      }
    }

    return StrippedBlockQuote(
      prefix: String(line[..<cursor]),
      content: line[cursor...]
    )
  }

  private static func leadingIndentWidth(in content: Substring) -> Int {
    var width = 0
    for ch in content {
      if ch == " " {
        width += 1
      } else if ch == "\t" {
        width += 4 - (width % 4)
      } else {
        break
      }
    }
    return width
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
      if afterMarker < content.endIndex, content[afterMarker].isHorizontalSpace {
        return 2
      }
      return nil
    }

    if first.isASCII, first.isNumber {
      var digitScan = idx
      var digits = 0
      while digitScan < content.endIndex, content[digitScan].isASCII, content[digitScan].isNumber {
        digits += 1
        if digits > 9 { return nil }
        digitScan = content.index(after: digitScan)
      }
      if digitScan < content.endIndex, content[digitScan] == "." || content[digitScan] == ")" {
        let afterPunct = content.index(after: digitScan)
        if afterPunct < content.endIndex, content[afterPunct].isHorizontalSpace {
          return digits + 2
        }
      }
    }

    return nil
  }

  private static func parseOpeningFence(
    _ content: Substring,
    maxIndent: Int
  ) -> (char: Character, length: Int)? {
    let trimmed = content.drop(while: { $0 == " " })
    guard content.distance(from: content.startIndex, to: trimmed.startIndex) <= maxIndent,
      let first = trimmed.first,
      first == "`" || first == "~"
    else {
      return nil
    }
    let run = trimmed.prefix(while: { $0 == first })
    guard run.count >= 3 else { return nil }
    let rest = trimmed.dropFirst(run.count)
    if first == "`" && rest.contains("`") {
      return nil
    }
    return (first, run.count)
  }

  private static func isClosingFence(
    _ content: Substring,
    char: Character,
    minLength: Int
  ) -> Bool {
    let trimmed = content.drop(while: { $0 == " " })
    guard content.distance(from: content.startIndex, to: trimmed.startIndex) <= 3 else {
      return false
    }
    let run = trimmed.prefix(while: { $0 == char })
    guard run.count >= minLength else { return false }
    return trimmed.dropFirst(run.count).allSatisfy(\.isHorizontalSpace)
  }

  private static func isThematicBreak(_ content: Substring) -> Bool {
    var idx = content.startIndex
    var leadingSpaces = 0
    while idx < content.endIndex, content[idx] == " " {
      leadingSpaces += 1
      if leadingSpaces > 3 { return false }
      idx = content.index(after: idx)
    }
    guard idx < content.endIndex else { return false }
    let marker = content[idx]
    guard marker == "*" || marker == "-" || marker == "_" else { return false }

    var count = 0
    while idx < content.endIndex {
      let ch = content[idx]
      if ch == marker {
        count += 1
      } else if !ch.isHorizontalSpace {
        return false
      }
      idx = content.index(after: idx)
    }
    return count >= 3
  }

  // MARK: - Inline delimiter-parity normalizer

  private struct DelimiterCandidate {
    let range: Range<String.Index>
    let prevChar: Character?
    let nextChar: Character?
    let precededBySpace: Bool
    let followedBySpace: Bool
    let isCommonMarkLeftFlanking: Bool
    let isCommonMarkRightFlanking: Bool
  }

  private struct PairedModification {
    let openDelimiter: Range<String.Index>
    let removeAfterOpen: Range<String.Index>?
    let insertSpaceBeforeOpen: Bool
    let closeDelimiter: Range<String.Index>
    let removeBeforeClose: Range<String.Index>?
    let insertSpaceAfterClose: Bool
  }

  private static func normalizeInlineLine(_ line: Substring) -> String {
    guard line.contains("**") else {
      return String(line)
    }

    let protectedRanges = collectProtectedInlineRanges(in: line)
    let candidates = collectDoubleAsteriskCandidates(in: line, protectedRanges: protectedRanges)
    guard candidates.count >= 2 else {
      return String(line)
    }

    var modifications: [PairedModification] = []
    var openCandidateIndex: Int?

    for idx in candidates.indices {
      let candidate = candidates[idx]

      if let openIdx = openCandidateIndex {
        let opener = candidates[openIdx]

        // Closing delimiter must have non-whitespace content between opener and closer.
        let innerStart = opener.range.upperBound
        let innerEnd = candidate.range.lowerBound
        let innerSlice = line[innerStart..<innerEnd]
        if innerSlice.allSatisfy(\.isHorizontalSpace) {
          openCandidateIndex =
            canOpenStrongSpan(at: idx, candidates: candidates, in: line) ? idx : nil
          continue
        }

        // Reject binary exponent/operator expressions such as `2 ** 3 ** 4` where both sides
        // of the opener and closer are spaces and the inner content is numeric/operator tokens.
        if opener.precededBySpace && opener.followedBySpace
          && candidate.precededBySpace && candidate.followedBySpace
          && looksLikeBinaryExponentExpression(line: line, opener: opener, closer: candidate)
        {
          openCandidateIndex = nil
          continue
        }

        let needsOpenTrim = opener.followedBySpace
        let needsCloseTrim = candidate.precededBySpace

        if needsOpenTrim || needsCloseTrim {
          var removeAfterOpen: Range<String.Index>?
          if needsOpenTrim {
            var trimEnd = opener.range.upperBound
            while trimEnd < innerEnd, line[trimEnd].isHorizontalSpace {
              trimEnd = line.index(after: trimEnd)
            }
            if trimEnd > opener.range.upperBound {
              removeAfterOpen = opener.range.upperBound..<trimEnd
            }
          }

          var removeBeforeClose: Range<String.Index>?
          if needsCloseTrim {
            var trimStart = innerEnd
            let lowerLimit = removeAfterOpen?.upperBound ?? innerStart
            while trimStart > lowerLimit {
              let prev = line.index(before: trimStart)
              if line[prev].isHorizontalSpace {
                trimStart = prev
              } else {
                break
              }
            }
            if trimStart < innerEnd {
              removeBeforeClose = trimStart..<innerEnd
            }
          }

          let firstInnerIndex = removeAfterOpen?.upperBound ?? innerStart
          let lastInnerEndIndex = removeBeforeClose?.lowerBound ?? innerEnd

          if firstInnerIndex < lastInnerEndIndex {
            let firstInnerChar = line[firstInnerIndex]
            let lastInnerChar = line[line.index(before: lastInnerEndIndex)]

            // CommonMark rule 2: if inner text begins with punctuation (e.g. `word**"quoted"**`),
            // an opening `**` is only left-flanking if preceded by whitespace or punctuation.
            let insertSpaceBeforeOpen: Bool
            if needsOpenTrim,
              firstInnerChar.isMarkdownPunctuation,
              let beforeOpen = opener.prevChar,
              !beforeOpen.isWhitespace,
              !beforeOpen.isMarkdownPunctuation
            {
              insertSpaceBeforeOpen = true
            } else {
              insertSpaceBeforeOpen = false
            }

            // CommonMark rule 4: if inner text ends with punctuation (e.g. `**bold:**text`),
            // a closing `**` is only right-flanking if followed by whitespace or punctuation.
            let insertSpaceAfterClose: Bool
            if needsOpenTrim || needsCloseTrim,
              lastInnerChar.isMarkdownPunctuation,
              let afterClose = candidate.nextChar,
              !afterClose.isWhitespace,
              !afterClose.isMarkdownPunctuation
            {
              insertSpaceAfterClose = true
            } else {
              insertSpaceAfterClose = false
            }

            modifications.append(
              PairedModification(
                openDelimiter: opener.range,
                removeAfterOpen: removeAfterOpen,
                insertSpaceBeforeOpen: insertSpaceBeforeOpen,
                closeDelimiter: candidate.range,
                removeBeforeClose: removeBeforeClose,
                insertSpaceAfterClose: insertSpaceAfterClose
              )
            )
          }
        }

        openCandidateIndex = nil
      } else {
        if canOpenStrongSpan(at: idx, candidates: candidates, in: line) {
          openCandidateIndex = idx
        }
      }
    }

    guard !modifications.isEmpty else {
      return String(line)
    }

    var output = ""
    output.reserveCapacity(line.utf8.count + modifications.count * 2)
    var cursor = line.startIndex

    for mod in modifications {
      if cursor < mod.openDelimiter.lowerBound {
        output.append(contentsOf: line[cursor..<mod.openDelimiter.lowerBound])
      }
      if mod.insertSpaceBeforeOpen {
        output.append(" ")
      }
      output.append(contentsOf: line[mod.openDelimiter])

      let afterOpen = mod.removeAfterOpen?.upperBound ?? mod.openDelimiter.upperBound
      let beforeClose = mod.removeBeforeClose?.lowerBound ?? mod.closeDelimiter.lowerBound
      if afterOpen < beforeClose {
        output.append(contentsOf: line[afterOpen..<beforeClose])
      }

      output.append(contentsOf: line[mod.closeDelimiter])
      if mod.insertSpaceAfterClose {
        output.append(" ")
      }
      cursor = mod.closeDelimiter.upperBound
    }

    if cursor < line.endIndex {
      output.append(contentsOf: line[cursor..<line.endIndex])
    }

    return output
  }

  private static func canOpenStrongSpan(
    at index: Int,
    candidates: [DelimiterCandidate],
    in line: Substring
  ) -> Bool {
    let candidate = candidates[index]
    guard candidate.range.upperBound < line.endIndex else {
      return false
    }

    // Standard CommonMark left-flanking `**` (e.g. `**first**`, `**first **`, `word**bold**`).
    if candidate.isCommonMarkLeftFlanking {
      return true
    }

    guard candidate.followedBySpace else {
      return false
    }

    // If `candidate` is already right-flanking (e.g. `word** `), only allow it to open a spaced
    // strong span (`word** "quoted"**`) when the very next candidate is a right-flanking closer
    // (`"quoted"**`). Otherwise `not bold** and ** text **` leaves the orphan closer untouched
    // so the real spaced opener pairs cleanly.
    if candidate.isCommonMarkRightFlanking {
      guard index + 1 < candidates.count else {
        return false
      }
      let nextCandidate = candidates[index + 1]
      if !nextCandidate.isCommonMarkRightFlanking {
        return false
      }
    }

    var scan = candidate.range.upperBound
    while scan < line.endIndex, line[scan].isHorizontalSpace {
      scan = line.index(after: scan)
    }
    return scan < line.endIndex
  }

  private static func looksLikeBinaryExponentExpression(
    line: Substring,
    opener: DelimiterCandidate,
    closer: DelimiterCandidate
  ) -> Bool {
    guard let prevIdx = findPreviousNonSpaceIndex(in: line, before: opener.range.lowerBound),
      let nextIdx = findNextNonSpaceIndex(in: line, from: closer.range.upperBound)
    else {
      return false
    }
    let prev = line[prevIdx]
    let next = line[nextIdx]
    guard prev.isNumber || prev == ")" || prev == "]",
      next.isNumber || next == "(" || next == "-" || next == "+"
    else {
      return false
    }
    let inner = line[opener.range.upperBound..<closer.range.lowerBound]
      .trimmingCharacters(in: .whitespaces)
    guard !inner.isEmpty else { return false }
    return inner.allSatisfy { ch in
      ch.isNumber || ch == "." || ch == "+" || ch == "-" || ch == "(" || ch == ")" || ch == " "
    }
  }

  private static func findPreviousNonSpaceIndex(
    in line: Substring,
    before index: String.Index
  ) -> String.Index? {
    var cursor = index
    while cursor > line.startIndex {
      cursor = line.index(before: cursor)
      if !line[cursor].isHorizontalSpace {
        return cursor
      }
    }
    return nil
  }

  private static func findNextNonSpaceIndex(
    in line: Substring,
    from index: String.Index
  ) -> String.Index? {
    var cursor = index
    while cursor < line.endIndex {
      if !line[cursor].isHorizontalSpace {
        return cursor
      }
      cursor = line.index(after: cursor)
    }
    return nil
  }

  // MARK: - Protected inline span & delimiter scanning

  private static func collectProtectedInlineRanges(in line: Substring) -> [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    var cursor = line.startIndex

    while cursor < line.endIndex {
      let ch = line[cursor]

      // Backslash escape: if escaping `*`, protect the entire contiguous asterisk run (`\**` or `\***`)
      // so CommonMark's literal asterisk run is never split into an unescaped delimiter.
      if ch == "\\" {
        let next = line.index(after: cursor)
        guard next < line.endIndex else {
          cursor = next
          continue
        }
        if line[next] == "*" {
          var starEnd = line.index(after: next)
          while starEnd < line.endIndex, line[starEnd] == "*" {
            starEnd = line.index(after: starEnd)
          }
          ranges.append(cursor..<starEnd)
          cursor = starEnd
          continue
        }
        let afterEscaped = line.index(after: next)
        ranges.append(cursor..<afterEscaped)
        cursor = afterEscaped
        continue
      }

      // Inline code spans (`` `...` `` with exact backtick run matching)
      if ch == "`" {
        var tickEnd = cursor
        while tickEnd < line.endIndex, line[tickEnd] == "`" {
          tickEnd = line.index(after: tickEnd)
        }
        let tickCount = line.distance(from: cursor, to: tickEnd)
        if let closeEnd = findClosingBacktickRun(ofLength: tickCount, in: line, from: tickEnd) {
          ranges.append(cursor..<closeEnd)
          cursor = closeEnd
          continue
        }
        ranges.append(cursor..<tickEnd)
        cursor = tickEnd
        continue
      }

      // Autolinks / inline HTML tags (`<https://...>`, `<tag>`)
      if ch == "<", let angleEnd = scanAngleBracketSpan(in: line, from: cursor) {
        ranges.append(cursor..<angleEnd)
        cursor = angleEnd
        continue
      }

      // Markdown link / image destination `(url "title")` after `]`
      if ch == "]",
        let destRange = scanLinkDestination(in: line, afterCloseBracket: cursor)
      {
        ranges.append(destRange)
        cursor = destRange.upperBound
        continue
      }

      // Inline math (`$$...$$` or `$...$`) so math operators inside TeX stay untouched
      if ch == "$", let mathEnd = scanMathSpan(in: line, from: cursor) {
        ranges.append(cursor..<mathEnd)
        cursor = mathEnd
        continue
      }

      cursor = line.index(after: cursor)
    }

    return ranges
  }

  private static func collectDoubleAsteriskCandidates(
    in line: Substring,
    protectedRanges: [Range<String.Index>]
  ) -> [DelimiterCandidate] {
    var candidates: [DelimiterCandidate] = []
    var protectedIdx = 0
    var cursor = line.startIndex

    while cursor < line.endIndex {
      while protectedIdx < protectedRanges.count,
        protectedRanges[protectedIdx].upperBound <= cursor
      {
        protectedIdx += 1
      }
      if protectedIdx < protectedRanges.count,
        protectedRanges[protectedIdx].contains(cursor)
      {
        cursor = protectedRanges[protectedIdx].upperBound
        continue
      }

      if line[cursor] == "*" {
        var runEnd = cursor
        while runEnd < line.endIndex, line[runEnd] == "*" {
          if protectedIdx < protectedRanges.count,
            protectedRanges[protectedIdx].contains(runEnd)
          {
            break
          }
          runEnd = line.index(after: runEnd)
        }

        let runLength = line.distance(from: cursor, to: runEnd)
        // Match exact `**` delimiter runs (leave single `*` bullets/italics and `***` bold-italic alone).
        if runLength == 2 {
          let prevChar: Character? =
            cursor > line.startIndex ? line[line.index(before: cursor)] : nil
          let nextChar: Character? =
            runEnd < line.endIndex ? line[runEnd] : nil

          let precededBySpace = prevChar?.isWhitespace ?? true
          let followedBySpace = nextChar?.isWhitespace ?? true
          let precededByPunct = prevChar?.isMarkdownPunctuation ?? false
          let followedByPunct = nextChar?.isMarkdownPunctuation ?? false

          let isLeftFlanking =
            !followedBySpace
            && (!followedByPunct || precededBySpace || precededByPunct)
          let isRightFlanking =
            !precededBySpace
            && (!precededByPunct || followedBySpace || followedByPunct)

          candidates.append(
            DelimiterCandidate(
              range: cursor..<runEnd,
              prevChar: prevChar,
              nextChar: nextChar,
              precededBySpace: prevChar?.isHorizontalSpace ?? false,
              followedBySpace: nextChar?.isHorizontalSpace ?? false,
              isCommonMarkLeftFlanking: isLeftFlanking,
              isCommonMarkRightFlanking: isRightFlanking
            )
          )
        }

        cursor = runEnd
        continue
      }

      cursor = line.index(after: cursor)
    }

    return candidates
  }

  private static func findClosingBacktickRun(
    ofLength length: Int,
    in line: Substring,
    from start: String.Index
  ) -> String.Index? {
    var cursor = start
    while cursor < line.endIndex {
      if line[cursor] == "`" {
        var end = cursor
        while end < line.endIndex, line[end] == "`" {
          end = line.index(after: end)
        }
        if line.distance(from: cursor, to: end) == length {
          return end
        }
        cursor = end
      } else {
        cursor = line.index(after: cursor)
      }
    }
    return nil
  }

  private static func scanAngleBracketSpan(
    in line: Substring,
    from start: String.Index
  ) -> String.Index? {
    let afterOpen = line.index(after: start)
    guard afterOpen < line.endIndex else { return nil }
    let first = line[afterOpen]
    guard first.isASCII, first.isLetter || first == "/" || first == "!" else {
      return nil
    }
    var scan = afterOpen
    while scan < line.endIndex {
      let ch = line[scan]
      if ch == ">" {
        return line.index(after: scan)
      }
      if ch == "<" {
        return nil
      }
      scan = line.index(after: scan)
    }
    return nil
  }

  private static func scanLinkDestination(
    in line: Substring,
    afterCloseBracket bracketIndex: String.Index
  ) -> Range<String.Index>? {
    let openParen = line.index(after: bracketIndex)
    guard openParen < line.endIndex, line[openParen] == "(" else {
      return nil
    }
    var scan = line.index(after: openParen)
    var depth = 1
    while scan < line.endIndex {
      let ch = line[scan]
      if ch == "\\" {
        let next = line.index(after: scan)
        scan = next < line.endIndex ? line.index(after: next) : next
        continue
      }
      if ch == "(" {
        depth += 1
      } else if ch == ")" {
        depth -= 1
        if depth == 0 {
          return openParen..<line.index(after: scan)
        }
      }
      scan = line.index(after: scan)
    }
    return nil
  }

  private static func scanMathSpan(
    in line: Substring,
    from start: String.Index
  ) -> String.Index? {
    let afterFirst = line.index(after: start)
    guard afterFirst < line.endIndex else { return nil }

    if line[afterFirst] == "$" {
      let contentStart = line.index(after: afterFirst)
      guard contentStart < line.endIndex, line[contentStart] != "$" else { return nil }
      var scan = contentStart
      while scan < line.endIndex {
        if line[scan] == "\\" {
          let next = line.index(after: scan)
          scan = next < line.endIndex ? line.index(after: next) : next
          continue
        }
        if line[scan] == "$" {
          let second = line.index(after: scan)
          if second < line.endIndex, line[second] == "$" {
            return line.index(after: second)
          }
        }
        scan = line.index(after: scan)
      }
      return nil
    }

    let firstInner = line[afterFirst]
    guard !firstInner.isHorizontalSpace else { return nil }
    var scan = afterFirst
    while scan < line.endIndex {
      let ch = line[scan]
      if ch == "`" { return nil }
      if ch == "\\" {
        let next = line.index(after: scan)
        scan = next < line.endIndex ? line.index(after: next) : next
        continue
      }
      if ch == "$" {
        let beforeClose = line[line.index(before: scan)]
        if beforeClose.isHorizontalSpace { return nil }
        let afterClose = line.index(after: scan)
        if afterClose < line.endIndex {
          let nextCh = line[afterClose]
          if nextCh == "$" || (nextCh.isASCII && (nextCh.isNumber || nextCh.isLetter)) {
            return nil
          }
        }
        let inner = line[afterFirst..<scan]
        if let first = inner.first, first.isASCII, first.isNumber, inner.contains(" ") {
          return nil
        }
        return afterClose
      }
      scan = line.index(after: scan)
    }
    return nil
  }
}

extension Character {
  fileprivate var isHorizontalSpace: Bool {
    if self == " " || self == "\t" {
      return true
    }
    guard !isASCII else { return false }
    return unicodeScalars.allSatisfy { scalar in
      scalar.properties.generalCategory == .spaceSeparator
    }
  }

  fileprivate var isMarkdownPunctuation: Bool {
    unicodeScalars.first.map { scalar in
      CharacterSet.punctuationCharacters.contains(scalar)
        || CharacterSet.symbols.contains(scalar)
    } ?? false
  }
}
