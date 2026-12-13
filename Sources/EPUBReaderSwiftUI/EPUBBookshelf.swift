import SwiftUI

/// Everything needed to resume a book. Store this value under a stable book ID.
public struct EPUBReadingState: Codable, Equatable {
    public var locator: EPUBReaderSwiftUILocator?
    public var preferences: EPUBReaderSwiftUIPreferences
    public var bookmarks: [EPUBBookmark]
    public var highlights: [EPUBHighlight]

    public init(locator: EPUBReaderSwiftUILocator? = nil,
                preferences: EPUBReaderSwiftUIPreferences = .init(),
                bookmarks: [EPUBBookmark] = [], highlights: [EPUBHighlight] = []) {
        self.locator = locator
        self.preferences = preferences
        self.bookmarks = bookmarks
        self.highlights = highlights
    }

    private enum CodingKeys: CodingKey { case locator, preferences, bookmarks, highlights }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let json = try values.decodeIfPresent(String.self, forKey: .locator) {
            guard let position = try EPUBReaderSwiftUILocator(jsonString: json) else {
                throw DecodingError.dataCorruptedError(forKey: .locator, in: values,
                                                       debugDescription: "Invalid EPUB locator")
            }
            locator = position
        }
        preferences = try values.decode(EPUBReaderSwiftUIPreferences.self, forKey: .preferences)
        bookmarks = try values.decode([EPUBBookmark].self, forKey: .bookmarks)
        highlights = try values.decode([EPUBHighlight].self, forKey: .highlights)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        if let locator {
            guard let json = locator.jsonString else {
                throw EncodingError.invalidValue(locator, .init(codingPath: encoder.codingPath,
                                                               debugDescription: "Invalid EPUB locator"))
            }
            try values.encode(json, forKey: .locator)
        }
        try values.encode(preferences, forKey: .preferences)
        try values.encode(bookmarks, forKey: .bookmarks)
        try values.encode(highlights, forKey: .highlights)
    }
}

extension EPUBSource: Identifiable {
    public var id: String {
        switch self {
        case .fileURL(let url): return url.absoluteString
        case .remoteURL(let url, _): return url
        }
    }
}

struct ShelfOrigin<ID: Hashable>: Hashable {
    let book: ID
    let bookmark: String?
    var sourceID: AnyHashable? = nil

    func resolved(in bookmarks: [EPUBBookmark]) -> Self {
        guard let bookmark, !bookmarks.contains(where: { $0.id == bookmark }) else { return self }
        return Self(book: book, bookmark: nil)
    }
}

/// A book in the caller's layout. Use button() for the cover or a bookmark row.
public struct EPUBBookshelfEntry<Book: Identifiable>: Identifiable {
    public let book: Book
    public var id: Book.ID { book.id }
    @Binding public var state: EPUBReadingState
    public let isPresented: Bool
    fileprivate let namespace: Namespace.ID
    fileprivate let present: (EPUBBookmark?, AnyHashable?) -> Void

    /// Open from an existing control marked with the matching transition source.
    public func open(at bookmark: EPUBBookmark? = nil, sourceID: AnyHashable? = nil) {
        present(bookmark, sourceID)
    }

    @MainActor public func button<Label: View>(
        at bookmark: EPUBBookmark? = nil, sourceID: AnyHashable? = nil,
        cornerRadius: CGFloat? = nil, @ViewBuilder label: () -> Label
    ) -> some View {
        Button { open(at: bookmark, sourceID: sourceID) } label: {
            label().epubReaderTransitionSource(self, at: bookmark, sourceID: sourceID, cornerRadius: cornerRadius)
        }
        .buttonStyle(.plain)
    }
}

public extension View {
    /// Mark an existing button or thumbnail without adding another tap gesture.
    func epubReaderTransitionSource<Book>(
        _ entry: EPUBBookshelfEntry<Book>, at bookmark: EPUBBookmark? = nil,
        sourceID: AnyHashable? = nil, cornerRadius: CGFloat? = nil
    ) -> some View {
        epubReaderTransitionSource(
            id: ShelfOrigin(book: entry.id, bookmark: bookmark?.id, sourceID: sourceID),
            in: entry.namespace, cornerRadius: cornerRadius
        )
    }
}

/// Passed to a custom full-screen reader. The shelf opens the book and tracks its position.
public struct EPUBBookshelfSession<Book> {
    public let book: Book
    public let reader: EPUBReaderViewModel
    @Binding public var state: EPUBReadingState
    public let close: () -> Void

    @MainActor public func content(
        onTap: (() -> Void)? = nil,
        onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil,
        onExternalURL: ((URL) -> Void)? = nil,
        onNavigationError: ((Error) -> Void)? = nil
    ) -> EPUBReaderContent {
        EPUBReaderContent(reader: reader, preferences: state.preferences, highlights: state.highlights,
                          onTap: onTap, onHighlightTapped: onHighlightTapped,
                          onExternalURL: onExternalURL, onNavigationError: onNavigationError)
    }
}

