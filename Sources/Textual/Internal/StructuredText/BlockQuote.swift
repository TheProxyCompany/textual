import SwiftUI

extension StructuredText {
  struct BlockQuote: View {
    @Environment(\.blockQuoteStyle) private var blockQuoteStyle

    private let intent: PresentationIntent.IntentType?
    private let content: AttributedSubstring

    init(intent: PresentationIntent.IntentType?, content: AttributedSubstring) {
      self.intent = intent
      self.content = content
    }

    var body: some View {
      let configuration = BlockStyleConfiguration(
        label: .init(
          BlockContent(
            parent: intent,
            content: content
          )
          .frame(maxWidth: .infinity, alignment: .leading)
          .environment(\.isInsideBlockQuote, true)
          // Keep the selection highlight inside the quote, whatever the style insets it by
          .background(
            GeometryReader { geometry in
              Color.clear
                .preference(
                  key: TextInteractionFramesKey.self,
                  value: .init(containers: [geometry.frame(in: .textContainer)])
                )
            }
          )
        ),
        indentationLevel: indentationLevel
      )
      let resolvedStyle = blockQuoteStyle.resolve(configuration: configuration)

      AnyView(resolvedStyle)
    }

    private var indentationLevel: Int {
      content.runs.first?.presentationIntent?.indentationLevel ?? 0
    }
  }
}

extension EnvironmentValues {
  @Entry var isInsideBlockQuote = false
}
