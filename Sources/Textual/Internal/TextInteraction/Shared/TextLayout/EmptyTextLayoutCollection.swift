#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  final class EmptyTextLayoutCollection: TextLayoutCollection {
    var layouts: [any TextLayout] {
      []
    }

    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool {
      !other.layouts.isEmpty
    }

    func hasIdenticalFragments(to other: any TextLayoutCollection) -> Bool {
      other is EmptyTextLayoutCollection
    }

    func index(of layout: Text.Layout) -> Int? {
      nil
    }
  }
#endif