/// Owns reader presentation and per-book state. The caller supplies the shelf layout.
public struct EPUBBookshelf<Book: Identifiable, Content: View>: View {
    private let books: [Book]
    private let source: (Book) -> EPUBSource
    private let layout: ([EPUBBookshelfEntry<Book>]) -> Content
    private var selection: Binding<Book.ID?>?
    private var states: Binding<[Book.ID: EPUBReadingState]>?
    private var zoomEnabled = true
    private var customReader: ((EPUBBookshelfSession<Book>) -> AnyView)?
    @Namespace private var namespace
    @State private var selectedID: Book.ID?
    @State private var localStates: [Book.ID: EPUBReadingState] = [:]
    @State private var origin: ShelfOrigin<Book.ID>?

    public init(books: [Book], source: @escaping (Book) -> EPUBSource,
                @ViewBuilder content: @escaping ([EPUBBookshelfEntry<Book>]) -> Content) {
        self.books = books
        self.source = source
        self.layout = content
    }

    public init(source: EPUBSource,
                @ViewBuilder content: @escaping (EPUBBookshelfEntry<EPUBSource>) -> Content) where Book == EPUBSource {
        self.init(books: [source], source: { $0 }) { entries in content(entries[0]) }
    }

    /// Set a book ID to open it programmatically. Set nil to dismiss.
    public func selection(_ binding: Binding<Book.ID?>) -> Self {
        var shelf = self
        shelf.selection = binding
        return shelf
    }

    /// Supply a dictionary to restore or persist reading state outside this view.
    public func readingStates(_ binding: Binding<[Book.ID: EPUBReadingState]>) -> Self {
        var shelf = self
        shelf.states = binding
        return shelf
    }

    public func zoomTransitionEnabled(_ enabled: Bool) -> Self {
        var shelf = self
        shelf.zoomEnabled = enabled
        return shelf
    }

    /// Replace the entire reader interface, including loading, errors and selection actions.
    public func reader<Reader: View>(@ViewBuilder _ build: @escaping (EPUBBookshelfSession<Book>) -> Reader) -> Self {
        var shelf = self
        shelf.customReader = { AnyView(build($0)) }
        return shelf
    }

    func state(for id: Book.ID) -> Binding<EPUBReadingState> {
        let store = states ?? $localStates
        return Binding(get: { store.wrappedValue[id] ?? EPUBReadingState() },
                       set: { store.wrappedValue[id] = $0 })
    }

    public var body: some View {
        let selected = selection ?? $selectedID
        let item = Binding<Book?>(
            get: { books.first { $0.id == selected.wrappedValue } },
            set: { selected.wrappedValue = $0?.id }
        )
        let entries = books.map { book in
            EPUBBookshelfEntry(book: book, state: state(for: book.id),
                               isPresented: selected.wrappedValue == book.id, namespace: namespace) { bookmark, sourceID in
                origin = ShelfOrigin(book: book.id, bookmark: bookmark?.id, sourceID: sourceID)
                selected.wrappedValue = book.id
            }
        }
        layout(entries)
            .epubReaderCover(item: item, sourceID: { book in
                guard let origin, origin.book == book.id else {
                    return ShelfOrigin(book: book.id, bookmark: nil)
                }
                return origin.resolved(in: state(for: book.id).wrappedValue.bookmarks)
            }, in: namespace, zoomEnabled: zoomEnabled, onDismiss: {
                if selected.wrappedValue == nil { origin = nil }
            }) { book in
                let reading = state(for: book.id)
                let bookmark = reading.wrappedValue.bookmarks.first {
                    origin?.book == book.id && $0.id == origin?.bookmark
                }
                let start = bookmark?.locator ?? reading.wrappedValue.locator
                let close = { selected.wrappedValue = nil }
                Group {
                    if let customReader {
                        CustomShelfReader(book: book, source: source(book), start: start,
                                          state: reading, close: close, build: customReader)
                    } else {
                        EPUBReaderView(
                            source: source(book), initialLocator: start,
                            initialPreferences: reading.wrappedValue.preferences,
                            highlights: reading.highlights,
                            onHighlightCreated: { reading.wrappedValue.highlights.append($0) },
                            bookmarks: reading.bookmarks,
                            onClose: { locator, preferences in
                                if let locator { reading.wrappedValue.locator = locator }
                                reading.wrappedValue.preferences = preferences
                                close()
                            }
                        )
                        .trackingReadingState(reading)
                    }
                }
                .id(book.id)
            }
    }
}

private struct CustomShelfReader<Book>: View {
    let book: Book
    let source: EPUBSource
    let start: EPUBReaderSwiftUILocator?
    @Binding var state: EPUBReadingState
    let close: () -> Void
    let build: (EPUBBookshelfSession<Book>) -> AnyView
    @StateObject private var reader = EPUBReaderViewModel()

    var body: some View {
        build(EPUBBookshelfSession(book: book, reader: reader, state: $state, close: close))
            .modifier(ReaderDismissHandler(dismiss: close))
            .task { await reader.open(source, at: start) }
            .onChange(of: reader.currentLocator) { if let locator = $0 { state.locator = locator } }
    }
}
