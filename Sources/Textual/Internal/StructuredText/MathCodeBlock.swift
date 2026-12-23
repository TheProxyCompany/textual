import SwiftUI

extension StructuredText {
  struct MathCodeBlock: View {
    @Environment(\.paragraphStyle) private var paragraphStyle
    @Environment(\.mathProperties) private var mathProperties

    private let rawContent: AttributedSubstring
    private let attachmentContent: AttributedString?
    private let languageHint: String?
    private let indentationLevel: Int

    init(_ content: AttributedSubstring, languageHint: String? = "math") {
      self.rawContent = content
      self.languageHint = languageHint
      self.indentationLevel = content.presentationIntent?.indentationLevel ?? 0

      let latex = String(content.characters[...])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if let attachment = MathAttachment.validated(latex: latex, style: .block) {
        self.attachmentContent = AttributedString(
          "\u{FFFC}",
          attributes: AttributeContainer().attachment(.init(attachment))
        )
      } else {
        self.attachmentContent = nil
      }
    }

    var body: some View {
      if let attachmentContent {
        let configuration = BlockStyleConfiguration(
          label: .init(
            WithInlineStyle(attachmentContent) {
              TextFragment($0)
            }
          ),
          indentationLevel: indentationLevel
        )
        let resolvedStyle = paragraphStyle.resolve(configuration: configuration)

        AnyView(resolvedStyle)
          .layoutValue(key: BlockAlignmentKey.self, value: mathProperties.textAlignment)
      } else {
        CodeBlock(rawContent, languageHint: languageHint)
      }
    }
  }
}
