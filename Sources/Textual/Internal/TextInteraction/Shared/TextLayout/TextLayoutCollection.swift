#if TEXTUAL_ENABLE_TEXT_SELECTION
  import SwiftUI

  protocol TextLayoutCollection: AnyObject {
    var layouts: [any TextLayout] { get }

    func needsPositionReconciliation(with other: any TextLayoutCollection) -> Bool
    func hasIdenticalFragments(to other: any TextLayoutCollection) -> Bool
    func hasSameInteractionFrames(as other: any TextLayoutCollection) -> Bool
    func adoptCachedState(from other: any TextLayoutCollection)
    func index(of layout: Text.Layout) -> Int?
  }

  extension TextLayoutCollection {
    func hasIdenticalFragments(to other: any TextLayoutCollection) -> Bool {
      self === other
    }

    func hasSameInteractionFrames(as other: any TextLayoutCollection) -> Bool {
      let lhs = textContentFrames
      let rhs = other.textContentFrames
      guard lhs.count == rhs.count else {
        return false
      }
      return zip(lhs, rhs).allSatisfy {
        QuantizedRect($0) == QuantizedRect($1)
      }
    }

    func adoptCachedState(from other: any TextLayoutCollection) {}
  }

  protocol TextLayout {
    var attributedString: NSAttributedString { get }
    var origin: CGPoint { get }
    var bounds: CGRect { get }
    var lines: [any TextLine] { get }

    func url(atLocalPoint point: CGPoint) -> URL?
  }

  extension TextLayout {
    var frame: CGRect {
      bounds.offsetBy(dx: origin.x, dy: origin.y)
    }

    var runs: [any TextRun] {
      lines.flatMap(\.runs)
    }

    func url(atLocalPoint point: CGPoint) -> URL? {
      runs.first {
        $0.typographicBounds.contains(point)
      }?.url
    }
  }

  protocol TextLine {
    var origin: CGPoint { get }
    var typographicBounds: CGRect { get }
    var runs: [any TextRun] { get }
  }

  protocol TextRun {
    var layoutDirection: LayoutDirection { get }
    var typographicBounds: CGRect { get }
    var url: URL? { get }
    var slices: [any TextRunSlice] { get }
  }

  protocol TextRunSlice {
    var typographicBounds: CGRect { get }
    var characterRange: Range<Int> { get }
  }

  struct QuantizedPoint: Equatable {
    let x: Int64
    let y: Int64

    init(_ point: CGPoint) {
      self.x = Self.quantize(point.x)
      self.y = Self.quantize(point.y)
    }

    private static func quantize(_ value: CGFloat) -> Int64 {
      Int64((value * 1_000).rounded())
    }
  }

  struct QuantizedRect: Equatable {
    let x: Int64
    let y: Int64
    let width: Int64
    let height: Int64

    init(_ rect: CGRect) {
      self.x = Self.quantize(rect.origin.x)
      self.y = Self.quantize(rect.origin.y)
      self.width = Self.quantize(rect.size.width)
      self.height = Self.quantize(rect.size.height)
    }

    private static func quantize(_ value: CGFloat) -> Int64 {
      Int64((value * 1_000).rounded())
    }
  }

#endif
