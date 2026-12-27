#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  public struct TextSelectionAction: @unchecked Sendable {
    public let title: String
    public let systemImage: String
    public let tint: Color?
    public let surfaceColor: Color?
    public let handler: @MainActor (String) -> Void

    public init(
      title: String,
      systemImage: String = "arrowshape.turn.up.left.fill",
      tint: Color? = nil,
      surfaceColor: Color? = nil,
      handler: @escaping @MainActor (String) -> Void
    ) {
      self.title = title
      self.systemImage = systemImage
      self.tint = tint
      self.surfaceColor = surfaceColor
      self.handler = handler
    }
  }

  extension EnvironmentValues {
    @usableFromInline
    @Entry var textSelectionAction: TextSelectionAction?
  }
#endif
