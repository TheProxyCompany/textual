#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  // MARK: - Overview
  //
  // Selection rectangles are derived from run-slice geometry, then merged into spans that feel
  // continuous when drawn.
  //
  // The algorithm walks the run slices in a range, merges adjacent slices that share a layout
  // direction (to avoid breaking RTL selection into multiple rectangles), then trims the leading
  // and trailing spans to caret positions. Finally, it “inflates” per-line rectangles to fill any
  // vertical gaps between lines so selection highlights appear as a single block.
  //
  // Callers that draw the highlight pass the containers the text lives in: the whole view, plus
  // any inset region like a block quote. Every selected line but the last then extends to the
  // trailing edge of the innermost container that holds its layout, the way `NSTextView` does.

  extension TextLayoutCollection {
    func selectionRects(for range: TextRange, layout: Text.Layout) -> [TextSelectionRect] {
      guard
        let layoutIndex = self.index(of: layout),
        let clampedRange = self.clampRange(range, layoutIndex: layoutIndex)
      else {
        return []
      }

      let origin = layouts[layoutIndex].origin

      return self.selectionRects(for: clampedRange).map { rect in
        rect.offsetBy(dx: -origin.x, dy: -origin.y)
      }
    }

    func selectionRects(for range: TextRange, containers: [CGRect] = []) -> [TextSelectionRect] {
      guard !range.isCollapsed else { return [] }

      let startX = self.caretRect(for: range.start).minX
      let endX = self.caretRect(for: range.end).minX

      let start = range.start.indexPath
      let end = range.end.indexPath
      let isMultiLineSelection = (start.layout != end.layout) || (start.line != end.line)

      var selectionRects: [TextSelectionRect] = []
      var currentLayout: Int? = nil
      var builder: TextSelectionRect.Builder? = nil

      func flushRects() {
        selectionRects += builder?.rects() ?? []
        builder = nil
      }

      for indexPath in self.indexPathsForRunSlices(in: range) {
        if currentLayout != indexPath.layout {
          flushRects()
          currentLayout = indexPath.layout
          builder = .init(
            start: indexPath.layout == start.layout ? start : nil,
            end: indexPath.layout == end.layout ? end : nil,
            startX: startX,
            endX: endX,
            isMultiLineSelection: isMultiLineSelection,
            container: containers.innermost(holding: layouts[indexPath.layout].frame)
          )
        }

        let rect = runSliceSelectionRect(at: indexPath)
        let layoutDirection = self.layoutDirection(at: indexPath)

        builder?.appendRect(rect, layoutDirection: layoutDirection, line: indexPath.line)
      }

      flushRects()

      guard !selectionRects.isEmpty else {
        return []
      }

      selectionRects[0].containsStart = true
      selectionRects[selectionRects.count - 1].containsEnd = true

      return selectionRects
    }
  }

  extension TextSelectionRect {
    fileprivate struct Builder {
      let start: IndexPath?
      let end: IndexPath?
      let startX: CGFloat
      let endX: CGFloat
      let isMultiLineSelection: Bool
      let container: CGRect?

      private var lines: [[TextSelectionRect]] = []
      private var currentLine: Int?
      private var currentLineRects: [TextSelectionRect] = []

      init(
        start: IndexPath?,
        end: IndexPath?,
        startX: CGFloat,
        endX: CGFloat,
        isMultiLineSelection: Bool,
        container: CGRect?
      ) {
        self.start = start
        self.end = end
        self.startX = startX
        self.endX = endX
        self.isMultiLineSelection = isMultiLineSelection
        self.container = container
      }

      mutating func appendRect(_ rect: CGRect, layoutDirection: LayoutDirection, line: Int) {
        if currentLine != line {
          appendCurrentLine()
          currentLine = line
        }

        if let last = currentLineRects.indices.last,
          currentLineRects[last].layoutDirection == layoutDirection
        {
          currentLineRects[last].rect = currentLineRects[last].rect.union(rect)
        } else {
          currentLineRects.append(.init(rect: rect, layoutDirection: layoutDirection))
        }
      }

      mutating func rects() -> [TextSelectionRect] {
        appendCurrentLine()
        guard !lines.isEmpty else {
          return []
        }
        lines.inflate()
        return lines.flatMap(\.self)
      }

      private mutating func appendCurrentLine() {
        guard let currentLine, !currentLineRects.isEmpty else {
          currentLineRects.removeAll(keepingCapacity: true)
          self.currentLine = nil
          return
        }

        if let start, start.line == currentLine {
          let span = currentLineRects.index(containing: startX) ?? currentLineRects.startIndex
          currentLineRects[span].trimLeading(to: startX)
        }

        if let end, end.line == currentLine {
          let span =
            currentLineRects.index(containing: endX)
            ?? currentLineRects.index(before: currentLineRects.endIndex)
          currentLineRects[span].trimTrailing(to: endX)
        }

        let isLastSelectedLine = (end?.line == currentLine)
        if isMultiLineSelection && !isLastSelectedLine, let container {
          let lastIdx = currentLineRects.index(before: currentLineRects.endIndex)
          if currentLineRects[lastIdx].layoutDirection == .leftToRight {
            let extendedMaxX = max(currentLineRects[lastIdx].rect.maxX, container.maxX)
            currentLineRects[lastIdx].rect.size.width =
              extendedMaxX - currentLineRects[lastIdx].rect.minX
          } else {
            let extendedMinX = min(currentLineRects[lastIdx].rect.minX, container.minX)
            currentLineRects[lastIdx].rect.size.width =
              currentLineRects[lastIdx].rect.maxX - extendedMinX
            currentLineRects[lastIdx].rect.origin.x = extendedMinX
          }
        }

        lines.append(currentLineRects)
        currentLineRects.removeAll(keepingCapacity: true)
        self.currentLine = nil
      }
    }
  }

  extension Array where Element == CGRect {
    fileprivate func innermost(holding frame: CGRect) -> CGRect? {
      let center = CGPoint(x: frame.midX, y: frame.midY)
      return self
        .filter { $0.contains(center) }
        .min { $0.width * $0.height < $1.width * $1.height }
    }
  }

  extension Array where Element == [TextSelectionRect] {
    fileprivate mutating func inflate() {
      var previousMaxY: CGFloat? = nil

      for line in self.indices {
        guard !self[line].isEmpty else {
          continue
        }

        if let previousMaxY {
          let lineMinY = self[line].first!.rect.minY
          if lineMinY > previousMaxY {
            let gap = lineMinY - previousMaxY
            for span in self[line].indices {
              self[line][span].rect.origin.y -= gap
              self[line][span].rect.size.height += gap
            }
          }
        }

        previousMaxY = self[line].first?.rect.maxY
      }
    }
  }

  extension Array where Element == TextSelectionRect {
    fileprivate func index(containing caretX: CGFloat) -> Int? {
      firstIndex {
        $0.rect.minX...$0.rect.maxX ~= caretX
      }
    }
  }

  extension TextSelectionRect {
    fileprivate mutating func trimLeading(to caretX: CGFloat) {
      if layoutDirection == .leftToRight {
        let minX = max(rect.minX, caretX)
        rect.size.width = max(0, rect.maxX - minX)
        rect.origin.x = minX
      } else {
        let maxX = max(rect.minX, caretX)
        rect.size.width = Swift.max(0, maxX - rect.minX)
      }
    }

    fileprivate mutating func trimTrailing(to caretX: CGFloat) {
      if layoutDirection == .leftToRight {
        let maxX = max(rect.minX, caretX)
        rect.size.width = Swift.max(0, maxX - rect.minX)
      } else {
        let minX = Swift.min(rect.maxX, caretX)
        rect.size.width = Swift.max(0, rect.maxX - minX)
        rect.origin.x = minX
      }
    }
  }
#endif
