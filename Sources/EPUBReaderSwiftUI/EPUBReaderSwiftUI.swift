// The Swift Programming Language
// https://docs.swift.org/swift-book
import SwiftUI
import Combine
import WebKit
@_exported @preconcurrency import ReadiumShared
@preconcurrency import ReadiumNavigator
@preconcurrency import ReadiumStreamer
import ReadiumAdapterGCDWebServer

// MARK: - Public Type Aliases
/// Re-exported so users don't need `import ReadiumShared` for basic usage.
public typealias EPUBReaderSwiftUILocator = Locator
public typealias EPUBReaderSwiftUILink = ReadiumShared.Link

// MARK: - Highlight Types

/// A color for a user highlight.
public enum EPUBHighlightColor: String, Codable, CaseIterable, Sendable {
    case yellow, green, blue, red, purple

    /// Maps to a UIColor for Readium's Decoration tint.
    public var uiColor: UIColor {
        switch self {
        case .yellow: return .systemYellow
        case .green:  return .systemGreen
        case .blue:   return .systemBlue
        case .red:    return .systemRed
        case .purple: return .systemPurple
        }
    }
}

/// The visual style of a highlight decoration.
public enum EPUBHighlightStyle: String, Codable, Sendable {
    case highlight
    case underline
}

/// A user highlight in a publication.
///
/// Readium only renders highlights — your app is responsible for persisting them.
/// Pass highlights in via a `Binding<[EPUBHighlight]>` and the library will
/// render them using Readium's Decoration API.
public struct EPUBHighlight: Identifiable, Equatable, Hashable {
    public var id: String
    public var locator: Locator
    public var color: EPUBHighlightColor
    public var style: EPUBHighlightStyle
    /// An optional user note attached to the highlight.
    public var note: String?

    /// The highlighted text, if available.
    public var highlightText: String? {
        locator.text.highlight
    }

    public init(
        id: String = UUID().uuidString,
        locator: Locator,
        color: EPUBHighlightColor = .yellow,
        style: EPUBHighlightStyle = .highlight,
        note: String? = nil
    ) {
        self.id = id
        self.locator = locator
        self.color = color
        self.style = style
        self.note = note
    }
}

// MARK: - EPUBHighlight + Codable
// Readium's `Locator` does not conform to `Codable`; it uses custom
// JSON serialisation via `jsonString` / `init(jsonString:)`.  We bridge
// that here so consumers can still encode / decode `EPUBHighlight`
// with standard `JSONEncoder` / `JSONDecoder`.
extension EPUBHighlight: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, locatorJSON, color, style, note
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(color, forKey: .color)
        try container.encode(style, forKey: .style)
        try container.encodeIfPresent(note, forKey: .note)

        // Serialize Locator via Readium's own JSON representation.
        guard let locatorString = locator.jsonString else {
            throw EncodingError.invalidValue(locator, .init(
                codingPath: encoder.codingPath,
                debugDescription: "Locator could not be serialized to JSON string"
            ))
        }
        try container.encode(locatorString, forKey: .locatorJSON)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        color = try container.decode(EPUBHighlightColor.self, forKey: .color)
        style = try container.decode(EPUBHighlightStyle.self, forKey: .style)
        note = try container.decodeIfPresent(String.self, forKey: .note)

        let locatorString = try container.decode(String.self, forKey: .locatorJSON)
        guard let loc = try Locator(jsonString: locatorString) else {
            throw DecodingError.dataCorruptedError(
                forKey: .locatorJSON,
                in: container,
                debugDescription: "Invalid Locator JSON string"
            )
        }
        locator = loc
    }

    /// Converts to a Readium `Decoration` for rendering.
    func toDecoration(isActive: Bool = false) -> Decoration {
        let decoStyle: Decoration.Style
        switch style {
        case .highlight:
            decoStyle = .highlight(tint: color.uiColor, isActive: isActive)
        case .underline:
            decoStyle = .underline(tint: color.uiColor, isActive: isActive)
        }
        return Decoration(id: id, locator: locator, style: decoStyle)
    }
}

/// Event fired when the user taps an existing highlight.
public struct EPUBHighlightTapEvent {
    /// The tapped highlight.
    public let highlight: EPUBHighlight
    /// The bounding rect of the highlight in the navigator view's coordinate space.
    /// Useful for anchoring a popover.
    public let rect: CGRect?
}

// MARK: - Bookmark Types

/// A user bookmark in a publication.
///
/// Your app owns the `[EPUBBookmark]` array and is responsible for persisting it.
/// Pass bookmarks in via a `Binding<[EPUBBookmark]>` and the library will
/// expose toggle/query actions through `EPUBReaderOverlayContext`.
public struct EPUBBookmark: Identifiable, Equatable, Hashable {
    public var id: String
    public var locator: Locator
    public var createdAt: Date
    /// Explicit chapter title, set when the bookmark is created.
    /// Falls back to `locator.title` if not provided.
    public var title: String?
    /// A short text preview captured from the page when the bookmark was created.
    public var textPreview: String?

    /// The chapter title — prefers the explicit `title`, then the locator's title.
    public var chapterTitle: String? {
        if let t = title, !t.isEmpty { return t }
        if let t = locator.title, !t.isEmpty { return t }
        return nil
    }

    /// A display label: chapter title if available, otherwise a text preview
    /// from the bookmarked position, or a progression percentage as last resort.
    public var displayTitle: String {
        if let t = chapterTitle { return t }
        if let t = textPreview, !t.isEmpty { return t }
        if let prog = progression { return "Page at \(Int(prog * 100))%" }
        return "Bookmark"
    }

    /// The total reading progression at the bookmark (0.0–1.0).
    public var progression: Double? {
        locator.locations.totalProgression
    }

    public init(
        id: String = UUID().uuidString,
        locator: Locator,
        title: String? = nil,
        textPreview: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.locator = locator
        self.title = title
        self.textPreview = textPreview
        self.createdAt = createdAt
    }
}

// MARK: - EPUBBookmark + Codable
extension EPUBBookmark: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, locatorJSON, createdAt, title, textPreview
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(textPreview, forKey: .textPreview)

        guard let locatorString = locator.jsonString else {
            throw EncodingError.invalidValue(locator, .init(
                codingPath: encoder.codingPath,
                debugDescription: "Locator could not be serialized to JSON string"
            ))
        }
        try container.encode(locatorString, forKey: .locatorJSON)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        textPreview = try container.decodeIfPresent(String.self, forKey: .textPreview)

        let locatorString = try container.decode(String.self, forKey: .locatorJSON)
        guard let loc = try Locator(jsonString: locatorString) else {
            throw DecodingError.dataCorruptedError(
                forKey: .locatorJSON,
                in: container,
                debugDescription: "Invalid Locator JSON string"
            )
        }
        locator = loc
    }
}

