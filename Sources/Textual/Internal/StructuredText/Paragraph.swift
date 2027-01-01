import SwiftUI

extension StructuredText {
  struct Paragraph: View {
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
      EquatableInlineLabel(content: content)
        .equatable()
    }

    private var indentationLevel: Int {
      content.presentationIntent?.indentationLevel ?? 0
    }
  }
}

extension StructuredText {
  /// Memoizes inline style resolution and `Text` fragment assembly across parent updates
  /// (such as token streaming) while sitting strictly inside `configuration.label` so
  /// outer style traits (`BlockSpacingKey`, `BlockAlignmentKey`) propagate to `BlockVStack`.
  struct EquatableInlineLabel: View, Equatable {
    let content: AttributedSubstring

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
      lhs.content == rhs.content
    }

    var body: some View {
      WithInlineStyle(AttributedString(content)) {
        TextFragment($0)
      }
    }
  }
}
