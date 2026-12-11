import SwiftUI

// MARK: - Overview
//
// BlockVStack arranges blocks vertically with CSS-style margin collapsing behavior. Adjacent
// blocks' top and bottom spacing collapses by taking the maximum value rather than summing,
// matching how CSS margins work.
//
// List items can override block spacing with environment-driven list item spacing for consistent
// spacing within lists regardless of individual block preferences.

extension StructuredText {
  struct BlockVStack<Content: View>: View {
    @Environment(\.multilineTextAlignment) private var textAlignment
    @Environment(\.listItemSpacingEnabled) private var listItemSpacingEnabled
    @Environment(\.resolvedListItemSpacing) private var resolvedListItemSpacing

    private let content: Content

    init(@ViewBuilder content: () -> Content) {
      self.content = content()
    }

    var body: some View {
      Group(subviews: content) { children in
        BlockVStackLayout(
          textAlignment: textAlignment,
          listItemSpacing: listItemSpacingEnabled ? resolvedListItemSpacing : nil
        ) {
          ForEach(children) {
            $0
          }
        }
      }
    }
  }
}

extension StructuredText {
  struct BlockAlignmentKey: LayoutValueKey {
    static let defaultValue: TextAlignment? = nil
  }

  fileprivate struct BlockVStackLayout: Layout {
    struct Cache {
      // Parent layouts (SwiftUI's StackLayout in particular) probe children at
      // several candidate widths within a single layout pass. Memoize per
      // proposed width: a single-slot cache thrashes on every alternation and
      // the re-measure cost compounds multiplicatively through nested blocks.
      var spacings: [CGFloat]
      var measuredSizes: [CGFloat?: [CGSize]]
    }

    /// Bounds the per-width memo so a pathological parent proposing many
    /// distinct widths cannot grow the cache without limit.
    private static let measuredSizesCacheLimit = 128

    let textAlignment: TextAlignment
    let listItemSpacing: BlockSpacing?

    func makeCache(subviews: Subviews) -> Cache {
      Cache(spacings: spacings(for: subviews), measuredSizes: [:])
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
      cache.spacings = spacings(for: subviews)
      cache.measuredSizes = [:]
    }

    func sizeThatFits(
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout Cache
    ) -> CGSize {
      if let width = proposal.width, width <= 0 {
        return .zero
      }

      var size = CGSize.zero
      let viewSizes = measuredSizes(for: proposal, subviews: subviews, cache: &cache)

      for viewSize in viewSizes {
        size.height += viewSize.height
        size.width = max(size.width, viewSize.width)
      }

      size.height += cache.spacings.reduce(0, +)

      return size
    }

    func placeSubviews(
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews, cache: inout Cache
    ) {
      var currentY: CGFloat = 0
      let viewProposal = ProposedViewSize(width: proposal.width, height: nil)
      let viewSizes = measuredSizes(for: proposal, subviews: subviews, cache: &cache)

      for (index, view) in zip(subviews.indices, subviews) {
        let viewSize = viewSizes[index]

        var point = bounds.origin
        let alignment = view[BlockAlignmentKey.self] ?? textAlignment

        switch alignment {
        case .leading:
          break  // do nothing
        case .center:
          point.x += (bounds.width - viewSize.width) / 2
        case .trailing:
          point.x += bounds.width - viewSize.width
        }

        point.y += currentY

        view.place(at: point, proposal: viewProposal)

        currentY += viewSize.height

        if index < subviews.count - 1 {
          currentY += cache.spacings[index]
        }
      }
    }

    private func spacings(for subviews: Subviews) -> [CGFloat] {
      subviews.indices.dropLast().map { index in
        let current = subviews[index]
        let next = subviews[index + 1]
        let currentSpacing = listItemSpacing ?? current[BlockSpacingKey.self]
        let nextSpacing = listItemSpacing ?? next[BlockSpacingKey.self]
        let currentBottom = currentSpacing.bottom
        let nextTop = nextSpacing.top

        return [currentBottom, nextTop].compactMap(\.self).max()
          ?? current.spacing.distance(to: next.spacing, along: .vertical)
      }
    }

    private func measuredSizes(
      for proposal: ProposedViewSize,
      subviews: Subviews,
      cache: inout Cache
    ) -> [CGSize] {
      if let sizes = cache.measuredSizes[proposal.width], sizes.count == subviews.count {
        return sizes
      }

      let viewProposal = ProposedViewSize(width: proposal.width, height: nil)
      let sizes = subviews.map { $0.sizeThatFits(viewProposal) }
      if cache.measuredSizes.count >= Self.measuredSizesCacheLimit {
        cache.measuredSizes.removeAll(keepingCapacity: true)
      }
      cache.measuredSizes[proposal.width] = sizes
      return sizes
    }

    /// The stack has no horizontal guides of its own. An explicit guide outlives the stack: every
    /// frame and padding around it reports the stack's guide as its own, so a background around
    /// a block quote narrower than its box centered on the quote's text and not on the box.
    func explicitAlignment(
      of guide: HorizontalAlignment,
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews,
      cache: inout Cache
    ) -> CGFloat? {
      nil
    }

    func explicitAlignment(
      of guide: VerticalAlignment,
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews,
      cache: inout Cache
    ) -> CGFloat? {
      if guide == .top {
        return bounds.minY
      }
      if guide == .center {
        return bounds.midY
      }
      if guide == .bottom {
        return bounds.maxY
      }
      if guide == .firstTextBaseline || guide == .lastTextBaseline {
        return textBaseline(
          guide, in: bounds, proposal: proposal, subviews: subviews, cache: &cache
        )
      }
      return nil
    }

    /// Text baselines come from the blocks themselves: the first block that has text gives the
    /// first baseline, and the last one gives the last baseline. A list item aligns its marker
    /// with the first line of its content through these guides, so without them the marker
    /// centers on the whole item.
    private func textBaseline(
      _ guide: VerticalAlignment,
      in bounds: CGRect,
      proposal: ProposedViewSize,
      subviews: Subviews,
      cache: inout Cache
    ) -> CGFloat? {
      let viewProposal = ProposedViewSize(width: proposal.width, height: nil)
      let viewSizes = measuredSizes(for: proposal, subviews: subviews, cache: &cache)

      var offsets: [CGFloat] = []
      offsets.reserveCapacity(subviews.count)
      var currentY: CGFloat = 0
      for index in subviews.indices {
        offsets.append(currentY)
        currentY += viewSizes[index].height
        if index < subviews.count - 1 {
          currentY += cache.spacings[index]
        }
      }

      let indices = guide == .firstTextBaseline
        ? Array(subviews.indices) : Array(subviews.indices.reversed())
      for index in indices {
        if let baseline = subviews[index].dimensions(in: viewProposal)[explicit: guide] {
          return bounds.minY + offsets[index] + baseline
        }
      }
      return nil
    }
  }
}