// MARK: - Default Highlight Edit Sheet
/// Built-in sheet for editing or deleting a highlight (color, style, note, delete).
/// Shown automatically when the user taps a highlight and no custom
/// `onHighlightTapped` handler is provided.
public struct DefaultHighlightEditSheet: View {
    let highlight: EPUBHighlight
    let onChangeColor: (EPUBHighlightColor) -> Void
    let onToggleStyle: () -> Void
    let onUpdateNote: (String?) -> Void
    let onDelete: () -> Void
    let onDismiss: () -> Void

    @State private var noteText: String = ""

    public init(
        highlight: EPUBHighlight,
        onChangeColor: @escaping (EPUBHighlightColor) -> Void,
        onToggleStyle: @escaping () -> Void,
        onUpdateNote: @escaping (String?) -> Void,
        onDelete: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.highlight = highlight
        self.onChangeColor = onChangeColor
        self.onToggleStyle = onToggleStyle
        self.onUpdateNote = onUpdateNote
        self.onDelete = onDelete
        self.onDismiss = onDismiss
        _noteText = State(initialValue: highlight.note ?? "")
    }

    @State private var confirmDelete = false

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Image(systemName: "trash").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Delete highlight")
                .confirmationDialog("Delete this highlight and its note?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Delete highlight", role: .destructive, action: onDelete)
                }

                Spacer()
                Text("Highlight").font(.headline)
                Spacer()
                Button("Done") {
                    let trimmed = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                    onUpdateNote(trimmed.isEmpty ? nil : trimmed)
                    onDismiss()
                }
                .font(.body.weight(.semibold))
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let text = highlight.highlightText {
                        Text(text)
                            .font(.system(.body, design: .serif))
                            .lineLimit(3)
                            .padding(.leading, 12)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color(highlight.color.uiColor)).frame(width: 4)
                            }
                    }

                    HStack(spacing: 4) {
                        ForEach(EPUBHighlightColor.allCases, id: \.self) { color in
                            let selected = highlight.color == color
                            Button { onChangeColor(color) } label: {
                                Circle().fill(Color(color.uiColor))
                                    .frame(width: 32, height: 32)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark").font(.footnote.bold())
                                                .foregroundColor(color == .purple || color == .blue ? .white : .black)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(color.rawValue.capitalized)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }

                    Picker("Style", selection: Binding(
                        get: { highlight.style },
                        set: { if $0 != highlight.style { onToggleStyle() } }
                    )) {
                        Text("Highlight").tag(EPUBHighlightStyle.highlight)
                        Text("Underline").tag(EPUBHighlightStyle.underline)
                    }
                    .pickerStyle(.segmented)

                    TextEditor(text: $noteText)
                        .frame(minHeight: 96)
                        .padding(6)
                        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(uiColor: .separator), lineWidth: 0.5))
                        .overlay(alignment: .topLeading) {
                            if noteText.isEmpty {
                                Text("Add a note…").foregroundStyle(.secondary)
                                    .padding(.horizontal, 11).padding(.vertical, 14)
                                    .allowsHitTesting(false)
                            }
                        }
                        .accessibilityLabel("Note")
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
        }
        .interactiveDismissDisabled(noteText != (highlight.note ?? ""))
    }
}

// MARK: - TOC Context
/// All the state and actions available to a custom table of contents view.
public struct EPUBReaderTOCContext {
    public let title: String?
    public let seekIndex: EPUBSeekIndex
    public let theme: EPUBReaderTheme
    /// Top-level entries in publication order. Each entry may have nested `.children`.
    public let tableOfContents: [EPUBReaderSwiftUILink]
    /// All entries, including nested chapters and section headings, in reading order.
    public let chapterRows: [EPUBChapterRow]
    /// The matching index in chapterRows, or nil when the location is unknown.
    public let currentChapterIndex: Int?
    /// The reader's current locator (href, title, progression, etc.).
    public let currentLocator: EPUBReaderSwiftUILocator?
    /// Call this with a TOC link to navigate to it.
    public let navigateToLink: (EPUBReaderSwiftUILink) -> Void
    public let bookmarks: [EPUBBookmark]
    public let navigateToBookmark: (EPUBBookmark) -> Void
    public let deleteBookmark: (String) -> Void
    public let highlights: [EPUBHighlight]
    public let supportsHighlights: Bool
    public let navigateToHighlight: (EPUBHighlight) -> Void
    /// Dismiss the TOC sheet.
    public let dismiss: () -> Void
}

// MARK: - EPUB Source
public enum EPUBSource {
    /// A local file URL pointing to an .epub file already on disk.
    case fileURL(URL)
    /// A remote URL string. The package will download and cache the file automatically.
    case remoteURL(String, useCache: Bool = true)
}

// MARK: - Overlay Context
/// All the state and actions available to a custom reader overlay.
public struct EPUBReaderOverlayContext {
    // Book metadata
    public let title: String?
    public let author: String?

    // Reading state
    public let currentLocator: EPUBReaderSwiftUILocator?
    public let chapterTitle: String?
    public let tableOfContents: [EPUBReaderSwiftUILink]
    /// All entries, including nested chapters and section headings, in reading order.
    public let chapterRows: [EPUBChapterRow]
    /// The matching index in chapterRows, or nil when the location is unknown.
    public let currentChapterIndex: Int?
    /// Navigate directly from an inline chapter list without presenting the contents sheet.
    public let navigateToLink: (EPUBReaderSwiftUILink) -> Void
    public let seekIndex: EPUBSeekIndex
    public var totalProgression: Double? { currentLocator?.locations.totalProgression }

    // Controls visibility (toggled by tapping the page)
    public let showControls: Bool

    // Font size — bind to a Slider or stepper in your overlay
    public var fontSize: Binding<Double>
    public var theme: Binding<EPUBReaderTheme>
    /// Paragraph alignment is available for reflowable books.
    public var textAlignment: Binding<EPUBTextAlignment>
    public let supportsTextAlignment: Bool

    // Bookmarks
    /// Whether the current page/chapter has a bookmark.
    public let isCurrentPageBookmarked: Bool
    /// All bookmarks (read-only snapshot for listing in custom overlays).
    public let bookmarks: [EPUBBookmark]
    /// Adds or removes the bookmark at the current page.
    public let toggleBookmark: () -> Void
    /// Opens the built-in bookmarks list sheet.
    public let showBookmarkList: () -> Void
    /// Navigate to a specific locator (e.g. a bookmark's locator).
    public let navigateToLocator: (Locator) -> Void
    /// Delete a bookmark by its ID.
    public let deleteBookmark: (String) -> Void

    // Actions
    public let close: () -> Void
    public let showTableOfContents: () -> Void
    public let toggleControls: () -> Void
    /// Navigate to a specific overall progression (0.0 → 1.0).
    public let goToProgression: (Double) -> Void
}

