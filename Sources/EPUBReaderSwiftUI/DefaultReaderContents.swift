import SwiftUI

public struct DefaultEPUBReaderTOCView: View {
    public let context: EPUBReaderTOCContext
    private enum Tab { case chapters, bookmarks, highlights }
    @State private var tab: Tab = .chapters
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(context: EPUBReaderTOCContext) {
        self.context = context
    }

    public var body: some View {
        let rows = context.chapterRows
        let current = context.currentChapterIndex
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                header(current: current, proxy: proxy)
                Picker("Contents", selection: $tab) {
                    Text("Chapters").tag(Tab.chapters)
                    Text("Bookmarks").tag(Tab.bookmarks)
                    if context.supportsHighlights { Text("Highlights").tag(Tab.highlights) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 22)
                .padding(.bottom, 10)

                switch tab {
                case .chapters:
                    if rows.isEmpty {
                        ReaderEmptyState(symbol: "list.bullet", title: "No chapters",
                                         detail: "This book has no table of contents.")
                    } else {
                        ChapterList(context: context, rows: rows, current: current)
                            .onAppear {
                                if let current { proxy.scrollTo(current, anchor: .center) }
                            }
                    }
                case .bookmarks:
                    BookmarkRows(bookmarks: context.bookmarks, onNavigate: context.navigateToBookmark,
                                 onDelete: context.deleteBookmark)
                case .highlights:
                    HighlightRows(context: context)
                }
            }
        }
        .background(paper.ignoresSafeArea())
        .preferredColorScheme(context.theme == .dark ? .dark : .light)
    }

    private var paper: Color {
        switch context.theme {
        case .sepia: Color(red: 0.98, green: 0.96, blue: 0.91)
        case .light: Color(uiColor: .systemBackground)
        case .dark: Color(uiColor: .secondarySystemBackground)
        }
    }

    private var readingPosition: String? {
        guard let location = context.currentLocator?.locations else { return nil }
        let index = context.seekIndex
        if let position = location.position ?? location.totalProgression.flatMap({ index.preview(at: $0)?.position }),
           index.positionCount > 0 {
            let unit = index.isFixedLayout ? "Page" : "Location"
            return "\(unit) \(position) of \(index.positionCount)"
        }
        return location.totalProgression?.formatted(.percent.precision(.fractionLength(0)))
    }

    private func header(current: Int?, proxy: ScrollViewProxy) -> some View {
        ZStack(alignment: .leading) {
            Button(action: context.dismiss) {
                Image(systemName: "xmark").font(.body.weight(.medium))
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .readerSurface(Circle(), interactive: true)
            .accessibilityLabel("Close contents")

            Group {
                if let current, readingPosition != nil {
                    Button {
                        if tab == .chapters {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                proxy.scrollTo(current, anchor: .center)
                            }
                        } else {
                            tab = .chapters
                        }
                    } label: {
                        titleBlock(canRecenter: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Show current chapter")
                } else {
                    titleBlock(canRecenter: false)
                }
            }
            .padding(.horizontal, 52)
        }
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private func titleBlock(canRecenter: Bool) -> some View {
        VStack(spacing: 3) {
            Text(context.title ?? "Contents")
                .font(.headline).lineLimit(2).multilineTextAlignment(.center)
            if let position = readingPosition {
                HStack(spacing: 5) {
                    Text(position).monospacedDigit()
                    if canRecenter { Image(systemName: "scope").imageScale(.small).accessibilityHidden(true) }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

public typealias TableOfContentsView = DefaultEPUBReaderTOCView

private struct ChapterList: View {
    let context: EPUBReaderTOCContext
    let rows: [EPUBChapterRow]
    let current: Int?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    chapter(row)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 20)
        }
    }

    private func chapter(_ row: EPUBChapterRow) -> some View {
        let index = row.id
        let selected = current == index
        let parent = !row.link.children.isEmpty
        let inset = CGFloat(min(row.depth, 5)) * 17 + 16
        let label = HStack(spacing: 14) {
            Text(row.link.title ?? "Untitled")
                .font(.body.weight(row.depth == 0 ? .semibold : .regular))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.primary.opacity(selected ? 1 : 0.84))
            Spacer(minLength: 0)
            if let number = context.seekIndex.startPosition(for: row.link) {
                Text(verbatim: String(number))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(selected ? .primary : .secondary)
                    .fixedSize()
                    .accessibilityLabel(context.seekIndex.isFixedLayout ? "Page \(number)" : "Location \(number)")
            }
        }
        .padding(.leading, inset)
        .padding(.trailing, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)

        return Group {
            if row.hasDestination {
                Button { context.navigateToLink(row.link) } label: { label }
                    .buttonStyle(.plain)
            } else {
                label
            }
        }
        .accessibilityAddTraits(parent ? .isHeader : [])
        .accessibilityAddTraits(selected ? .isSelected : [])
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color(uiColor: .label).opacity(context.theme == .dark ? 0.14 : 0.09))
                    .padding(.vertical, 1)
            }
        }
        .overlay(alignment: .top) {
            if index > 0, !selected, current != index - 1 {
                Divider().padding(.leading, inset).padding(.trailing, 16)
            }
        }
        .padding(.top, parent && index > 0 ? 8 : 0)
    }
}

