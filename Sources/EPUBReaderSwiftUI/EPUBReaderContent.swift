import SwiftUI

/// The active text selection in a content-only reader.
public struct EPUBReaderSelection {
    public let locator: EPUBReaderSwiftUILocator
    /// Selection bounds in the book surface's coordinates, when available.
    public let frame: CGRect?
    public var text: String? { locator.text.highlight }
}

/// A book surface with no reader chrome, sheets, loading or error views, or edit menu.
/// Keep one model per mounted surface. Call `reader.open(_:at:)` to load or replace the book.
/// Your app owns presentation, preferences, highlights, bookmarks and persistence.
public struct EPUBReaderContent: View {
    @ObservedObject private var reader: EPUBReaderViewModel
    private let preferences: EPUBReaderSwiftUIPreferences
    private let highlights: [EPUBHighlight]
    private let onTap: (() -> Void)?
    private let onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)?
    private let events: ReaderContentEvents

    public init(
        reader: EPUBReaderViewModel,
        preferences: EPUBReaderSwiftUIPreferences = .init(),
        highlights: [EPUBHighlight] = [],
        onTap: (() -> Void)? = nil,
        onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil,
        onExternalURL: ((URL) -> Void)? = nil,
        onNavigationError: ((Error) -> Void)? = nil
    ) {
        self.reader = reader
        self.preferences = preferences
        self.highlights = highlights
        self.onTap = onTap
        self.onHighlightTapped = onHighlightTapped
        events = ReaderContentEvents(externalURL: onExternalURL, navigationError: onNavigationError)
    }

    public var body: some View {
        if let publication = reader.publication, let server = reader.httpServer, !reader.isLoading {
            EPUBNavigatorWrapper(
                publication: publication,
                httpServer: server,
                initialLocator: reader.currentLocator ?? reader.initialLocator,
                preferences: preferences,
                highlights: highlights,
                onHighlightCreated: nil,
                onHighlightTapped: onHighlightTapped,
                viewModel: reader,
                onTap: onTap,
                contentEvents: events
            )
            .id(ObjectIdentifier(publication))
        }
    }
}

/// Present only for the content-only API. Missing handlers never opt into default UI.
struct ReaderContentEvents {
    let externalURL: ((URL) -> Void)?
    let navigationError: ((Error) -> Void)?
}
