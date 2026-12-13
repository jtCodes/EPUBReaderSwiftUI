import Foundation
import ReadiumShared

/// One table-of-contents entry in reading order, including non-navigable section headings.
public struct EPUBChapterRow: Identifiable, Sendable {
    /// Zero-based index in this flattened table. Multiple entries can share a URL.
    /// Use a locator to save a reading position across books or editions.
    public let id: Int
    public let link: EPUBReaderSwiftUILink
    /// Top-level entries have depth zero. Each child adds one level.
    public let depth: Int

    /// Whether the entry supplies a navigation target. This does not validate the EPUB resource.
    public let hasDestination: Bool

    /// Visits each parent before its children, preserving the publisher's order.
    public static func flatten(_ links: [EPUBReaderSwiftUILink]) -> [Self] {
        var rows: [Self] = []
        func append(_ links: [EPUBReaderSwiftUILink], depth: Int) {
            for link in links {
                let href = link.href.trimmingCharacters(in: .whitespacesAndNewlines)
                rows.append(Self(id: rows.count, link: link, depth: depth,
                                 hasDestination: !href.isEmpty && href != "#"))
                append(link.children, depth: depth + 1)
            }
        }
        append(links, depth: 0)
        return rows
    }

    /// Returns the best matching row index for a locator, or nil if no chapter matches.
    /// Pass the book's seek index to match chapters spanning multiple resources.
    public static func currentIndex(
        in rows: [Self],
        locator: EPUBReaderSwiftUILocator?,
        seekIndex: EPUBSeekIndex? = nil
    ) -> Int? {
        guard let locator else { return nil }
        let path = locator.href.removingFragment().string
        let fragment = locator.href.fragment ?? locator.locations.fragments.first
        var firstMatch: Int?
        var titleMatch: Int?
        var preceding: Int?
        for index in rows.indices where rows[index].hasDestination {
            let link = rows[index].link
            if let position = locator.locations.position,
               let start = seekIndex?.startPosition(for: link), start <= position {
                preceding = index
            }
            let resource = link.href.prefix { $0 != "#" }
            guard !resource.isEmpty, path == resource || path.hasSuffix("/" + resource)
                    || resource.hasSuffix("/" + path) else { continue }
            if let fragment, link.url().fragment == fragment { return index }
            if let title = locator.title, link.title == title, titleMatch == nil { titleMatch = index }
            if firstMatch == nil { firstMatch = index }
        }
        // A chapter can continue into a resource with no separate TOC entry.
        return titleMatch ?? firstMatch ?? preceding
    }
}