// MARK: - EPUBReaderView
public struct EPUBReaderView<Overlay: View, TOCView: View>: View {
    let source: EPUBSource
    let initialLocator: Locator?
    let onClose: (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void
    let overlay: (EPUBReaderOverlayContext) -> Overlay
    let tocView: (EPUBReaderTOCContext) -> TOCView

    // Highlight support
    @Binding var highlights: [EPUBHighlight]
    let onHighlightCreated: ((EPUBHighlight) -> Void)?
    let onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)?

    // Bookmark support
    private let bookmarkStore: Binding<[EPUBBookmark]>?
    @State private var localBookmarks: [EPUBBookmark] = []
    private var bookmarks: [EPUBBookmark] {
        get { (bookmarkStore ?? $localBookmarks).wrappedValue }
        nonmutating set { (bookmarkStore ?? $localBookmarks).wrappedValue = newValue }
    }

    @MainActor @StateObject private var viewModel = EPUBReaderViewModel()
    @State private var preferences: EPUBReaderSwiftUIPreferences
    private var readingState: Binding<EPUBReadingState>?

    // Keep a managed shelf in sync even when the host dismisses via its selection binding.
    func trackingReadingState(_ state: Binding<EPUBReadingState>) -> Self {
        var reader = self
        reader.readingState = state
        return reader
    }

    @State private var showControls = Overlay.self == DefaultEPUBReaderOverlay.self
    @State private var loadAttempt = 0
    @State private var firstPageWaitExpired = false
    @State private var showTOC = false
    @State private var showBookmarkList = false
    private var currentLocator: Locator? { viewModel.currentLocator }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func toggleControls() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
    }

    // Internal state for the built-in highlight popover
    @State private var editingHighlight: EPUBHighlight?
    @State private var showHighlightPopover = false
    @State private var highlightPopoverAnchor: CGPoint = .zero

    /// Initialize with an `EPUBSource`, a custom overlay, and a custom TOC view.
    public init(
        source: EPUBSource,
        initialLocator: EPUBReaderSwiftUILocator? = nil,
        initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(),
        highlights: Binding<[EPUBHighlight]> = .constant([]),
        onHighlightCreated: ((EPUBHighlight) -> Void)? = nil,
        onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil,
        bookmarks: Binding<[EPUBBookmark]>? = nil,
        onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void,
        @ViewBuilder overlay: @escaping (EPUBReaderOverlayContext) -> Overlay,
        @ViewBuilder tocView: @escaping (EPUBReaderTOCContext) -> TOCView
    ) {
        self.source = source
        self.initialLocator = initialLocator
        self._highlights = highlights
        self.onHighlightCreated = onHighlightCreated
        self.onHighlightTapped = onHighlightTapped
        self.bookmarkStore = bookmarks
        self.onClose = onClose
        self.overlay = overlay
        self.tocView = tocView
        _preferences = State(initialValue: initialPreferences)
    }

    /// Convenience: remote URL with custom overlay and TOC.
    public init(remoteURL: String, useCache: Bool = true, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder overlay: @escaping (EPUBReaderOverlayContext) -> Overlay, @ViewBuilder tocView: @escaping (EPUBReaderTOCContext) -> TOCView) {
        self.init(source: .remoteURL(remoteURL, useCache: useCache), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: overlay, tocView: tocView)
    }

    /// Convenience: local file URL with custom overlay and TOC.
    public init(url: URL, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder overlay: @escaping (EPUBReaderOverlayContext) -> Overlay, @ViewBuilder tocView: @escaping (EPUBReaderTOCContext) -> TOCView) {
        self.init(source: .fileURL(url), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: overlay, tocView: tocView)
    }
}

// MARK: - Default overlay + default TOC inits (fully backward-compatible)
extension EPUBReaderView where Overlay == DefaultEPUBReaderOverlay, TOCView == DefaultEPUBReaderTOCView {

    public init(source: EPUBSource, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void) {
        self.init(source: source, initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: { DefaultEPUBReaderOverlay(context: $0) }, tocView: { DefaultEPUBReaderTOCView(context: $0) })
    }

    public init(remoteURL: String, useCache: Bool = true, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void) {
        self.init(source: .remoteURL(remoteURL, useCache: useCache), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose)
    }

    public init(url: URL, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void) {
        self.init(source: .fileURL(url), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose)
    }
}

// MARK: - Default overlay + custom TOC
extension EPUBReaderView where Overlay == DefaultEPUBReaderOverlay {

    public init(source: EPUBSource, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder tocView: @escaping (EPUBReaderTOCContext) -> TOCView) {
        self.init(source: source, initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: { DefaultEPUBReaderOverlay(context: $0) }, tocView: tocView)
    }

    public init(remoteURL: String, useCache: Bool = true, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder tocView: @escaping (EPUBReaderTOCContext) -> TOCView) {
        self.init(source: .remoteURL(remoteURL, useCache: useCache), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, tocView: tocView)
    }

    public init(url: URL, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder tocView: @escaping (EPUBReaderTOCContext) -> TOCView) {
        self.init(source: .fileURL(url), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, tocView: tocView)
    }
}

// MARK: - Custom overlay + default TOC
extension EPUBReaderView where TOCView == DefaultEPUBReaderTOCView {

    public init(source: EPUBSource, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder overlay: @escaping (EPUBReaderOverlayContext) -> Overlay) {
        self.init(source: source, initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: overlay, tocView: { DefaultEPUBReaderTOCView(context: $0) })
    }

    public init(remoteURL: String, useCache: Bool = true, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder overlay: @escaping (EPUBReaderOverlayContext) -> Overlay) {
        self.init(source: .remoteURL(remoteURL, useCache: useCache), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: overlay)
    }

    public init(url: URL, initialLocator: EPUBReaderSwiftUILocator? = nil, initialPreferences: EPUBReaderSwiftUIPreferences = EPUBReaderSwiftUIPreferences(), highlights: Binding<[EPUBHighlight]> = .constant([]), onHighlightCreated: ((EPUBHighlight) -> Void)? = nil, onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? = nil, bookmarks: Binding<[EPUBBookmark]>? = nil, onClose: @escaping (EPUBReaderSwiftUILocator?, EPUBReaderSwiftUIPreferences) -> Void, @ViewBuilder overlay: @escaping (EPUBReaderOverlayContext) -> Overlay) {
        self.init(source: .fileURL(url), initialLocator: initialLocator, initialPreferences: initialPreferences, highlights: highlights, onHighlightCreated: onHighlightCreated, onHighlightTapped: onHighlightTapped, bookmarks: bookmarks, onClose: onClose, overlay: overlay)
    }
}

// MARK: - EPUBReaderView body & helpers
extension EPUBReaderView {
    private func dismissReader() {
        onClose(currentLocator ?? initialLocator, preferences)
    }