private struct HighlightRows: View {
    let context: EPUBReaderTOCContext

    var body: some View {
        if context.highlights.isEmpty {
            ReaderEmptyState(symbol: "highlighter", title: "No highlights yet",
                             detail: "Select text in the book and choose Highlight.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(context.highlights) { highlight in
                        Button { context.navigateToHighlight(highlight) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                if let title = highlight.locator.title {
                                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Text(highlight.highlightText ?? "Highlight").lineLimit(4)
                                if let note = highlight.note, !note.isEmpty {
                                    Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.leading, 14)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color(uiColor: highlight.color.uiColor)).frame(width: 4)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 16)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
                .padding(.horizontal, 24)
            }
        }
    }
}

public struct DefaultBookmarkListView: View {
    let bookmarks: [EPUBBookmark]
    let onNavigate: (EPUBBookmark) -> Void
    let onDelete: (String) -> Void
    let onDismiss: () -> Void

    public init(bookmarks: [EPUBBookmark], onNavigate: @escaping (EPUBBookmark) -> Void,
                onDelete: @escaping (String) -> Void, onDismiss: @escaping () -> Void) {
        self.bookmarks = bookmarks
        self.onNavigate = onNavigate
        self.onDelete = onDelete
        self.onDismiss = onDismiss
    }

    public var body: some View {
        NavigationView {
            BookmarkRows(bookmarks: bookmarks, onNavigate: onNavigate, onDelete: onDelete)
                .navigationTitle("Bookmarks")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDismiss) }
                }
        }
        .navigationViewStyle(.stack)
    }
}

private struct BookmarkRows: View {
    let bookmarks: [EPUBBookmark]
    let onNavigate: (EPUBBookmark) -> Void
    let onDelete: (String) -> Void

    var body: some View {
        if bookmarks.isEmpty {
            ReaderEmptyState(symbol: "bookmark", title: "No bookmarks yet",
                             detail: "Tap the bookmark at the top of a page to save your place.")
        } else {
            List {
                ForEach(bookmarks) { bookmark in
                    Button { onNavigate(bookmark) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "bookmark.fill").foregroundColor(.accentColor)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(bookmark.displayTitle).font(.headline).lineLimit(2)
                                if let preview = bookmark.textPreview, !preview.isEmpty, preview != bookmark.displayTitle {
                                    Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                }
                                HStack {
                                    Text(bookmark.createdAt, style: .date)
                                    Spacer()
                                    if let progress = bookmark.progression {
                                        Text(progress, format: .percent.precision(.fractionLength(0)))
                                    }
                                }
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { offsets in offsets.map { bookmarks[$0].id }.forEach(onDelete) }
            }
            .listStyle(.plain)
        }
    }
}

private struct ReaderEmptyState: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
