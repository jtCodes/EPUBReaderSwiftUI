import EPUBReaderSwiftUI
import Foundation
@preconcurrency import ReadiumShared

/// A local snapshot of what the reader was discussing when they opened chat.
public struct EPUBChatContext: Equatable, Sendable {
    public let title: String?
    public let author: String?
    public let chapter: String?
    public let precedingText: String
    public let passage: String
    public let isSelection: Bool

    static let limit = 8_000

    public init(passage: String, precedingText: String = "", title: String? = nil,
                author: String? = nil, chapter: String? = nil, isSelection: Bool = true) {
        self.title = title
        self.author = author
        self.chapter = chapter
        self.isSelection = isSelection
        let focus = passage.trimmingCharacters(in: .whitespacesAndNewlines)
        self.passage = focus
        self.precedingText = String(precedingText.suffix(max(0, Self.limit - focus.count)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var prompt: String {
        var fields: [String] = []
        if let title { fields.append("Book: \(title)") }
        if let author { fields.append("Author: \(author)") }
        if let chapter { fields.append("Chapter: \(chapter)") }
        if !precedingText.isEmpty { fields.append("Leading up to this:\n\(precedingText)") }
        fields.append((isSelection ? "Selected passage" : "Current page") + ":\n" + passage)
        return fields.joined(separator: "\n\n")
    }

    /// Captures the current selection or visible page without contacting OpenRouter.
    @MainActor
    public static func capture(from reader: EPUBReaderViewModel) async throws -> Self {
        guard let publication = reader.publication else { throw EPUBChatError.noReadingContext }
        let location = reader.currentLocator
        let selection = reader.selection
        let selected = selection?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = await reader.evaluateDocumentScript(pageScript)
        let page = result.flatMap { try? JSONDecoder().decode(Page.self, from: Data($0.utf8)) }
        let focus: String
        var before: String
        if let selected, !selected.isEmpty {
            focus = selected
            // A tap can collapse the DOM selection before WebKit answers. Never substitute
            // the rest of the page for missing selection context.
            before = page?.selected == selected ? (page?.before ?? "") : (selection?.locator.text.before ?? "")
        } else {
            guard let page, page.selected == nil, !page.visible.isEmpty else {
                throw EPUBChatError.noReadingContext
            }
            focus = String(page.visible.suffix(limit))
            before = page.before
        }
        guard focus.count <= limit else { throw EPUBChatError.textTooLong }
        let room = limit - focus.count - before.count
        if room > 0, let anchor = selection?.locator ?? location,
           let prior = await previousText(in: publication, before: anchor, limit: room) {
            before = prior + "\n\n" + before
        }
        try Task.checkCancellation()
        guard reader.publication === publication, reader.currentLocator == location else {
            throw EPUBChatError.noReadingContext
        }
        return Self(passage: focus, precedingText: before, title: reader.title, author: reader.author,
                    chapter: reader.chapterTitle, isSelection: selected?.isEmpty == false)
    }

    /// Read just the preceding spine item when the current one starts near the page.
    @MainActor
    private static func previousText(in publication: Publication, before anchor: Locator, limit: Int) async -> String? {
        let order = publication.readingOrder
        guard let index = order.firstIndexWithHREF(anchor.href.removingFragment()), index > 0 else { return nil }
        let link = order[index - 1]
        guard link.mediaType?.isHTML == true, let resource = publication.get(link),
              let start = await publication.locate(link) else { return nil }
        let iterator = HTMLResourceContentIterator(resource: resource, totalProgressionRange: { nil }, locator: start)
        var parts: [String] = []
        while !Task.isCancelled, let element = try? await iterator.next() {
            if let text = (element as? TextContentElement)?.text { parts.append(text) }
        }
        guard !parts.isEmpty else { return nil }
        return String(parts.joined(separator: "\n").suffix(limit))
    }

    struct Page: Decodable {
        let selected: String?
        let visible: String
        let before: String
    }

    // DOM order works across left-to-right and right-to-left columns. A paragraph
    // can straddle several pages, so clip its text at visible character boundaries.
    static let pageScript = #"""
    (() => {
        const selection = window.getSelection();
        const range = selection && !selection.isCollapsed ? selection.getRangeAt(0) : null;
        const clean = text => text.replace(/\s+/g, ' ').trim();
        const nodes = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        const probe = document.createRange();
        function visible(node, start, end) {
            probe.setStart(node, start);
            probe.setEnd(node, end);
            for (const r of probe.getClientRects()) {
                if (r.width && r.height && r.right > 0 && r.left < innerWidth &&
                    r.bottom > 0 && r.top < innerHeight) return true;
            }
            return false;
        }
        function boundary(node, first) {
            let low = 0, high = node.length;
            while (low + 1 < high) {
                const mid = (low + high) >> 1;
                const left = first ? visible(node, 0, mid) : !visible(node, mid, node.length);
                if (left) high = mid;
                else low = mid;
            }
            return first ? low : high;
        }
        const before = [], page = [];
        while (nodes.nextNode()) {
            const node = nodes.currentNode, parent = node.parentElement;
            if (!node.data.trim() || parent.closest('script,style,noscript,[hidden],[aria-hidden="true"]')) continue;
            if (range && range.comparePoint(node, 0) >= 0) break;
            probe.selectNodeContents(node);
            if (!probe.getClientRects().length || getComputedStyle(parent).visibility === 'hidden') continue;
            if (range) {
                if (node === range.startContainer) {
                    before.push(node.data.slice(0, range.startOffset));
                    break;
                }
                before.push(node.data);
            } else if (visible(node, 0, node.length)) {
                const start = boundary(node, true), end = boundary(node, false);
                if (!page.length) before.push(node.data.slice(0, start));
                page.push(node.data.slice(start, end));
                if (end < node.length) break;
            } else if (page.length) {
                break;
            } else {
                before.push(node.data);
            }
        }
        return JSON.stringify({
            selected: range ? clean(selection.toString()) : null,
            before: clean(before.join(' ')).slice(-16000),
            visible: clean(page.join(' ')).slice(-16000)
        });
    })()
    """#
}