    public var body: some View {
        let usesDefaultControls = Overlay.self == DefaultEPUBReaderOverlay.self
        let paper = SwiftUI.Color(uiColor: usesDefaultControls ? preferences.theme.pageBackground : .systemBackground)
        let waitingForPage = usesDefaultControls && currentLocator == nil && !firstPageWaitExpired
        let showLoading = viewModel.isLoading || viewModel.publication == nil || viewModel.httpServer == nil || waitingForPage
        return ZStack {
            paper.ignoresSafeArea()

            if let error = viewModel.error {
                ReaderLoadStatus(message: error, dismiss: dismissReader, retry: {
                    firstPageWaitExpired = false
                    loadAttempt += 1
                })
            } else {
                // Mount Readium immediately. Opening the publication precedes rendering its first page.
                if !viewModel.isLoading, let publication = viewModel.publication, let server = viewModel.httpServer {
                    readerContent(publication: publication, server: server)
                        .accessibilityHidden(waitingForPage)
                        .allowsHitTesting(!waitingForPage)
                        .task(id: waitingForPage) {
                            // Some publications never report a location. Never block reading on one.
                            guard waitingForPage else { return }
                            try? await Task.sleep(nanoseconds: 800_000_000)
                            if !Task.isCancelled { firstPageWaitExpired = true }
                        }
                }

                // Keep the loading layer above the page throughout its removal.
                ZStack {
                    if showLoading {
                        ReaderLoadStatus(message: viewModel.loadingMessage, dismiss: dismissReader, retry: nil)
                            .background(paper.ignoresSafeArea())
                            .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    }
                }
                .zIndex(1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showLoading)
            }
        }
        // Set the default controls' appearance before the overlay mounts, including during zoom.
        .preferredColorScheme(usesDefaultControls ? preferences.theme.readerColorScheme : nil)
        .modifier(ReaderDismissHandler(dismiss: dismissReader))
        .task(id: loadAttempt) {
            await viewModel.loadEPUB(source: source, initialLocator: initialLocator)
        }
        .onChange(of: currentLocator) { locator in
            if let locator { readingState?.wrappedValue.locator = locator }
        }
        .onChange(of: preferences) { readingState?.wrappedValue.preferences = $0 }
        .sheet(isPresented: $showTOC) {
            tocView(EPUBReaderTOCContext(
                title: viewModel.title,
                seekIndex: viewModel.seekIndex,
                theme: preferences.theme,
                tableOfContents: viewModel.tableOfContents,
                chapterRows: viewModel.chapterRows,
                currentChapterIndex: viewModel.currentChapterIndex,
                currentLocator: currentLocator,
                navigateToLink: { link in
                    Task { await viewModel.navigateToLink(link) }
                    showTOC = false
                },
                bookmarks: bookmarks,
                navigateToBookmark: { bookmark in
                    Task { await viewModel.navigateToLocator(bookmark.locator) }
                    showTOC = false
                },
                deleteBookmark: { id in bookmarks.removeAll { $0.id == id } },
                highlights: highlights,
                supportsHighlights: onHighlightCreated != nil || !highlights.isEmpty,
                navigateToHighlight: { highlight in
                    Task { await viewModel.navigateToLocator(highlight.locator) }
                    showTOC = false
                },
                dismiss: { showTOC = false }
            ))
        }
        .sheet(isPresented: $showBookmarkList) {
            DefaultBookmarkListView(
                bookmarks: bookmarks,
                onNavigate: { bookmark in
                    Task { await viewModel.navigateToLocator(bookmark.locator) }
                    showBookmarkList = false
                },
                onDelete: { id in
                    bookmarks.removeAll { $0.id == id }
                },
                onDismiss: { showBookmarkList = false }
            )
        }
        // Built-in highlight popover anchored near the tapped highlight
        .overlay(
            Color.clear
                .frame(width: 1, height: 1)
                .position(highlightPopoverAnchor)
                .popover(isPresented: $showHighlightPopover) {
                    if let hl = editingHighlight {
                        DefaultHighlightEditSheet(
                            highlight: hl,
                            onChangeColor: { newColor in
                                if let idx = highlights.firstIndex(where: { $0.id == hl.id }) {
                                    highlights[idx].color = newColor
                                    editingHighlight = highlights[idx]
                                }
                            },
                            onToggleStyle: {
                                if let idx = highlights.firstIndex(where: { $0.id == hl.id }) {
                                    highlights[idx].style = highlights[idx].style == .highlight ? .underline : .highlight
                                    editingHighlight = highlights[idx]
                                }
                            },
                            onUpdateNote: { newNote in
                                if let idx = highlights.firstIndex(where: { $0.id == hl.id }) {
                                    highlights[idx].note = newNote
                                }
                            },
                            onDelete: {
                                highlights.removeAll { $0.id == hl.id }
                                showHighlightPopover = false
                            },
                            onDismiss: {
                                showHighlightPopover = false
                            }
                        )
                        .frame(idealWidth: 360, maxWidth: 440, idealHeight: 420)
                        .readerEditorPresentation()
                    }
                }
        )
    }

    /// The effective `onHighlightCreated` handler: uses the consumer's
    /// callback if provided, otherwise falls back to appending to the
    /// highlights binding automatically.  Returns nil when the consumer
    /// has not opted-in to highlighting at all.
    private var resolvedOnHighlightCreated: ((EPUBHighlight) -> Void)? {
        onHighlightCreated
    }

    /// The effective `onHighlightTapped` handler: uses the consumer's
    /// callback if provided, otherwise falls back to showing the built-in
    /// popover — but only when highlighting is enabled.
    private var resolvedOnHighlightTapped: ((EPUBHighlightTapEvent) -> Void)? {
        if onHighlightTapped != nil { return onHighlightTapped }
        // Show the default edit popover only if the caller opted-in to highlighting.
        guard onHighlightCreated != nil else { return nil }
        return { event in
            editingHighlight = event.highlight
            // Position the popover anchor at the top-center of the highlight rect
            if let rect = event.rect {
                highlightPopoverAnchor = CGPoint(x: rect.midX, y: rect.minY)
            } else {
                highlightPopoverAnchor = CGPoint(x: UIScreen.main.bounds.midX, y: UIScreen.main.bounds.midY)
            }
            showHighlightPopover = true
        }
    }

