import SwiftUI

// MARK: - Overview
//
// TextInteractionFramesKey collects the regions that change how text selection behaves and
// propagates them via preferences to the selection views.
//
// Overflow frames come from scrollable regions (like code blocks). Text selection excludes them
// from hit-testing so embedded ScrollViews can receive touch events while the parent selection
// interaction ignores them.
//
// Container frames come from inset regions (like block quotes). A multi-line selection
// highlight stops at the edges of the innermost container that holds the text.

struct TextInteractionFrames: Equatable {
  var overflow: [CGRect] = []
  var containers: [CGRect] = []
}

struct TextInteractionFramesKey: PreferenceKey {
  static let defaultValue = TextInteractionFrames()

  static func reduce(value: inout TextInteractionFrames, nextValue: () -> TextInteractionFrames) {
    let next = nextValue()
    value.overflow.append(contentsOf: next.overflow)
    value.containers.append(contentsOf: next.containers)
  }
}
