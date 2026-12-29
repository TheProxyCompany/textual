#if TEXTUAL_ENABLE_TEXT_SELECTION && canImport(AppKit)
import AppKit
import SwiftUI
import Testing
@testable import Textual

@Suite(.serialized) @MainActor struct RenderedSelectionTests {
    private func find<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        if let match = view as? View { return match }
        return view.subviews.lazy.compactMap { find(type, in: $0) }.first
    }

    /// Counts the selection-highlight pixels the view draws inside `rect`, on a 4-pixel grid.
    private func bluePixelCount(in rect: CGRect, of view: NSView) throws -> Int {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        let pixels = rect.applying(.init(scaleX: scale, y: scale)).integral
        var count = 0
        for x in stride(from: Int(pixels.minX), to: Int(pixels.maxX), by: 4) {
            for y in stride(from: Int(pixels.minY), to: Int(pixels.maxY), by: 4) {
                if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   color.blueComponent > color.redComponent + 0.1,
                   color.blueComponent > color.greenComponent + 0.03 {
                    count += 1
                }
            }
        }
        return count
    }

    @Test func highlightRemainsVisibleInNonKeyPanel() throws {
        _ = NSApplication.shared
        for dark in [true, false] {
            let content = StructuredText(markdown: "## A party worth sharing\n\nSelect a few words, or copy this entire response. Your selection stays visible even when this panel is not the key window.\n\n- First finding\n- Second finding")
                .font(.system(size: 16))
                .foregroundStyle(dark ? Color.white : Color.black)
                .textual.textSelection(.enabled)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: 320)
                .background(dark ? Color(red: 0.1, green: 0.07, blue: 0.09) : Color(red: 0.89, green: 0.86, blue: 0.74))
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: content)
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 320), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let interaction = try #require(find(NSTextInteractionView.self, in: host))
            #expect(interaction.acceptsFirstMouse(for: nil))
            #expect(interaction.model.hasText)
            func bluePixelCount() throws -> Int { try self.bluePixelCount(in: host.bounds, of: host) }
            let before = try bluePixelCount()
            interaction.selectAll(nil)
            #expect(interaction.model.selectedRange != nil)
            #expect(!interaction.model.selectionRects(for: interaction.model.selectedRange!).isEmpty)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            #expect(try bluePixelCount() > before + 100)
            for width in [430.0, 560.0, 500.0] {
                window.setContentSize(NSSize(width: width, height: 320))
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                #expect(interaction.model.selectedRange != nil)
                #expect(try bluePixelCount() > before + 100)
                let rect = try #require(interaction.model.textContentRects().dropFirst().first)
                let start = interaction.convert(CGPoint(x: rect.minX + 4, y: rect.minY + 8), to: nil)
                let end = interaction.convert(CGPoint(x: rect.minX + min(180, rect.width - 4), y: rect.minY + 8), to: nil)
                func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                    try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                }
                interaction.mouseDown(with: try event(.leftMouseDown, start))
                interaction.mouseDragged(with: try event(.leftMouseDragged, end))
                interaction.mouseUp(with: try event(.leftMouseUp, end))
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                #expect(try bluePixelCount() > before + 30)
                window.orderOut(nil)
                window.orderBack(nil)
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                #expect(try bluePixelCount() > before + 30)
                interaction.model.selectedRange = nil
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                #expect(try bluePixelCount() <= before + 5)
                interaction.selectAll(nil)
            }
        }
    }

    @Test func blockQuoteSelectionIsVisibleStaysInsideTheQuoteAndCopiesItsText() throws {
        _ = NSApplication.shared
        for dark in [true, false] {
            let content = StructuredText(markdown: "Before the quote.\n\n> First quoted paragraph that is long enough to wrap onto a second line inside the quote box.\n>\n> 1. First step\n> 2. Second step\n> 3. Third step\n>\n> - A bullet\n>\n> > A short nested quote.\n\nAfter the quote.")
                .font(.system(size: 16))
                .foregroundStyle(dark ? Color.white : Color.black)
                .textual.textSelection(.enabled)
                .padding(24)
                .frame(maxWidth: .infinity, minHeight: 480)
                .background(dark ? Color(red: 0.1, green: 0.07, blue: 0.09) : Color(red: 0.89, green: 0.86, blue: 0.74))
                .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: content)
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 480), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.contentView = host
            window.orderBack(nil)
            defer { window.orderOut(nil) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let interaction = try #require(find(NSTextInteractionView.self, in: host))
            let background = try #require(find(NSTextSelectionBackgroundView.self, in: host))
            func bluePixelCount(in rect: CGRect) throws -> Int {
                try self.bluePixelCount(in: interaction.convert(rect, to: host), of: host)
            }
            // The quote and the quote nested in it, as the areas their text is laid out in.
            let quotes = background.frames.containers.sorted { $0.width > $1.width }
            #expect(quotes.count == 2)
            let quote = try #require(quotes.first)
            let nestedQuote = try #require(quotes.last)
            #expect(quote.contains(nestedQuote))
            #expect(quote.maxX < interaction.bounds.maxX - 8)
            #expect(nestedQuote.width > quote.width - 40)
            #expect(nestedQuote.maxX < quote.maxX - 8)
            // The nested quote's box stays inside the quote's box, so the margin beside it is bare.
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            func pixel(_ point: CGPoint) -> NSColor? {
                let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                let position = interaction.convert(point, to: host)
                return bitmap.colorAt(x: Int(position.x * scale), y: Int(position.y * scale))
            }
            #expect(pixel(CGPoint(x: -12, y: nestedQuote.midY)) == pixel(CGPoint(x: -12, y: -12)))
            // To the right of each quote's text: its padding, its border, and whatever encloses it.
            let gutters = quotes.map {
                CGRect(x: $0.maxX + 1, y: $0.minY, width: interaction.bounds.maxX - $0.maxX - 1, height: $0.height)
            }
            let unselected = try bluePixelCount(in: quote)
            let nestedUnselected = try bluePixelCount(in: nestedQuote)

            interaction.selectAll(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            #expect(try bluePixelCount(in: quote) > unselected + 100)
            #expect(try bluePixelCount(in: nestedQuote) > nestedUnselected + 50)
            for gutter in gutters {
                #expect(try bluePixelCount(in: gutter) == 0)
            }
            let everything = try #require(interaction.model.selectedRange)
            let containers = [interaction.bounds] + background.frames.containers
            for selection in interaction.model.selectionRects(for: everything, containers: containers) where quote.intersects(selection.rect) {
                let container = nestedQuote.intersects(selection.rect) ? nestedQuote : quote
                #expect(selection.rect.maxX <= container.maxX + 0.5)
            }

            // Drag from the first quoted paragraph to the end of the numbered list.
            let lines = interaction.model.textContentRects()
            let paragraph = try #require(lines.dropFirst().first)
            let lastStep = try #require(lines.dropFirst(4).first)
            func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
                try #require(NSEvent.mouseEvent(with: type, location: interaction.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            let start = CGPoint(x: paragraph.minX + 1, y: paragraph.minY + 8)
            let end = CGPoint(x: lastStep.maxX + 4, y: lastStep.midY)
            interaction.mouseDown(with: try event(.leftMouseDown, start))
            interaction.mouseDragged(with: try event(.leftMouseDragged, end))
            interaction.mouseUp(with: try event(.leftMouseUp, end))
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            #expect(try bluePixelCount(in: quote) > unselected + 100)
            #expect(try bluePixelCount(in: nestedQuote) <= nestedUnselected + 5)
            for gutter in gutters {
                #expect(try bluePixelCount(in: gutter) == 0)
            }

            let copied = "First quoted paragraph that is long enough to wrap onto a second line inside the quote box.\n\n  1. First step\n  2. Second step\n  3. Third step"
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            #expect(interaction.tryToPerform(#selector(NSText.copy(_:)), with: nil))
            #expect(pasteboard.string(forType: .string) == copied)
            #expect(pasteboard.string(forType: .html) == "<blockquote>\n<p>First quoted paragraph that is long enough to wrap onto a second line inside the quote box.</p>\n<ol>\n<li>First step</li>\n<li>Second step</li>\n<li>Third step</li>\n</ol>\n</blockquote>")
            pasteboard.clearContents()
            let menu = try #require(interaction.menu(for: try event(.rightMouseDown, start)))
            let copy = try #require(menu.items.first { $0.title == "Copy" })
            interaction.perform(try #require(copy.action), with: nil)
            #expect(pasteboard.string(forType: .string) == copied)
        }
    }

    @Observable final class StreamHarness {
        var tailMarkdown = "First paragraph with a [link](https://example.com)."
    }

    struct StreamView: View {
        let harness: StreamHarness

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    StructuredText(markdown: "Historical paragraph one.\n\nHistorical paragraph two with [docs](https://example.org).")
                        .textual.textSelection(.enabled)
                    StructuredText(markdown: harness.tailMarkdown)
                        .textual.textSelection(.enabled)
                }
                .padding(16)
            }
        }
    }

    @Test func streamingWithoutSelectionDoesNotMaterializeLineFragmentsOrInvalidateUnchangedCards() throws {
        func allInteractions(in view: NSView) -> [NSTextInteractionView] {
            var result: [NSTextInteractionView] = []
            if let interaction = view as? NSTextInteractionView {
                result.append(interaction)
            }
            for subview in view.subviews {
                result.append(contentsOf: allInteractions(in: subview))
            }
            return result
        }

        _ = NSApplication.shared
        Text.Layout.resetMaterializeContentsCallCount()

        let harness = StreamHarness()
        let host = NSHostingView(rootView: StreamView(harness: harness))
        let window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        let interactions = allInteractions(in: host)
        #expect(interactions.count == 2)
        #expect(Text.Layout.materializeContentsCallCount == 0)

        let historical = interactions[0]
        let streaming = interactions[1]

        var historicalLayoutChanges = 0
        var historicalInteractionChanges = 0
        let previousHistoricalInteraction = historical.model.interactionLayoutDidChange
        historical.model.layoutDidChange = { historicalLayoutChanges += 1 }
        historical.model.interactionLayoutDidChange = {
            historicalInteractionChanges += 1
            previousHistoricalInteraction?()
        }

        var streamingLayoutChanges = 0
        streaming.model.layoutDidChange = { streamingLayoutChanges += 1 }

        Text.Layout.resetMaterializeContentsCallCount()

        let deltas = [
            " More words on the first paragraph.",
            " Even more words so this line wraps cleanly across the card.",
            "\n\nSecond paragraph starts streaming.",
            " Adding tokens to the second paragraph without touching the first.",
            "\n\n- First streamed bullet\n- Second streamed bullet",
            " with extra detail.",
        ]
        for delta in deltas {
            harness.tailMarkdown += delta
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }

        for rect in streaming.model.textContentRects() {
            _ = streaming.model.url(for: CGPoint(x: rect.midX, y: rect.midY))
        }

        #expect(Text.Layout.materializeContentsCallCount == 0)
        #expect(historicalLayoutChanges == 0)
        #expect(historicalInteractionChanges == 0)
        #expect(streamingLayoutChanges == 0)

        streaming.selectAll(nil)
        let selected = try #require(streaming.model.selectedRange)
        #expect(streaming.model.text(in: selected).contains("Second streamed bullet with extra detail."))
        #expect(Text.Layout.materializeContentsCallCount > 0)
    }
}
#endif