    private func readerContent(publication: Publication, server: HTTPServer) -> some View {
        ZStack {
            EPUBNavigatorWrapper(
                publication: publication,
                httpServer: server,
                initialLocator: initialLocator,
                preferences: preferences,
                highlights: highlights,
                onHighlightCreated: resolvedOnHighlightCreated,
                onHighlightTapped: resolvedOnHighlightTapped,
                viewModel: viewModel,
                onTap: toggleControls
            )
            .ignoresSafeArea()

            let context = EPUBReaderOverlayContext(
                title: publication.metadata.title,
                author: publication.metadata.authors.first?.name,
                currentLocator: currentLocator,
                chapterTitle: viewModel.chapterTitle,
                tableOfContents: viewModel.tableOfContents,
                chapterRows: viewModel.chapterRows,
                currentChapterIndex: viewModel.currentChapterIndex,
                navigateToLink: { link in Task { await viewModel.navigateToLink(link) } },
                seekIndex: viewModel.seekIndex,
                showControls: showControls,
                fontSize: $preferences.fontSize,
                theme: $preferences.theme,
                textAlignment: $preferences.textAlignment,
                supportsTextAlignment: publication.metadata.layout != .fixed,
                isCurrentPageBookmarked: viewModel.currentBookmark(in: bookmarks) != nil,
                bookmarks: bookmarks,
                toggleBookmark: {
                    if let existing = viewModel.currentBookmark(in: bookmarks) {
                        bookmarks.removeAll { $0.id == existing.id }
                    } else if let bookmark = viewModel.makeBookmark() {
                        bookmarks.append(bookmark)
                        // Grab visible text from the web view to enrich the preview
                        Task {
                            if let pageText = await viewModel.getVisiblePageText(maxLength: 150) {
                                if let idx = bookmarks.firstIndex(where: { $0.id == bookmark.id }) {
                                    bookmarks[idx].textPreview = pageText
                                }
                            }
                        }
                    }
                },
                showBookmarkList: { showBookmarkList = true },
                navigateToLocator: { locator in
                    Task { await viewModel.navigateToLocator(locator) }
                },
                deleteBookmark: { id in
                    bookmarks.removeAll { $0.id == id }
                },
                close: dismissReader,
                showTableOfContents: { showTOC = true },
                toggleControls: toggleControls,
                goToProgression: { progression in
                    Task {
                        await viewModel.goToProgression(progression)
                    }
                }
            )

            overlay(context)
        }
    }
}

extension EPUBReaderViewModel {
    /// Returns the bookmark at the current position, using the same matching as the default UI.
    public func currentBookmark(in bookmarks: [EPUBBookmark]) -> EPUBBookmark? {
        guard let currentLocator else { return nil }
        return bookmarks.first { Self.bookmarkMatchesLocator($0, currentLocator) }
    }

    /// Creates a bookmark without changing the host's saved bookmarks.
    public func makeBookmark() -> EPUBBookmark? {
        guard let currentLocator else { return nil }
        return EPUBBookmark(
            locator: currentLocator,
            title: chapterTitle,
            textPreview: Self.textPreview(from: currentLocator)
        )
    }

    /// Checks whether a bookmark matches a given locator (same page).
    /// Uses `locations.progression` (most granular) as primary match.
    private static func bookmarkMatchesLocator(_ bookmark: EPUBBookmark, _ locator: Locator) -> Bool {
        guard "\(bookmark.locator.href)" == "\(locator.href)" else { return false }

        // Prefer progression — it's the most granular indicator of position
        // within a resource. Use a very tight tolerance.
        if let bmProg = bookmark.locator.locations.progression,
           let locProg = locator.locations.progression {
            return abs(bmProg - locProg) < 0.001
        }

        // Fall back to position only if progression isn't available
        if let bmPos = bookmark.locator.locations.position,
           let locPos = locator.locations.position {
            return bmPos == locPos
        }

        return false
    }

    /// Builds a short text preview from the locator's text fields.
    /// Readium may populate `text.highlight`, `text.before`, or `text.after`
    /// depending on the context.  We concatenate whatever is available and
    /// truncate to a readable snippet.
    private static func textPreview(from locator: Locator, maxLength: Int = 120) -> String? {
        let parts = [
            locator.text.highlight,
            locator.text.before,
            locator.text.after
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
         .filter { !$0.isEmpty }

        guard !parts.isEmpty else { return nil }

        let joined = parts.joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)

        if joined.count <= maxLength { return joined }
        let truncated = String(joined.prefix(maxLength))
        // Break at last space to avoid cutting a word
        if let lastSpace = truncated.lastIndex(of: " ") {
            return String(truncated[..<lastSpace]) + "\u{2026}"
        }
        return truncated + "\u{2026}"
    }
}

// MARK: - ViewModel
@MainActor
public class EPUBReaderViewModel: ObservableObject {
    @Published public var publication: Publication?
    @Published public var isLoading = false
    @Published public var loadingMessage = "Loading EPUB..."
    @Published public var error: String?
    @Published public var tableOfContents: [ReadiumShared.Link] = [] {
        didSet {
            chapterRows = EPUBChapterRow.flatten(tableOfContents)
            updateCurrentChapter()
        }
    }
    /// Flattened once per table of contents, with a unique row ID and nesting depth.
    public private(set) var chapterRows: [EPUBChapterRow] = []
    /// The current row's index in chapterRows, or nil when no entry matches.
    public private(set) var currentChapterIndex: Int?
    public private(set) var seekIndex = EPUBSeekIndex() {
        didSet { updateCurrentChapter() }
    }
    private var activeJump: Task<Void, Never>?
    private var jumpID = 0

    @Published public fileprivate(set) var currentLocator: Locator? {
        didSet { updateCurrentChapter() }
    }

    private func updateCurrentChapter() {
        currentChapterIndex = EPUBChapterRow.currentIndex(in: chapterRows, locator: currentLocator, seekIndex: seekIndex)
    }

    /// Selected text and its frame in the book surface. Use selection.locator to create an EPUBHighlight.
    @Published public fileprivate(set) var selection: EPUBReaderSelection?
    public var title: String? { publication?.metadata.title }
    public var author: String? { publication?.metadata.authors.first?.name }
    public var chapterTitle: String? {
        if let index = currentChapterIndex, let title = chapterRows[index].link.title, !title.isEmpty { return title }
        return currentLocator?.title ?? totalProgression.flatMap { seekIndex.preview(at: $0)?.chapterTitle }
    }
    public var totalProgression: Double? { currentLocator?.locations.totalProgression }
    public var supportsTextAlignment: Bool {
        publication != nil && publication?.metadata.layout != .fixed
    }

    private(set) var initialLocator: Locator?
    private(set) var httpServer: HTTPServer?
    private weak var navigator: EPUBNavigatorViewController?
    private var loadID = UUID()
    private let httpClient: HTTPClient
    private let assetRetriever: AssetRetriever
    private let publicationOpener: PublicationOpener

    public init() {
        self.httpClient = DefaultHTTPClient()
        self.assetRetriever = AssetRetriever(httpClient: httpClient)
        self.publicationOpener = PublicationOpener(
            parser: DefaultPublicationParser(
                httpClient: httpClient,
                assetRetriever: assetRetriever,
                pdfFactory: DefaultPDFDocumentFactory()
            )
        )
    }

