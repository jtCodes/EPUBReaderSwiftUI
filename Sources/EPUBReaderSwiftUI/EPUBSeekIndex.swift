import ReadiumShared

/// A seek destination. Reflowable positions are stable Readium locations, independent of font size.
public struct EPUBSeekPreview: Sendable {
    public let chapterTitle: String?
    public let position: Int
    public let positionCount: Int
    public let isFixedLayout: Bool
}

/// Cached when the book opens so dragging never has to query the publication or the web view.
public struct EPUBSeekIndex: Sendable {
    private struct Section: Sendable {
        let title: String?
        let start: Double
        let positions: [Locator]
    }

    private let sections: [Section]
    private let chapterStarts: [String: Int]
    public let positionCount: Int
    public let isFixedLayout: Bool

    init(positions: [[Locator]] = [], chapters: [EPUBChapterRow] = [], isFixedLayout: Bool = false) {
        self.isFixedLayout = isFixedLayout
        var titles: [String: String] = [:]
        var firstLink: [String: String] = [:]
        for chapter in chapters where chapter.hasDestination {
            let path = chapter.link.url().removingFragment().string
            if firstLink[path] == nil { firstLink[path] = chapter.link.href }
            if let title = chapter.link.title, !title.isEmpty, titles[path] == nil { titles[path] = title }
        }
        var starts: [String: Int] = [:]

        var sections: [Section] = []
        var count = 0
        var title: String?
        for group in positions {
            guard let first = group.first, let start = first.locations.totalProgression else { continue }
            // One chapter may span several consecutive EPUB resources.
            let path = first.href.removingFragment().string
            title = titles[path] ?? first.title ?? title
            if let href = firstLink[path], starts[href] == nil { starts[href] = first.locations.position }
            sections.append(Section(title: title, start: start, positions: group))
            count += group.count
        }
        chapterStarts = starts
        self.sections = sections
        positionCount = count
    }

    /// The starting page or location of a TOC resource. Readium does not supply separate
    /// positions for subsequent fragment links within the same resource.
    public func startPosition(for link: EPUBReaderSwiftUILink) -> Int? {
        chapterStarts[link.href]
    }

    /// Synchronous, with no change to the current reading position.
    public func preview(at progression: Double) -> EPUBSeekPreview? {
        guard let (section, location) = destination(at: progression),
              let position = location.locations.position else { return nil }
        return EPUBSeekPreview(chapterTitle: sections[section].title, position: position,
                               positionCount: positionCount, isFixedLayout: isFixedLayout)
    }

    func locator(at progression: Double) -> Locator? {
        guard let (index, position) = destination(at: progression) else { return nil }
        let start = sections[index].start
        let end = index + 1 < sections.count ? sections[index + 1].start : 1
        var locator = position
        locator.locations.totalProgression = progression
        // Preserve sub-position accuracy in a reflowable chapter, including its last screen.
        locator.locations.progression = !isFixedLayout && end > start ? (progression - start) / (end - start) : 0
        return locator
    }

    private func destination(at progression: Double) -> (Int, Locator)? {
        guard (0...1).contains(progression), let first = sections.first, progression >= first.start else { return nil }
        // Both arrays are in reading order. At an exact boundary select the new chapter.
        func floorIndex(count: Int, start: (Int) -> Double) -> Int {
            var low = 0, high = count
            while high - low > 1 {
                let mid = low + (high - low) / 2
                if start(mid) <= progression { low = mid } else { high = mid }
            }
            return low
        }
        let section = floorIndex(count: sections.count) { sections[$0].start }
        let positions = sections[section].positions
        let index = floorIndex(count: positions.count) { positions[$0].locations.totalProgression ?? 1 }
        return (section, positions[index])
    }
}
