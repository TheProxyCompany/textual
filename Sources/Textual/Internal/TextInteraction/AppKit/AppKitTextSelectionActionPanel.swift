#if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit)
  import AppKit
  import SwiftUI

  @MainActor
  final class AppKitTextSelectionActionPanelController {
    private final class NonActivatingActionPanel: NSPanel {
      override var canBecomeKey: Bool { false }
      override var canBecomeMain: Bool { false }
    }

    private enum PlacementEdge {
      case aboveFirstLine
      case belowLastLine
    }

    private var panel: NonActivatingActionPanel?
    private weak var parentWindow: NSWindow?
    private weak var anchorView: NSView?
    private var selectionRectsProvider: (() -> [CGRect])?
    private var anchorPointInView: CGPoint?
    private var preferredEdge: PlacementEdge = .belowLastLine
    private var scrollObserver: NSObjectProtocol?
    private var windowObserver: NSObjectProtocol?

    private static let shadowPadding: CGFloat = 10
    private static let visualGap: CGFloat = 7
    private static let viewportEdgeInset: CGFloat = 8

    deinit {
      MainActor.assumeIsolated {
        dismiss()
      }
    }

    func show(
      title: String,
      systemImage: String,
      tint: Color?,
      surfaceColor: Color?,
      in anchorView: NSView,
      anchorPoint: CGPoint? = nil,
      selectionRects: @escaping () -> [CGRect],
      onTrigger: @escaping () -> Void
    ) {
      guard let window = anchorView.window else {
        dismiss()
        return
      }

      dismiss()

      self.anchorView = anchorView
      self.parentWindow = window
      self.selectionRectsProvider = selectionRects
      self.anchorPointInView = anchorPoint

      let initialRects = selectionRects()
      self.preferredEdge = Self.choosePreferredEdge(for: initialRects, anchorPoint: anchorPoint)

      let pillView = SelectionActionPillView(
        title: title,
        systemImage: systemImage,
        tint: tint,
        surfaceColor: surfaceColor,
        shadowPadding: Self.shadowPadding,
        onTrigger: onTrigger
      )
      let hostingView = NSHostingView(rootView: pillView)
      hostingView.translatesAutoresizingMaskIntoConstraints = false
      let fittingSize = hostingView.fittingSize
      let panelSize = NSSize(
        width: ceil(fittingSize.width),
        height: ceil(fittingSize.height)
      )

      let panel = NonActivatingActionPanel(
        contentRect: NSRect(origin: .zero, size: panelSize),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
      )
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      panel.hidesOnDeactivate = true
      panel.isReleasedWhenClosed = false
      panel.level = window.level
      panel.collectionBehavior = [.transient, .ignoresCycle]
      panel.appearance = window.effectiveAppearance
      panel.contentView = hostingView
      hostingView.frame = NSRect(origin: .zero, size: panelSize)

      self.panel = panel
      guard updatePosition(panel: panel, panelSize: panelSize) else {
        dismiss()
        return
      }

      panel.alphaValue = 0
      window.addChildWindow(panel, ordered: .above)
      panel.orderFront(nil)

      let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      if reduceMotion {
        panel.alphaValue = 1
      } else {
        let targetOrigin = panel.frame.origin
        let yOffset: CGFloat = preferredEdge == .belowLastLine ? 3 : -3
        panel.setFrameOrigin(NSPoint(x: targetOrigin.x, y: targetOrigin.y + yOffset))
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0.12
          context.timingFunction = CAMediaTimingFunction(name: .easeOut)
          panel.animator().alphaValue = 1
          panel.animator().setFrameOrigin(targetOrigin)
        }
      }

      installObservers(for: anchorView, window: window)
    }

    func repositionIfVisible() {
      guard let panel else { return }
      if !updatePosition(panel: panel, panelSize: panel.frame.size) {
        dismiss()
      }
    }

    func dismiss() {
      removeObservers()
      if let panel {
        if let parent = panel.parent {
          parent.removeChildWindow(panel)
        }
        panel.orderOut(nil)
      }
      panel = nil
      parentWindow = nil
      anchorView = nil
      selectionRectsProvider = nil
      anchorPointInView = nil
    }

    private static func choosePreferredEdge(
      for rects: [CGRect],
      anchorPoint: CGPoint?
    ) -> PlacementEdge {
      guard rects.count > 1, let anchorPoint else {
        return .belowLastLine
      }
      let sorted = rects.sorted { lhs, rhs in
        if abs(lhs.minY - rhs.minY) > 1 { return lhs.minY < rhs.minY }
        return lhs.minX < rhs.minX
      }
      guard let first = sorted.first, let last = sorted.last else {
        return .belowLastLine
      }
      let distToTop = abs(anchorPoint.y - first.midY)
      let distToBottom = abs(anchorPoint.y - last.midY)
      return distToTop < distToBottom ? .aboveFirstLine : .belowLastLine
    }

    private func installObservers(for anchorView: NSView, window: NSWindow) {
      if let clipView = anchorView.enclosingScrollView?.contentView {
        clipView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
          forName: NSView.boundsDidChangeNotification,
          object: clipView,
          queue: .main
        ) { [weak self] _ in
          MainActor.assumeIsolated {
            self?.repositionIfVisible()
          }
        }
      }

      windowObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didResignKeyNotification,
        object: window,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.dismiss()
        }
      }
    }

    private func removeObservers() {
      if let scrollObserver {
        NotificationCenter.default.removeObserver(scrollObserver)
        self.scrollObserver = nil
      }
      if let windowObserver {
        NotificationCenter.default.removeObserver(windowObserver)
        self.windowObserver = nil
      }
    }

    private func viewportScreenRect(for anchorView: NSView, window: NSWindow) -> CGRect {
      let windowScreen = window.convertToScreen(window.contentLayoutRect)
      guard let clipView = anchorView.enclosingScrollView?.contentView else {
        return windowScreen
      }
      let clipInWindow = clipView.convert(clipView.bounds, to: nil)
      let clipOnScreen = window.convertToScreen(clipInWindow)
      let intersected = windowScreen.intersection(clipOnScreen)
      return intersected.isNull ? windowScreen : intersected
    }

    private func updatePosition(panel: NSPanel, panelSize: NSSize) -> Bool {
      guard
        let anchorView,
        let window = anchorView.window,
        let rects = selectionRectsProvider?(),
        !rects.isEmpty
      else {
        return false
      }

      let sorted = rects.sorted { lhs, rhs in
        if abs(lhs.minY - rhs.minY) > 1 { return lhs.minY < rhs.minY }
        return lhs.minX < rhs.minX
      }
      guard let firstRect = sorted.first, let lastRect = sorted.last else {
        return false
      }

      let unionRect = sorted.dropFirst().reduce(firstRect) { $0.union($1) }
      if !anchorView.visibleRect.intersects(unionRect) {
        return false
      }

      let firstRectOnScreen = window.convertToScreen(anchorView.convert(firstRect, to: nil))
      let lastRectOnScreen = window.convertToScreen(anchorView.convert(lastRect, to: nil))
      let viewportScreen = viewportScreenRect(for: anchorView, window: window)

      let targetLineRectOnScreen =
        preferredEdge == .belowLastLine ? lastRectOnScreen : firstRectOnScreen

      let idealCenterX: CGFloat
      if let anchorPointInView {
        let anchorOnScreen = window.convertToScreen(
          NSRect(origin: anchorView.convert(anchorPointInView, to: nil), size: .zero)
        ).origin.x
        let lineMinX = targetLineRectOnScreen.minX
        let lineMaxX = targetLineRectOnScreen.maxX
        idealCenterX = min(max(anchorOnScreen, lineMinX), max(lineMinX, lineMaxX))
      } else {
        idealCenterX = targetLineRectOnScreen.midX
      }

      let visibleButtonWidth = max(1, panelSize.width - (Self.shadowPadding * 2))
      let visibleButtonHeight = max(1, panelSize.height - (Self.shadowPadding * 2))

      let minVisibleX = viewportScreen.minX + Self.viewportEdgeInset
      let maxVisibleX = max(minVisibleX, viewportScreen.maxX - visibleButtonWidth - Self.viewportEdgeInset)
      let clampedVisibleX = min(max(idealCenterX - (visibleButtonWidth / 2), minVisibleX), maxVisibleX)
      let panelX = clampedVisibleX - Self.shadowPadding

      let minVisibleY = viewportScreen.minY + Self.viewportEdgeInset
      let maxVisibleY = max(minVisibleY, viewportScreen.maxY - visibleButtonHeight - Self.viewportEdgeInset)

      let aboveVisibleY = firstRectOnScreen.maxY + Self.visualGap
      let belowVisibleY = lastRectOnScreen.minY - visibleButtonHeight - Self.visualGap

      let fitsAbove = aboveVisibleY >= minVisibleY && aboveVisibleY <= maxVisibleY
      let fitsBelow = belowVisibleY >= minVisibleY && belowVisibleY <= maxVisibleY

      let chosenVisibleY: CGFloat
      switch preferredEdge {
      case .belowLastLine:
        if fitsBelow {
          chosenVisibleY = belowVisibleY
        } else if fitsAbove {
          chosenVisibleY = aboveVisibleY
        } else {
          return false
        }
      case .aboveFirstLine:
        if fitsAbove {
          chosenVisibleY = aboveVisibleY
        } else if fitsBelow {
          chosenVisibleY = belowVisibleY
        } else {
          return false
        }
      }

      let panelY = chosenVisibleY - Self.shadowPadding
      panel.setFrameOrigin(NSPoint(x: round(panelX), y: round(panelY)))
      return true
    }
  }

  private struct SelectionActionPillView: View {
    let title: String
    let systemImage: String
    let tint: Color?
    let surfaceColor: Color?
    let shadowPadding: CGFloat
    let onTrigger: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var accentColor: Color {
      tint ?? Color.accentColor
    }

    private var fillColor: Color {
      if let surfaceColor {
        return surfaceColor
      }
      return colorScheme == .dark
        ? Color(nsColor: .windowBackgroundColor)
        : Color.white
    }

    var body: some View {
      Button(action: onTrigger) {
        HStack(spacing: 6) {
          SwiftUI.Image(systemName: systemImage)
            .font(.system(size: 11.5, weight: .bold))
            .foregroundStyle(accentColor)
          Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6.5)
        .background {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(fillColor)
            .overlay {
              if isHovered {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                  .fill(accentColor.opacity(0.14))
              }
            }
        }
        .overlay {
          RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(accentColor.opacity(isHovered ? 0.95 : 0.72), lineWidth: 1.25)
        }
        .shadow(
          color: Color.black.opacity(colorScheme == .dark ? 0.55 : 0.2),
          radius: 9,
          x: 0,
          y: 3
        )
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      .buttonStyle(SelectionActionButtonStyle())
      .pointerStyle(.link)
      .onHover { hovering in
        withAnimation(.easeOut(duration: 0.1)) {
          isHovered = hovering
        }
      }
      .padding(shadowPadding)
    }
  }

  private struct SelectionActionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
      configuration.label
        .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
        .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
  }
#endif