    func setNavigator(_ navigator: EPUBNavigatorViewController) {
        self.navigator = navigator
    }

    public func clearSelection() {
        selection = nil
        navigator?.clearSelection()
    }

    public func goForward() async { await navigator?.goForward() }
    public func goBackward() async { await navigator?.goBackward() }

    public func navigateToLink(_ link: ReadiumShared.Link) async {
        guard let navigator, let locator = await publication?.locate(link) else { return }
        guard self.navigator === navigator else { return }
        await navigateToLocator(locator)
    }

    public func navigateToLocator(_ locator: Locator) async {
        guard let navigator else { return }
        // Readium rejects overlapping jumps. Finish the in-flight jump, then take only the latest request.
        jumpID &+= 1
        let id = jumpID
        let previous = activeJump
        let jump = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.jumpID == id, self.navigator === navigator else { return }
            await navigator.go(to: locator)
        }
        activeJump = jump
        await jump.value
        if id == jumpID { activeJump = nil }
    }

    #if SWIFT_PACKAGE
    /// Allow sibling products to query the current document without exposing the navigator.
    package func evaluateDocumentScript(_ script: String) async -> String? {
        guard let navigator, case let .success(value) = await navigator.evaluateJavaScript(script),
              self.navigator === navigator else { return nil }
        return value as? String
    }
    #endif

    /// Grabs a short snippet of visible text from the current page via JavaScript.
    public func getVisiblePageText(maxLength: Int = 200) async -> String? {
        guard let navigator, maxLength > 0, maxLength <= Int.max - 50 else { return nil }
        let js = """
        (function() {
            // Find the exact text position at the top-left of the visible area
            var startRange = null;
            // Probe from top-left, scanning down to find actual text
            for (var y = 0; y < window.innerHeight && !startRange; y += 5) {
                for (var x = 10; x < window.innerWidth * 0.5 && !startRange; x += 10) {
                    var r = document.caretRangeFromPoint(x, y);
                    if (r && r.startContainer && r.startContainer.nodeType === 3) {
                        startRange = r;
                    }
                }
            }
            if (!startRange) return '';

            // Create a range from that point to the end of the body
            var range = document.createRange();
            range.setStart(startRange.startContainer, startRange.startOffset);
            range.setEnd(document.body, document.body.childNodes.length);
            var text = range.toString().trim();
            return text.substring(0, \(maxLength + 50));
        })();
        """
        let result = await navigator.evaluateJavaScript(js)
        switch result {
        case .success(let value):
            if let text = value as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                guard !trimmed.isEmpty else { return nil }
                if trimmed.count <= maxLength { return trimmed }
                let truncated = String(trimmed.prefix(maxLength))
                if let lastSpace = truncated.lastIndex(of: " ") {
                    return String(truncated[..<lastSpace]) + "\u{2026}"
                }
                return truncated + "\u{2026}"
            }
            return nil
        case .failure:
            return nil
        }
    }

    public func goToProgression(_ progression: Double) async {
        guard (0...1).contains(progression), let publication, let navigator else { return }

        if let target = seekIndex.locator(at: progression) {
            await navigateToLocator(target)
        } else if let target = await publication.locate(progression: progression), self.navigator === navigator {
            await navigateToLocator(target)
        }
    }

    /// Open a book for EPUBReaderContent. Opening another source supersedes any pending load.
    public func open(_ source: EPUBSource, at locator: Locator? = nil) async {
        await loadEPUB(source: source, initialLocator: locator, allowUserInteraction: false)
    }

    func loadEPUB(source: EPUBSource, initialLocator: Locator?, allowUserInteraction: Bool = true) async {
        let id = UUID()
        loadID = id
        isLoading = true
        error = nil
        navigator = nil
        activeJump = nil
        seekIndex = EPUBSeekIndex()
        selection = nil
        currentLocator = nil
        self.initialLocator = initialLocator
        publication = nil
        tableOfContents = []
        httpServer = nil
        defer { if loadID == id { isLoading = false } }

        let localURL: URL
        switch source {
        case .fileURL(let url):
            localURL = url
        case .remoteURL(let urlString, let useCache):
            loadingMessage = "Downloading EPUB..."
            do {
                localURL = try await EPUBDownloader.downloadEPUB(from: urlString, useCache: useCache)
            } catch {
                guard loadID == id, !Task.isCancelled else { return }
                self.error = "Download failed: \(error.localizedDescription)"
                return
            }
        }

        guard loadID == id, !Task.isCancelled else { return }
        loadingMessage = "Loading EPUB..."
        guard let fileURL = FileURL(url: localURL), let url = fileURL.anyURL.absoluteURL else {
            error = "Invalid file URL"
            return
        }
        let assetResult = await assetRetriever.retrieve(url: url)
        guard loadID == id, !Task.isCancelled else { return }
        switch assetResult {
        case .success(let asset):
            let openResult = await publicationOpener.open(
                asset: asset, allowUserInteraction: allowUserInteraction, sender: nil
            )
            guard loadID == id, !Task.isCancelled else { return }
            switch openResult {
            case .success(let pub):
                let toc = await pub.tableOfContents()
                guard loadID == id, !Task.isCancelled else { return }
                // Readium caches these same positions for navigator startup.
                let positions = await pub.positionsByReadingOrder()
                guard loadID == id, !Task.isCancelled else { return }
                httpServer = GCDHTTPServer(assetRetriever: assetRetriever)
                if case let .success(links) = toc { tableOfContents = links }
                if case let .success(groups) = positions {
                    seekIndex = EPUBSeekIndex(positions: groups, chapters: chapterRows,
                                              isFixedLayout: pub.metadata.layout == .fixed)
                }
                publication = pub
            case .failure(let err):
                error = "Failed to open: \(err.localizedDescription)"
            }
        case .failure(let err):
            error = "Failed to retrieve: \(err.localizedDescription)"
        }
    }
}

// MARK: - Navigator Container VC
/// A thin parent view controller that sits above `EPUBNavigatorViewController`
/// in the responder chain.  Readium routes custom `EditingAction` selectors up
/// the responder chain, so the "Highlight" menu item must be handled by a
/// UIViewController — not by an NSObject Coordinator.
public class EPUBNavigatorContainerViewController: UIViewController {
    var navigator: EPUBNavigatorViewController?
    var onHighlightCreated: ((EPUBHighlight) -> Void)?

    /// Selector target for the "Highlight" editing action.
    @objc func highlightSelection() {
        guard let navigator = navigator,
              let selection = navigator.currentSelection else { return }

        let highlight = EPUBHighlight(locator: selection.locator)
        onHighlightCreated?(highlight)
        navigator.clearSelection()
    }