@available(tvOS, unavailable)
@available(watchOS, unavailable)
#Preview {
  @Previewable @State var textAlignment = TextAlignment.leading
  @Previewable @State var blockSpacing: CGFloat = 1

  VStack {
    GroupBox {
      Picker("Text Alignment", selection: $textAlignment) {
        Text("Leading").tag(TextAlignment.leading)
        Text("Center").tag(TextAlignment.center)
        Text("Trailing").tag(TextAlignment.trailing)
      }
      .pickerStyle(.segmented)
      HStack {
        Text("2nd / 3rd Spacing")
        Slider(value: $blockSpacing, in: 0...3)
      }
    }
    Spacer()
    StructuredText.BlockVStack {
      Text(
        """
        Listen to your sister, Morty. To live is to risk it all, otherwise you’re just an inert \
        chunk of randomly assembled molecules drifting wherever the universe blows you.
        """
      )
      .textual.blockSpacing(.fontScaled(bottom: 1))
      Text(
        """
        Listen, Morty, I hate to break it to you but what people call "love" is just a chemical \
        reaction that compels animals to breed. It hits hard, Morty, then it slowly fades, \
        leaving you stranded in a failing marriage. I did it. Your parents are gonna do it. \
        Break the cycle, Morty. Rise above. Focus on science.
        """
      )
      .textual.blockSpacing(.fontScaled(bottom: blockSpacing))
      Text(
        """
        Wow, I really Cronenberged up the whole place, huh Morty? Just a bunch a Cronenbergs \
        walkin' around.
        """
      )
      .textual.blockSpacing(.fontScaled(top: 1, bottom: 1))
    }
    .border(Color.red)
    Spacer()
  }
  .multilineTextAlignment(textAlignment)
  .padding()
}
