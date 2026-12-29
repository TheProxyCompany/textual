import Foundation

/// A ``MarkupParser`` implementation backed by Foundation’s Markdown support.
///
/// This parser leverages Foundation’s Markdown support and preserves structure via
/// presentation intents.
///
/// This parser can process its output to expand custom emoji and math expressions into
/// inline attachments.
public struct AttributedStringMarkdownParser: MarkupParser, Sendable {
  private let baseURL: URL?
  private let options: AttributedString.MarkdownParsingOptions
  private let mathEnabled: Bool
  private let processor: PatternProcessor

  public nonisolated init(
    baseURL: URL?,
    options: AttributedString.MarkdownParsingOptions = .init(),
    syntaxExtensions: [SyntaxExtension] = []
  ) {
    self.baseURL = baseURL
    self.options = options
    self.mathEnabled = syntaxExtensions.contains(where: \.isMath)
    self.processor = PatternProcessor(
      syntaxExtensions: syntaxExtensions.filter { !$0.isMath }
    )
  }

  public func attributedString(for input: String) throws -> AttributedString {
    try parse(input)
  }

  /// Applies compact preview formatting only to prose, after protecting formulas.
  public nonisolated func parse(
    _ input: String, preparingProse: (String) -> String = { $0 }
  ) throws -> AttributedString {
    let inlineOnly = options.interpretedSyntax != .full
    let extraction: MarkdownMathPreprocessor.Extraction
    if mathEnabled {
      extraction = MarkdownMathPreprocessor.extract(from: input, inlineOnly: inlineOnly)
    } else {
      extraction = .init(markdown: input, spans: [])
    }

    var parsed = try AttributedString(
      markdown: Self.neutralizeSingleTildes(preparingProse(extraction.markdown), inlineOnly: inlineOnly),
      including: \.textual,
      options: options,
      baseURL: baseURL
    )

    if !extraction.spans.isEmpty {
      parsed = MarkdownMathPreprocessor.expand(parsed, extraction: extraction)
    }

    return try processor.expand(parsed)
  }
}

extension MarkupParser where Self == AttributedStringMarkdownParser {
  /// Creates a Markdown parser configured for inline-only syntax.
  public nonisolated static func inlineMarkdown(
    baseURL: URL? = nil,
    syntaxExtensions: [AttributedStringMarkdownParser.SyntaxExtension] = [.math]
  ) -> Self {
    .init(
      baseURL: baseURL,
      options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace),
      syntaxExtensions: syntaxExtensions
    )
  }

  /// Creates a Markdown parser configured for full-document syntax.
  public nonisolated static func markdown(
    baseURL: URL? = nil,
    syntaxExtensions: [AttributedStringMarkdownParser.SyntaxExtension] = [.math]
  ) -> Self {
    .init(
      baseURL: baseURL,
      syntaxExtensions: syntaxExtensions
    )
  }
}