    /// Forward `canPerformAction` so the "Highlight" item appears in the menu.
    override public func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(highlightSelection) {
            return navigator?.currentSelection != nil && onHighlightCreated != nil
        }
        return super.canPerformAction(action, withSender: sender)
    }
}

// MARK: - Navigator Wrapper
public struct EPUBNavigatorWrapper: UIViewControllerRepresentable {
    let publication: Publication
    let httpServer: HTTPServer
    let initialLocator: Locator?
    let preferences: EPUBReaderSwiftUIPreferences

    // Highlight support
    let highlights: [EPUBHighlight]
    var onHighlightCreated: ((EPUBHighlight) -> Void)?
    var onHighlightTapped: ((EPUBHighlightTapEvent) -> Void)?

    let viewModel: EPUBReaderViewModel
    var onTap: (() -> Void)?
    var contentEvents: ReaderContentEvents? = nil

    /// The decoration group name used for user highlights.
    private static let highlightGroup = "user-highlights"

    public func makeUIViewController(context: Context) -> EPUBNavigatorContainerViewController {
        let container = EPUBNavigatorContainerViewController()
        container.onHighlightCreated = onHighlightCreated

        // Add "Highlight" editing action only when the caller opted-in.
        var editingActions = contentEvents == nil ? EditingAction.defaultActions : []
        if onHighlightCreated != nil {
            editingActions.append(
                EditingAction(title: "Highlight", action: #selector(EPUBNavigatorContainerViewController.highlightSelection))
            )
        }

        let config = EPUBNavigatorViewController.Configuration(
            preferences: preferences.readiumPreferences,
            editingActions: editingActions
        )

        let navigator: EPUBNavigatorViewController
        do {
            navigator = try EPUBNavigatorViewController(
                publication: publication,
                initialLocation: initialLocator,
                config: config,
                httpServer: httpServer
            )
        } catch {
            Task { @MainActor in
                guard viewModel.publication === publication else { return }
                viewModel.error = error.localizedDescription
            }
            return container
        }

        // Embed navigator as a child of the container
        container.addChild(navigator)
        container.view.addSubview(navigator.view)
        navigator.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            navigator.view.topAnchor.constraint(equalTo: container.view.topAnchor),
            navigator.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            navigator.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            navigator.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
        ])
        navigator.didMove(toParent: container)
        container.navigator = navigator

        context.coordinator.parent = self

        // Install selection handling before Readium requests scripts for the first spread.
        if (onHighlightCreated != nil || contentEvents != nil), publication.metadata.layout != .fixed {
            let guardGesture = SelectionPageGuard(target: nil, action: nil)
            guardGesture.cancelsTouchesInView = false
            guardGesture.delaysTouchesEnded = false
            guardGesture.navigator = navigator
            navigator.view.addGestureRecognizer(guardGesture)
            context.coordinator.selectionGuard = guardGesture
        }
        navigator.delegate = context.coordinator
        viewModel.setNavigator(navigator)

        // Keep a reference so the Coordinator can call navigator APIs
        context.coordinator.navigator = navigator

        let tapGesture = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleTap)
        )
        tapGesture.isEnabled = onTap != nil
        tapGesture.delegate = context.coordinator
        navigator.view.addGestureRecognizer(tapGesture)
        context.coordinator.tapGesture = tapGesture

        // Apply initial decorations for any pre-existing highlights
        let decorations = highlights.map { $0.toDecoration() }
        navigator.apply(decorations: decorations, in: Self.highlightGroup)
        context.coordinator.lastHighlights = highlights

        // Content-only readers may change the handler while a book is open.
        if onHighlightTapped != nil || contentEvents != nil {
            navigator.observeDecorationInteractions(inGroup: Self.highlightGroup) { [weak coordinator = context.coordinator] event in
                guard let coordinator, let handler = coordinator.parent.onHighlightTapped else { return }
                // Suppress the overlay toggle for this tap
                coordinator.suppressNextTap = coordinator.parent.onTap != nil
                guard let tapped = coordinator.parent.highlights.first(where: { $0.id == event.decoration.id }) else { return }
                handler(
                    EPUBHighlightTapEvent(highlight: tapped, rect: event.rect)
                )
            }
        }

        return container
    }

    public func updateUIViewController(_ container: EPUBNavigatorContainerViewController, context: Context) {
        context.coordinator.tapGesture?.isEnabled = onTap != nil
        let previousPreferences = context.coordinator.parent.preferences
        context.coordinator.parent = self
        container.onHighlightCreated = onHighlightCreated

        guard let navigator = container.navigator else { return }

        if previousPreferences != preferences {
            let location = navigator.currentLocation
            navigator.submitPreferences(preferences.readiumPreferences)
            // A color-only update does not reflow text or require a navigation.
            if previousPreferences.fontSize != preferences.fontSize || previousPreferences.textAlignment != preferences.textAlignment {
                context.coordinator.reflowTask?.cancel()
                context.coordinator.reflowTask = Task { @MainActor [weak navigator] in
                    guard let location else { return }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    guard !Task.isCancelled else { return }
                    await navigator?.go(to: location)
                }
            }
        }

        // --- Highlights (re-apply decorations when anything changes: add/remove, color, style) ---
        if highlights != context.coordinator.lastHighlights {
            context.coordinator.lastHighlights = highlights
            let decorations = highlights.map { $0.toDecoration() }
            navigator.apply(decorations: decorations, in: Self.highlightGroup)
        }
    }

    public static func dismantleUIViewController(_ container: EPUBNavigatorContainerViewController, coordinator: Coordinator) {
        coordinator.reflowTask?.cancel()
        container.navigator?.delegate = nil
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public class Coordinator: NSObject, EPUBNavigatorDelegate, UIGestureRecognizerDelegate {
        var parent: EPUBNavigatorWrapper
        var reflowTask: Task<Void, Never>?
        /// Tracks the last applied highlights so we re-apply when anything changes (color, style, etc.).
        var lastHighlights: [EPUBHighlight] = []
        /// Weak reference to the navigator for creating highlights from selection.
        weak var navigator: EPUBNavigatorViewController?
        weak var tapGesture: UITapGestureRecognizer?
        /// Set when a highlight decoration tap should suppress the simultaneous page tap.
        var suppressNextTap = false

        init(_ parent: EPUBNavigatorWrapper) {
            self.parent = parent
        }

        @objc func handleTap() {
            // Don't toggle overlay while the user has text selected
            // (e.g. the "Highlight" menu is showing).
            if navigator?.currentSelection != nil {
                return
            }
            // Delay slightly so the decoration-interaction callback
            // (which arrives asynchronously from Readium's JS bridge)
            // has time to set `suppressNextTap` before we check it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self = self else { return }
                if self.suppressNextTap {
                    self.suppressNextTap = false
                    return
                }
                self.parent.onTap?()
            }
        }

        // MARK: - UIGestureRecognizerDelegate

        public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            return true
        }

        // MARK: - EPUBNavigatorDelegate

        weak var selectionGuard: SelectionPageGuard?

        public func navigator(_ navigator: EPUBNavigatorViewController, setupUserScripts controller: WKUserContentController) {
            if parent.publication.metadata.layout != .fixed {
                controller.addUserScript(EPUBTextAlignment.centerStyle)
            }
            selectionGuard?.install(in: controller)
            if parent.contentEvents != nil {
                // Readium reports nonempty selections to its delegate, but not when they collapse.
                controller.add(SelectionEndHandler(reader: parent.viewModel, publication: parent.publication),
                               contentWorld: .defaultClient, name: "epubSelectionEnded")
                controller.addUserScript(SelectionEndHandler.script)

                // Readium adds its page spinner just before attaching each spread.
                // Scope this to the book itself, leaving app-owned progress views untouched.
                Task { @MainActor [weak navigator] in
                    navigator?.viewIfLoaded?.hidePageIndicators()
                }
            }
        }

        public func navigator(_ navigator: Navigator, locationDidChange locator: Locator) {
            guard parent.viewModel.publication === parent.publication else { return }
            parent.viewModel.currentLocator = locator
        }

        public func navigator(_ navigator: SelectableNavigator, shouldShowMenuForSelection selection: ReadiumNavigator.Selection) -> Bool {
            guard parent.contentEvents != nil else { return true }
            guard parent.viewModel.publication === parent.publication else { return false }
            parent.viewModel.selection = EPUBReaderSelection(locator: selection.locator, frame: selection.frame)
            return false
        }

        public func navigator(_ navigator: Navigator, presentError error: NavigatorError) {
            if let events = parent.contentEvents {
                events.navigationError?(error)
            } else {
                print("Navigator error: \(error)")
            }
        }

        public func navigator(_ navigator: Navigator, didFailToLoadResourceAt href: RelativeURL, withError error: ReadError) {
            parent.contentEvents?.navigationError?(error)
        }

        public func navigator(_ navigator: Navigator, presentExternalURL url: URL) {
            if let events = parent.contentEvents {
                events.externalURL?(url)
            } else {
                UIApplication.shared.open(url)
            }
        }
    }
}

