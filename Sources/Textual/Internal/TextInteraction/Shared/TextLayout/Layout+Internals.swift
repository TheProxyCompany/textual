#if TEXTUAL_ENABLE_TEXT_SELECTION
  import CoreText
  import SwiftUI
  import os

  extension Text.Layout {
    private static let materializeContentsCounter = OSAllocatedUnfairLock(initialState: 0)

    static var materializeContentsCallCount: Int {
      materializeContentsCounter.withLock { $0 }
    }

    static func resetMaterializeContentsCallCount() {
      materializeContentsCounter.withLock { $0 = 0 }
    }

    struct Contents {
      let lineFragments: [NSTextLineFragment]
      let layoutAttributedStrings: [NSAttributedString]
      let attributedStrings: [NSAttributedString]
    }

    func materializeContents() -> Contents {
      Self.materializeContentsCounter.withLock { $0 += 1 }
      let lineFragments = self.compactMap(\.lineFragment)
      let layoutAttributedStrings =
        lineFragments
        .map(\.attributedString)
        .removingIdenticalDuplicates()

      let attributedStrings = layoutAttributedStrings.map { input in
        // Get all the lines in the layout that reference the input
        let lines = zip(self, lineFragments)
          .filter { $1.attributedString === input }
          .map(\.0)

        return input.applyingTextualAttributes(in: lines)
      }

      return .init(
        lineFragments: lineFragments,
        layoutAttributedStrings: layoutAttributedStrings,
        attributedStrings: attributedStrings
      )
    }
  }

  extension Text.Layout.Line {
    var lineFragment: NSTextLineFragment? {
      let mirror = Mirror(reflecting: self)

      if #available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *) {
        return mirror.descendant("_line", "nsLine", 0) as? NSTextLineFragment
      } else {
        return mirror.descendant("_line", "nsLine") as? NSTextLineFragment
      }
    }
  }

  extension Text.Layout.Run {
    var characterRanges: [Range<Int>] {
      guard let ctRun else { return [] }
      assert(CTRunGetGlyphCount(ctRun) == self.count)

      let runRange = CTRunGetStringRange(ctRun)
      let start = runRange.location
      let end = start + runRange.length

      var characterIndices: [CFIndex]
      if let pointer = CTRunGetStringIndicesPtr(ctRun) {
        characterIndices = Array(UnsafeBufferPointer(start: pointer, count: count))
      } else {
        characterIndices = Array(repeating: 0, count: self.count)
        CTRunGetStringIndices(ctRun, .init(), &characterIndices)
      }

      var characterRanges: [Range<Int>] = []
      characterRanges.reserveCapacity(self.count)

      for i in 0..<self.count {
        let characterIndex = characterIndices[i]
        let boundary: CFIndex

        if case .leftToRight = self.layoutDirection {
          // Look forward to the next different character index
          var j = i + 1
          while j < self.count, characterIndices[j] == characterIndex { j += 1 }
          boundary = (j < self.count) ? characterIndices[j] : end
        } else {
          // Look backward to the previous different character index
          var j = i - 1
          while j >= 0, characterIndices[j] == characterIndex { j -= 1 }
          boundary = (j >= 0) ? characterIndices[j] : end
        }

        let lowerBound = Swift.max(Swift.min(characterIndex, boundary), start)
        let upperBound = Swift.min(Swift.max(characterIndex, boundary), end)

        characterRanges.append(lowerBound..<upperBound)
      }

      return characterRanges
    }

    var ctRun: CTRun? {
      let mirror = Mirror(reflecting: self)
      guard
        let index = mirror.descendant("index") as? Int,
        let lineRef = mirror.descendant("line") as? CFTypeRef,
        CFGetTypeID(lineRef) == CTLineGetTypeID()
      else {
        return nil
      }

      let ctLine = unsafeDowncast(lineRef, to: CTLine.self)
      guard let ctRuns = CTLineGetGlyphRuns(ctLine) as? [CTRun] else {
        return nil
      }
      return ctRuns[index]
    }
  }

  extension NSAttributedString {
    fileprivate func applyingTextualAttributes(in lines: [Text.Layout.Line]) -> NSAttributedString {
      guard lines.containsTextualAttributes else { return self }

      let result = NSMutableAttributedString(attributedString: self)

      for line in lines {
        for run in line {
          if let attachment = run.attachment, let range = run.characterRanges.first {
            result.addAttribute(.textual.attachment, value: attachment, range: NSRange(range))
          }

          if let intent = run[PresentationIntentTextAttribute.self]?.intent, let ctRun = run.ctRun {
            let range = CTRunGetStringRange(ctRun)
            if range.location >= 0, range.length > 0,
              let span = NSRange(location: 0, length: result.length).intersection(
                NSRange(location: range.location, length: range.length)),
              span.length > 0
            {
              result.addAttribute(.textual.presentationIntent, value: intent, range: span)
            }
          }
        }
      }

      return result
    }
  }

  extension Array where Element == Text.Layout.Line {
    fileprivate var containsTextualAttributes: Bool {
      self.contains { line in
        line.contains { run in
          run.attachment != nil || run[PresentationIntentTextAttribute.self] != nil
        }
      }
    }
  }
#endif
