#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  final class LiveTextLayoutCollection: TextLayoutCollection {
    struct AnchoredFragment {
      let layout: Text.Layout
      let origin: CGPoint
      var cache: LiveTextLayout.MaterializedCache
    }

    private(set) lazy var fragments: [AnchoredFragment] = makeFragments()
    private(set) lazy var layouts: [any TextLayout] = makeLayouts()
    private lazy var selectionStructureSignature = SelectionStructureSignature(fragments: fragments)

    private let base: Text.LayoutKey.Value
    private let geometry: GeometryProxy

    init(base: Text.LayoutKey.Value, geometry: GeometryProxy) {
      self.base = base
      self.geometry = geometry
    }

    func hasIdenticalFragments(to other: any TextLayoutCollection) -> Bool {
      if self === other {
        return true
      }
      guard let other = other as? LiveTextLayoutCollection else {
        return false
      }
      guard fragments.count == other.fragments.count else {
        return false
      }
      return zip(fragments, other.fragments).allSatisfy { lhs, rhs in
        lhs.layout == rhs.layout && QuantizedPoint(lhs.origin) == QuantizedPoint(rhs.origin)
      }
    }

    func hasSameInteractionFrames(as other: any TextLayoutCollection) -> Bool {
      if hasIdenticalFragments(to: other) {
        return true
      }
      let lhs = interactionFrames
      if let other = other as? LiveTextLayoutCollection {
        let rhs = other.interactionFrames
        guard lhs.count == rhs.count else {
          return false
        }
        return zip(lhs, rhs).allSatisfy {
          QuantizedRect($0) == QuantizedRect($1)
        }
      }
      let rhs = other.textContentFrames
      guard lhs.count == rhs.count else {
        return false
      }
      return zip(lhs, rhs).allSatisfy {
        QuantizedRect($0) == QuantizedRect($1)
      }
    }

    func adoptCachedState(from other: any TextLayoutCollection) {
      guard let other = other as? LiveTextLayoutCollection else {
        return
      }
      for index in fragments.indices {
        let target = fragments[index].layout
        if index < other.fragments.count, other.fragments[index].layout == target {
          fragments[index].cache = other.fragments[index].cache
        } else if let match = other.fragments.first(where: { $0.layout == target }) {
          fragments[index].cache = match.cache
        }
      }
    }

    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool {
      guard let other = other as? LiveTextLayoutCollection else {
        return !fragments.isEmpty || !other.layouts.isEmpty
      }
      if fragments.count == other.fragments.count,
        zip(fragments, other.fragments).allSatisfy({ $0.layout == $1.layout })
      {
        return false
      }
      return selectionStructureSignature != other.selectionStructureSignature
    }

    func index(of layout: Text.Layout) -> Int? {
      fragments.firstIndex { fragment in
        fragment.layout == layout
      }
    }

    private var interactionFrames: [CGRect] {
      fragments.compactMap { fragment in
        let frame = fragment.cache.bounds.offsetBy(dx: fragment.origin.x, dy: fragment.origin.y)
        guard frame.isUsableTextContentFrame else {
          return nil
        }
        return frame
      }
    }

    private func makeFragments() -> [AnchoredFragment] {
      base
        // We are only interested in text fragments
        .filter(\.layout.isTextFragment)
        .map { anchoredLayout in
          AnchoredFragment(
            layout: anchoredLayout.layout,
            origin: geometry[anchoredLayout.origin],
            cache: LiveTextLayout.MaterializedCache(base: anchoredLayout.layout)
          )
        }
    }

    private func makeLayouts() -> [any TextLayout] {
      fragments.map { fragment in
        LiveTextLayout(
          base: fragment.layout,
          origin: fragment.origin,
          cache: fragment.cache
        )
      }
    }
  }

  final class LiveTextLayout: TextLayout {
    final class MaterializedCache {
      let base: Text.Layout

      lazy var bounds: CGRect = makeBounds()
      lazy var contents: Text.Layout.Contents = base.materializeContents()
      lazy var joinedAttributedString = contents.attributedStrings.joined()
      lazy var lines: [any TextLine] = makeLines()

      init(base: Text.Layout) {
        self.base = base
      }

      private func makeBounds() -> CGRect {
        base.map(\.typographicBounds.rect)
          .reduce(CGRect.null, CGRectUnion)
      }

      private func makeLines() -> [any TextLine] {
        guard contents.attributedStrings.count > 1 else {
          return base.map {
            LiveTextLine(base: $0)
          }
        }

        // Get the offset mappings on the layout strings to maintain object identity
        let (_, characterOffsets) = contents.layoutAttributedStrings.joined()

        return zip(base, contents.lineFragments).compactMap { line, lineFragment in
          guard let offset = characterOffsets[.init(lineFragment.attributedString)] else {
            return nil
          }

          return LiveTextLine(base: line, offset: offset)
        }
      }
    }

    var attributedString: NSAttributedString {
      cache.joinedAttributedString.joined
    }

    var bounds: CGRect {
      cache.bounds
    }

    var lines: [any TextLine] {
      cache.lines
    }

    let origin: CGPoint
    let base: Text.Layout
    let cache: MaterializedCache

    convenience init(
      anchoredLayout: Text.LayoutKey.AnchoredLayout,
      geometry: GeometryProxy
    ) {
      self.init(
        base: anchoredLayout.layout,
        origin: geometry[anchoredLayout.origin]
      )
    }

    init(
      base: Text.Layout,
      origin: CGPoint,
      cache: MaterializedCache? = nil
    ) {
      self.base = base
      self.origin = origin
      self.cache = cache ?? MaterializedCache(base: base)
    }

    func url(atLocalPoint point: CGPoint) -> URL? {
      for line in base where !line.isEmpty {
        for run in line where run.typographicBounds.rect.contains(point) {
          return run.url
        }
      }
      return nil
    }
  }

  final class LiveTextLine: TextLine {
    var origin: CGPoint {
      base.origin
    }

    var typographicBounds: CGRect {
      base.typographicBounds.rect
    }

    private(set) lazy var runs: [any TextRun] = makeRuns()

    let base: Text.Layout.Line
    let offset: Int

    init(base: Text.Layout.Line, offset: Int = 0) {
      self.base = base
      self.offset = offset
    }

    private func makeRuns() -> [any TextRun] {
      if base.isEmpty {
        // Return a newline run for empty lines
        return [
          EmptyRun(
            typographicBounds: base.typographicBounds.rect,
            slice: .init(
              typographicBounds: base.typographicBounds.rect,
              characterRange: offset..<(offset + 1)
            )
          )
        ]
      } else {
        return base.map { run in
          LiveTextRun(base: run, offset: offset)
        }
      }
    }
  }

  final class LiveTextRun: TextRun {
    var layoutDirection: LayoutDirection {
      base.layoutDirection
    }

    var typographicBounds: CGRect {
      base.typographicBounds.rect
    }

    var url: URL? {
      base.url
    }

    private(set) lazy var slices: [any TextRunSlice] = makeRunSlices()

    let base: Text.Layout.Run
    let offset: Int

    init(base: Text.Layout.Run, offset: Int) {
      self.base = base
      self.offset = offset
    }

    private func makeRunSlices() -> [any TextRunSlice] {
      zip(base, base.characterRanges).map { slice, characterRange in
        LiveTextRunSlice(
          base: slice,
          characterRange: characterRange.offset(by: offset)
        )
      }
    }
  }

  struct EmptyRun: TextRun {
    let layoutDirection: LayoutDirection = .localeBased()
    let typographicBounds: CGRect
    let url: URL? = nil
    let slice: EmptyRunSlice

    var slices: [any TextRunSlice] {
      [slice]
    }
  }

  final class LiveTextRunSlice: TextRunSlice {
    var typographicBounds: CGRect {
      base.typographicBounds.rect
    }

    let characterRange: Range<Int>
    let base: Text.Layout.RunSlice

    init(base: Text.Layout.RunSlice, characterRange: Range<Int>) {
      self.base = base
      self.characterRange = characterRange
    }
  }

  struct EmptyRunSlice: TextRunSlice {
    let typographicBounds: CGRect
    let characterRange: Range<Int>
  }

  private struct SelectionStructureSignature: Equatable {
    let layouts: [LayoutStructureSignature]

    init(fragments: [LiveTextLayoutCollection.AnchoredFragment]) {
      self.layouts = fragments.map(LayoutStructureSignature.init)
    }
  }

  private struct LayoutStructureSignature: Equatable {
    let bounds: QuantizedRect
    let lines: [LineStructureSignature]

    init(_ fragment: LiveTextLayoutCollection.AnchoredFragment) {
      self.bounds = QuantizedRect(fragment.cache.bounds)
      self.lines = fragment.layout.map(LineStructureSignature.init)
    }
  }

  private struct LineStructureSignature: Equatable {
    let origin: QuantizedPoint
    let bounds: QuantizedRect
    let runs: [RunStructureSignature]

    init(_ line: Text.Layout.Line) {
      self.origin = QuantizedPoint(line.origin)
      self.bounds = QuantizedRect(line.typographicBounds.rect)
      self.runs = line.map(RunStructureSignature.init)
    }
  }

  private struct RunStructureSignature: Equatable {
    let glyphCount: Int
    let layoutDirection: LayoutDirection
    let bounds: QuantizedRect
    let hasAttachment: Bool

    init(_ run: Text.Layout.Run) {
      self.glyphCount = run.count
      self.layoutDirection = run.layoutDirection
      self.bounds = QuantizedRect(run.typographicBounds.rect)
      self.hasAttachment = run.attachment != nil
    }
  }
#endif