private final class SelectionEndHandler: NSObject, WKScriptMessageHandler {
    private weak var reader: EPUBReaderViewModel?
    private weak var publication: Publication?

    init(reader: EPUBReaderViewModel, publication: Publication) {
        self.reader = reader
        self.publication = publication
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let reader, let publication, reader.publication === publication else { return }
        reader.selection = nil
    }

    @MainActor static let script = WKUserScript(source: """
        (() => {
            let active = false;
            document.addEventListener('selectionchange', () => {
                const selected = getSelection()?.isCollapsed === false;
                if (active && !selected) webkit.messageHandlers.epubSelectionEnded.postMessage(null);
                active = selected;
            });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)
}

private extension UIView {
    func hidePageIndicators() {
        if self is WKWebView { return }
        for child in subviews {
            if let indicator = child as? UIActivityIndicatorView {
                indicator.isHidden = true
            } else {
                child.hidePageIndicators()
            }
        }
    }
}

public enum EPUBTextAlignment: String, Codable, CaseIterable, Sendable {
    case publisher, left, center, right, justified

    fileprivate var readiumValue: ReadiumNavigator.TextAlignment? {
        switch self {
        case .publisher: return nil
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case .justified: return .justify
        }
    }

    // Readium 3.4 maps .center to CSS "start". Only .center emits "start" in
    // this reader. Match the live CSS property so preloaded chapters update too.
    @MainActor fileprivate static let centerStyle = WKUserScript(source: """
        (() => {
            const style = document.createElementNS('http://www.w3.org/1999/xhtml', 'style');
            style.textContent = `
                :root[style*="--USER__textAlign: start"],
                :root[style*="--USER__textAlign:start"] {
                    text-align: center !important;
                }
            `;
            document.head.appendChild(style);
        })();
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
}

public enum EPUBReaderTheme: String, CaseIterable, Codable, Sendable {
    case light, sepia, dark

    var pageBackground: UIColor { readiumValue.backgroundColor.uiColor }
    var readerColorScheme: ColorScheme { self == .dark ? .dark : .light }

    fileprivate var readiumValue: ReadiumNavigator.Theme {
        switch self {
        case .light: return .light
        case .sepia: return .sepia
        case .dark: return .dark
        }
    }
}

public struct EPUBReaderSwiftUIPreferences: Codable, Equatable, Sendable {
    public var fontSize: Double
    public var textAlignment: EPUBTextAlignment
    public var theme: EPUBReaderTheme

    public init(fontSize: Double = 1.0, textAlignment: EPUBTextAlignment = .publisher, theme: EPUBReaderTheme = .light) {
        self.fontSize = fontSize
        self.textAlignment = textAlignment
        self.theme = theme
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = try values.decode(Double.self, forKey: .fontSize)
        textAlignment = try values.decodeIfPresent(EPUBTextAlignment.self, forKey: .textAlignment) ?? .publisher
        theme = try values.decodeIfPresent(EPUBReaderTheme.self, forKey: .theme) ?? .light
    }

    fileprivate var readiumPreferences: EPUBPreferences {
        EPUBPreferences(
            fontSize: fontSize,
            publisherStyles: textAlignment == .publisher,
            textAlign: textAlignment.readiumValue,
            theme: theme.readiumValue
        )
    }
}

/// Backward-compatible alias.
public typealias ReadingPreferences = EPUBReaderSwiftUIPreferences

public class EPUBDownloader {
    public enum DownloadError: Error {
        case invalidURL
        case downloadFailed
        case fileSystemError
    }
    
    public static func downloadEPUB(from urlString: String, useCache: Bool = true) async throws -> URL {
        guard let url = URL(string: urlString) else {
            throw DownloadError.invalidURL
        }

        // Create a permanent location in Documents directory
        let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fileName = url.lastPathComponent.isEmpty ? "downloaded.epub" : url.lastPathComponent
        let destinationURL = documentsPath.appendingPathComponent(fileName)

        // Check if file already exists and useCache is true
        if useCache && FileManager.default.fileExists(atPath: destinationURL.path) {
            print("📦 Using cached EPUB: \(fileName)")
            return destinationURL
        }

        // Download the file
        let (tempURL, response) = try await URLSession.shared.download(from: url)

        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw DownloadError.downloadFailed
        }

        // Remove existing file if it exists
        try? FileManager.default.removeItem(at: destinationURL)

        // Move downloaded file to permanent location
        try FileManager.default.moveItem(at: tempURL, to: destinationURL)

        print("📥 Downloaded EPUB: \(fileName)")
        return destinationURL
    }
}
