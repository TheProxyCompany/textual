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
    var markdown: String
    var spans: [Span] = []
    private(set) var prefix = ""

    mutating func store(_ span: Span) -> String {
      // Literal characters, decoded entities and percent-encoded URLs can all contain private scalars.
      if spans.isEmpty { prefix = "\u{E000}" + UUID().uuidString }
      spans.append(span)
      return "\(prefix)\(spans.count - 1)\u{E001}"
    }
  }

  static func containsCandidateSyntax(in input: String) -> Bool {
    input.utf8.contains { $0 == UInt8(ascii: "$") || $0 == UInt8(ascii: "\\") }
      || input.contains("```") || input.contains("~~~")
  }

  static func extract(from input: String, inlineOnly: Bool) -> Extraction {
    guard containsCandidateSyntax(in: input) else {
      return Extraction(markdown: input, spans: [])
    }

    var extraction = Extraction(markdown: input)
    if inlineOnly && !input.contains("\n") && !input.contains("\r\n") {
      extraction.markdown = rewriteInlineSegment(input[...], extraction: &extraction)
      return extraction
    }

    let normalized = input.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)

    var outLines: [String] = []
    outLines.reserveCapacity(lines.count)

    var lineIndex = 0
    var activeFenceChar: Character?
    var activeFenceLength = 0
    var activeListIndent = 0
    var previousLineWasBlankOrIndentedCode = true

    scan: while lineIndex < lines.count {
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

      let listMarkerWidth = parseListMarkerWidth(stripped.content, maxLeadingSpaces: 3)
      if let listMarkerWidth {
        activeListIndent = leadingSpaces + listMarkerWidth
      } else if leadingSpaces == 0 {
        activeListIndent = 0
      }

      let listWidth = listMarkerWidth == nil ? 0 : activeListIndent
      let prefix = stripped.prefix + stripped.content.prefix(listWidth)
      let item = stripped.content.dropFirst(listWidth)
      if let fence = parseOpeningFence(item, maxIndent: listWidth > 0 ? 3 : activeListIndent + 3) {
        if inlineOnly && fence.isMath {
          var end = lineIndex + 1
          var body: [String] = []
          while end < lines.count {
            let part = stripBlockPrefixes(from: lines[end], limit: stripped.quoteDepth)
            if part.quoteDepth != stripped.quoteDepth { break }
            if isClosingFence(part.content, char: fence.char, minLength: fence.length) {
              let raw =
                item + "\n" + lines[(lineIndex + 1)...end].joined(separator: "\n")
              let token = extraction.store(
                Span(style: .inline, latex: body.joined(separator: "\n"), rawSource: String(raw)))
              outLines.append(prefix + token)
              lineIndex = end + 1
              continue scan
            }
            body.append(String(part.content))
            end += 1
          }
        }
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

      let block =
        parseSingleLineStandaloneDisplayMath(item).map {
          (span: $0, endLine: lineIndex)
        }
        ?? parseMultiLineDisplayBlock(
          lines: lines, from: lineIndex, opening: item, quoteDepth: stripped.quoteDepth,
          maxFenceIndent: max(3, activeListIndent + 3)
        )
      if let block {
        let span = block.span
        let token = extraction.store(
          inlineOnly ? Span(style: .inline, latex: span.latex, rawSource: span.rawSource) : span)
        if !inlineOnly, listWidth == 0, let prev = outLines.last,
          !isEffectivelyBlank(prev, quoteDepth: stripped.quoteDepth)
        {
          outLines.append(blankLinePreservingQuotes(from: stripped.prefix))
        }
        outLines.append(prefix + String(item.prefix(while: { $0 == " " })) + token)
        lineIndex = block.endLine + 1
        if !inlineOnly, lineIndex < lines.count,
          !isEffectivelyBlank(String(lines[lineIndex]), quoteDepth: stripped.quoteDepth)
        {
          outLines.append(blankLinePreservingQuotes(from: stripped.prefix))
        }
        continue
      }

      let rewrittenContent = rewriteInlineSegment(stripped.content, extraction: &extraction)
      outLines.append(stripped.prefix + rewrittenContent)
      lineIndex += 1
    }

    extraction.markdown = outLines.joined(separator: "\n")
    return extraction
  }

  static func expand(_ attributedString: AttributedString, extraction: Extraction)
    -> AttributedString
  {
    let spans = extraction.spans
    guard !spans.isEmpty else {
      return attributedString
    }

    var output = AttributedString()

    for run in attributedString.runs {
      let runSlice = attributedString[run.range]
      var attributes = run.attributes

      if let link = attributes.link {
        let decoded = link.absoluteString.removingPercentEncoding ?? link.absoluteString
        let restored = restoreRawText(in: decoded, extraction: extraction)
        if restored != decoded, let updatedURL = URL(string: restored) {
          attributes.link = updatedURL
        }
      }

      if let imageURL = attributes.imageURL {
        let decoded = imageURL.absoluteString.removingPercentEncoding ?? imageURL.absoluteString
        let restored = restoreRawText(in: decoded, extraction: extraction)
        if restored != decoded, let updatedURL = URL(string: restored) {
          attributes.imageURL = updatedURL
        }
      }

      let text = String(runSlice.characters[...])
      guard text.contains(extraction.prefix) else {
        var copy = AttributedString(runSlice)
        copy.link = attributes.link
        copy.imageURL = attributes.imageURL
        output.append(copy)
        continue
      }

      if run.isPreformatted {
        let restored = restoreRawText(in: text, extraction: extraction)
        output.append(AttributedString(restored, attributes: attributes))
        continue
      }

      var cursor = text.startIndex
      while cursor < text.endIndex {
        guard let marker = text[cursor...].range(of: extraction.prefix) else {
          output.append(AttributedString(String(text[cursor...]), attributes: attributes))
          break
        }

        let open = marker.lowerBound
        if cursor < open {
          output.append(AttributedString(String(text[cursor..<open]), attributes: attributes))
        }

        let afterOpen = marker.upperBound
        if let close = text[afterOpen...].firstIndex(of: "\u{E001}"),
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
          output.append(AttributedString(extraction.prefix, attributes: attributes))
          cursor = afterOpen
        }
      }
    }

    return output
  }

  private static func restoreRawText(in text: String, extraction: Extraction) -> String {
    let spans = extraction.spans
    guard text.contains(extraction.prefix) else {
      return text
    }

    var result = ""
    result.reserveCapacity(text.count)
    var cursor = text.startIndex

    while cursor < text.endIndex {
      guard let marker = text[cursor...].range(of: extraction.prefix) else {
        result.append(contentsOf: text[cursor...])
        break
      }
      let open = marker.lowerBound
      if cursor < open {
        result.append(contentsOf: text[cursor..<open])
      }
      let afterOpen = marker.upperBound
      if let close = text[afterOpen...].firstIndex(of: "\u{E001}"),
        let spanIndex = Int(text[afterOpen..<close]),
        spans.indices.contains(spanIndex)
      {
        result.append(spans[spanIndex].rawSource)
        cursor = text.index(after: close)
      } else {
        result.append(extraction.prefix)
        cursor = afterOpen
      }
    }

    return result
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
