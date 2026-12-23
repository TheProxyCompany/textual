import SwiftUI
@_spi(Textual) private import SwiftUIMath

struct MathAttachment: Attachment {
  enum DisplayStyle: Sendable {
    case inline
    case block
  }

  /// Trailing overhang allowance (as a fraction of math font size) so right-leaning italic
  /// glyphs (`$P$`, `$f$`, `$V$`) are not clipped by CoreText advance-width bounds in `Canvas`.
  private static let trailingItalicAllowanceScale: CGFloat = 0.12

  var description: String {
    switch displayStyle {
    case .inline:
      return "$\(latex)$"
    case .block:
      return "$$\(latex)$$"
    }
  }

  var selectionStyle: AttachmentSelectionStyle {
    .text
  }

  let latex: String
  let displayStyle: DisplayStyle

  init(latex: String, style: DisplayStyle) {
    self.latex = latex
    self.displayStyle = style
  }

  /// Validates that SwiftUIMath can parse and typeset `latex` with non-empty bounds.
  /// Returns `nil` when `latex` is incomplete or invalid so callers fall back to readable text.
  static nonisolated func validated(latex: String, style: DisplayStyle) -> Self? {
    let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      return nil
    }
    let bounds = Math.typographicBounds(
      for: trimmed,
      fitting: .unspecified,
      font: .init(name: .latinModern, size: 16),
      style: .init(style)
    )
    guard bounds.width > 0, bounds.ascent + bounds.descent > 0 else {
      return nil
    }
    return Self(latex: trimmed, style: style)
  }

  var body: some View {
    MathView(latex: latex, style: displayStyle)
  }

  func baselineOffset(in environment: TextEnvironmentValues) -> CGFloat {
    -typographicBounds(in: environment).descent
  }

  func sizeThatFits(_ proposal: ProposedViewSize, in environment: TextEnvironmentValues) -> CGSize {
    let fontSize = FontScaled(environment.mathProperties.fontScale).resolve(in: environment)
    let allowance = ceil(fontSize * Self.trailingItalicAllowanceScale)
    let adjustedProposal = ProposedViewSize(
      width: proposal.width.map { max(0, $0 - allowance) },
      height: proposal.height
    )
    var size = typographicBounds(fitting: adjustedProposal, in: environment).size
    if size.width > 0 {
      size.width += allowance
    }
    return size
  }

  private func typographicBounds(
    fitting proposal: ProposedViewSize = .unspecified,
    in environment: TextEnvironmentValues
  ) -> Math.TypographicBounds {
    Math.typographicBounds(
      for: latex,
      fitting: proposal,
      font: .init(
        name: .init(environment.mathProperties.fontName),
        size: FontScaled(environment.mathProperties.fontScale).resolve(in: environment)
      ),
      style: .init(displayStyle)
    )
  }
}

private struct MathView: View {
  @Environment(\.textEnvironment) private var environment

  let latex: String
  let style: MathAttachment.DisplayStyle

  var body: some View {
    Math(latex)
      .mathFont(
        .init(
          name: .init(environment.mathProperties.fontName),
          size: FontScaled(environment.mathProperties.fontScale).resolve(in: environment)
        )
      )
      .mathTypesettingStyle(.init(style))
      .mathRenderingMode(.monochrome)
  }
}

extension Math.Font.Name {
  fileprivate init(_ fontName: MathProperties.FontName) {
    self.init(rawValue: fontName.rawValue)
  }
}

extension Math.TypesettingStyle {
  fileprivate init(_ style: MathAttachment.DisplayStyle) {
    switch style {
    case .inline:
      self = .text
    case .block:
      self = .display
    }
  }
}
