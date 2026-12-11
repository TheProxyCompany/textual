import SwiftUI

extension StructuredText {
  /// The default block quote style used by ``StructuredText/DefaultStyle``.
  public struct DefaultBlockQuoteStyle: BlockQuoteStyle {
    private let backgroundColor: DynamicColor
    private let borderColor: DynamicColor

    /// Creates a block quote style with a background and a border.
    ///
    /// Use a translucent background. The selection highlight is drawn behind the text, so an
    /// opaque background hides it.
    public init(backgroundColor: DynamicColor, borderColor: DynamicColor) {
      self.backgroundColor = backgroundColor
      self.borderColor = borderColor
    }

    public func makeBody(configuration: Configuration) -> some View {
      Quote(
        label: configuration.label,
        backgroundColor: backgroundColor,
        borderColor: borderColor
      )
    }
  }

  private struct Quote: View {
    @Environment(\.isInsideBlockQuote) private var isNested

    let label: BlockStyleConfiguration.Label
    let backgroundColor: DynamicColor
    let borderColor: DynamicColor

    var body: some View {
      // A nested quote sits inside the padding of its parent: a smaller radius keeps the corners
      // concentric, and it takes no border of its own so borders never stack.
      let shape = RoundedRectangle(cornerRadius: isNested ? 4 : 6, style: .continuous)

      label
        .frame(maxWidth: .infinity, alignment: .leading)
        .textual.lineSpacing(.fontScaled(0.471))
        .textual.padding(.fontScaled(0.941))
        .background {
          shape.fill(backgroundColor)
          if !isNested {
            shape.strokeBorder(borderColor, lineWidth: 1)
          }
        }
    }
  }
}

extension StructuredText.BlockQuoteStyle where Self == StructuredText.DefaultBlockQuoteStyle {
  /// The default block quote style.
  public static var `default`: Self {
    .init(backgroundColor: .asideBackground, borderColor: .asideBorder)
  }
}

@available(tvOS, unavailable)
@available(watchOS, unavailable)
#Preview {
  StructuredText(
    markdown: """
      The sky above the port was the color of television, tuned to a dead channel.

      > Outside of a dog, a book is man's best friend. Inside of a dog it's too dark to read.

      It was a bright cold day in April, and the clocks were striking thirteen.
      """
  )
  .padding()
  .textual.textSelection(.enabled)
}
