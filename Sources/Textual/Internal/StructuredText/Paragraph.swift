import SwiftUI

extension EnvironmentValues {
  /// Displays authored paragraph breaks on separate lines, as in a chat message.
  @Entry public var textualPreservesSoftBreaks = false
}

extension StructuredText {
  struct Paragraph: View {
    @Environment(\.textualPreservesSoftBreaks) private var preservesSoftBreaks
    @Environment(\.paragraphStyle) private var paragraphStyle

    private let content: AttributedSubstring

    init(_ content: AttributedSubstring) {
      self.content = content
    }

    var body: some View {
      let configuration = BlockStyleConfiguration(
        label: .init(label),
        indentationLevel: indentationLevel
      )
      let resolvedStyle = paragraphStyle.resolve(configuration: configuration)

      AnyView(resolvedStyle)
    }

    private var label: some View {
      WithInlineStyle(paragraphText) {
        TextFragment($0)
      }
    }

    private var paragraphText: AttributedString {
      guard preservesSoftBreaks else { return AttributedString(content) }
      var result = AttributedString()
      var start = content.startIndex
      for run in content.runs where run.inlinePresentationIntent?.contains(.softBreak) == true {
        result.append(AttributedString(content[start..<run.range.lowerBound]))
        var attributes = run.attributes
        attributes.inlinePresentationIntent?.remove(.softBreak)
        result.append(AttributedString("\n", attributes: attributes))
        start = run.range.upperBound
      }
      if start == content.startIndex { return AttributedString(content) }
      result.append(AttributedString(content[start...]))
      return result
    }

    private var indentationLevel: Int {
      content.presentationIntent?.indentationLevel ?? 0
    }
  }
}
