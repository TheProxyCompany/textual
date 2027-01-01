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
      let before = lower > 0
        ? listItems(in: start, at: lower - 1) : listItems(in: start - 1, at: nil)
      let after = upper < layouts[end].attributedString.length
        ? listItems(in: end, at: upper) : listItems(in: end + 1, at: 0)
      attributedText.removePartialListItems(among: before.union(after))
      return attributedText
    }

    private func listItems(in index: Int, at offset: Int?) -> Set<PresentationIntent.IntentType> {
      guard layouts.indices.contains(index) else { return [] }
      let text = layouts[index].attributedString
      guard text.length > 0,
        let intent = text.presentationIntent(at: offset ?? text.length - 1, effectiveRange: nil)
      else { return [] }
      return Set(intent.components.lazy.filter {
        if case .listItem = $0.kind { return true }
        return false
      })
    }
  }

  extension NSAttributedString {
    fileprivate func presentationIntent(
      at offset: Int, effectiveRange: NSRangePointer?
    ) -> PresentationIntent? {
      let attributes = attributes(at: offset, effectiveRange: effectiveRange)
      return attributes[.textual.presentationIntent] as? PresentationIntent
        ?? attributes[.textual.foundationPresentationIntent] as? PresentationIntent
    }
  }

  extension NSMutableAttributedString {
    fileprivate func removePartialListItems(among neighbors: Set<PresentationIntent.IntentType>) {
      guard !neighbors.isEmpty else { return }
      var partialItems = neighbors
      var span = NSRange()
      var blocks: [(NSRange, PresentationIntent)] = []
      while span.upperBound < length {
        guard let intent = presentationIntent(at: span.upperBound, effectiveRange: &span) else {
          continue
        }
        partialItems.formIntersection(intent.components)
        guard !partialItems.isEmpty else { return }
        blocks.append((span, intent))
      }
      for (span, original) in blocks {
        var intent = original
        for index in intent.components.indices.reversed() {
          guard partialItems.contains(intent.components[index]) else { continue }
          intent.components.remove(at: index)
          guard index < intent.components.count else { continue }
          switch intent.components[index].kind {
          case .orderedList, .unorderedList: intent.components.remove(at: index)
          default: break
          }
        }
        addAttribute(.textual.presentationIntent, value: intent, range: span)
        if attribute(.textual.foundationPresentationIntent, at: span.location, effectiveRange: nil)
          != nil
        {
          addAttribute(.textual.foundationPresentationIntent, value: intent, range: span)
        }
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
