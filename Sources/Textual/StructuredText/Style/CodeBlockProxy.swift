import SwiftUI
import UniformTypeIdentifiers

extension StructuredText {
  /// A proxy for a rendered code block that custom code block styles can use.
  public struct CodeBlockProxy {
    private let content: AttributedSubstring

    internal init(_ content: AttributedSubstring) {
      self.content = content
    }

    /// Copies the code block contents to the system pasteboard.
    ///
    /// Textual writes both a plain-text and an HTML representation when possible.
    @available(tvOS, unavailable)
    @available(watchOS, unavailable)
    public func copyToPasteboard() {
      #if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let plainText = String(content.characters)
        pasteboard.setString(plainText, forType: .string)
        pasteboard.setString(htmlRepresentation(for: plainText), forType: .html)
      #elseif TEXTUAL_ENABLE_TEXT_SELECTION && canImport(UIKit)
        let plainText = String(content.characters)
        UIPasteboard.general.setItems(
          [
            [
              UTType.plainText.identifier: plainText,
              UTType.html.identifier: htmlRepresentation(for: plainText),
            ]
          ]
        )
      #endif
    }

    private var languageHint: String? {
      for run in content.runs {
        guard let components = run.presentationIntent?.components else {
          continue
        }
        for component in components {
          if case .codeBlock(let languageHint) = component.kind {
            return languageHint
          }
        }
      }
      return nil
    }

    private func htmlRepresentation(for plainText: String) -> String {
      guard !plainText.isEmpty else {
        return "<pre><code></code></pre>"
      }
      var standalone = AttributedString(plainText)
      standalone.presentationIntent = PresentationIntent(
        .codeBlock(languageHint: languageHint),
        identity: 1
      )
      return Formatter(standalone).html()
    }
  }
}
