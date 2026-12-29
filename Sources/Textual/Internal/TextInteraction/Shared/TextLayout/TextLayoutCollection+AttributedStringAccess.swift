#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  extension TextLayoutCollection {
    var stringLength: Int {
      layouts.map(\.attributedString.length).reduce(0, +)
    }

    func attributedText(in range: TextRange) -> NSAttributedString {
      guard !range.isCollapsed else { return NSAttributedString() }

      let attributedText = NSMutableAttributedString()
      let start = range.start.indexPath.layout
      let end = range.end.indexPath.layout
      let lower = localCharacterIndex(at: range.start)
      let upper = localCharacterIndex(at: range.end)

      for layout in start...end {
        let text = layouts[layout].attributedString
        let from = layout == start ? lower : 0
        let to = layout == end ? upper : text.length
        if from < to {
          attributedText.append(text.attributedSubstring(from: NSRange(from..<to)))
        }
      }

      // A selection cuts an item if some of that same item lies just outside it.
      let before = lower == 0 ? start - 1 : start
      let after = upper == layouts[end].attributedString.length ? end + 1 : end
      if let item = attributedText.listItem,
        listItem(at: before) == item || listItem(at: after) == item
      {
        attributedText.removeListFormatting(ifConfinedTo: item)
      }
      return attributedText
    }

    private func listItem(at index: Int) -> PresentationIntent.IntentType? {
      guard layouts.indices.contains(index) else { return nil }
      return layouts[index].attributedString.listItem
    }
  }

  extension PresentationIntent {
    fileprivate var listItem: IntentType? {
      components.first {
        if case .listItem = $0.kind { return true }
        return false
      }
    }
  }

  extension NSAttributedString {
    fileprivate var listItem: PresentationIntent.IntentType? {
      var span = NSRange()
      return nextPresentationIntent(in: &span)?.listItem
    }

    fileprivate func nextPresentationIntent(in span: inout NSRange) -> PresentationIntent? {
      while span.upperBound < length {
        let value = attribute(
          .textual.presentationIntent, at: span.upperBound, longestEffectiveRange: &span,
          in: NSRange(location: 0, length: length)
        )
        if let intent = value as? PresentationIntent { return intent }
      }
      return nil
    }
  }

  extension NSMutableAttributedString {
    fileprivate func removeListFormatting(ifConfinedTo item: PresentationIntent.IntentType) {
      var span = NSRange()
      var blocks: [(NSRange, PresentationIntent)] = []
      while var intent = nextPresentationIntent(in: &span) {
        guard intent.listItem == item else { return }
        intent.components.removeAll {
          switch $0.kind {
          case .listItem, .orderedList, .unorderedList: true
          default: false
          }
        }
        blocks.append((span, intent))
      }
      for (span, intent) in blocks {
        addAttribute(.textual.presentationIntent, value: intent, range: span)
      }
    }
  }

  extension TextLayout {
    @available(macOS 10.0, *)
    @available(iOS, unavailable)
    @available(visionOS, unavailable)
    func wordRange(containing characterIndex: Int) -> NSRange? {
      #if os(macOS)
        guard
          NSRange(location: 0, length: attributedString.length)
            .contains(characterIndex)
        else {
          return nil
        }
        return attributedString.doubleClick(at: characterIndex)
      #else
        nil
      #endif
    }
  }

  extension NSAttributedString {
    @available(macOS 10.0, *)
    @available(iOS, unavailable)
    @available(visionOS, unavailable)
    func nextWord(from characterIndex: Int) -> Int {
      #if os(macOS)
        nextWord(from: characterIndex, forward: true)
      #else
        0
      #endif
    }

    @available(macOS 10.0, *)
    @available(iOS, unavailable)
    @available(visionOS, unavailable)
    func previousWord(from characterIndex: Int) -> Int {
      #if os(macOS)
        nextWord(from: characterIndex, forward: false)
      #else
        0
      #endif
    }
  }
#endif
