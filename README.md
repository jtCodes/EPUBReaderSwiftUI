# EPUBReaderSwiftUI

A SwiftUI‑first component for rendering EPUB books.

<p align="center">
  <img src="Docs/Images/reader.png" width="30%" alt="Reader with floating controls and a progress slider" />
  <img src="Docs/Images/appearance.png" width="30%" alt="Dark theme with page color, font size and alignment controls" />
  <img src="Docs/Images/contents-nested.png" width="30%" alt="Dark mode table of contents with chapters grouped by part and Book III highlighted" />
</p>

## 📦 Overview

EPUBReaderSwiftUI enables you to display `.epub` files within a SwiftUI view or container.  
It supports the essential EPUB workflow: file selection, unpacking, and rendering of chapters/HTML content, while using a SwiftUI‑friendly interface.

## ✅ Features

- **Managed bookshelf** — `EPUBBookshelf` opens one or more books from your own layout and remembers their reading state.
- **Content-only reader** — use `EPUBReaderContent` with your own controls and presentation.
- Drop-in SwiftUI view (`EPUBReaderView`) — works with `.sheet`, `.fullScreenCover`, or inline.
- **Local & remote** EPUB loading — pass a file URL, a remote URL string, or an `EPUBSource` enum. Remote files are downloaded and cached automatically.
- **Customizable overlay** — replace the default reader chrome (toolbar, progress bar, font controls) with your own SwiftUI view via an `overlay:` closure.
- **Customizable table of contents** — supply a `tocView:` closure to build your own TOC UI, or use the built-in `DefaultEPUBReaderTOCView`.
- **Highlighting & notes** — select text to highlight, tap highlights to edit color/style, add notes, or delete. Built-in default UI or fully custom via callbacks.
- **Bookmarks** — toggle bookmarks from the overlay; the default overlay includes a bookmark button out of the box. Your app owns the array and persists it.
- Reading position persistence — save and restore the locator across sessions.
- Light, Sepia and Dark page themes, font size and paragraph alignment via `EPUBReaderSwiftUIPreferences`.
- Navigation across chapters, progress tracking.
- Renders content via WKWebView (Readium) inside SwiftUI.
- No need to `import ReadiumShared` — common types (`Locator`, `Link`) are re-exported.

## 🧭 Getting Started

### Installation

Add `EPUBReaderSwiftUI` as a Swift Package in Xcode:  
```
File → Add Packages… → `https://github.com/jtCodes/EPUBReaderSwiftUI.git`
```

Alternatively, integrate manually by copying the `Sources/EPUBReaderSwiftUI` folder.

For optional OpenRouter discussions, also link [`EPUBReaderChat`](#optional-passage-chat). The reader product has no dependency on chat.

### Usage

> **Note:** `ReadiumShared` is re-exported automatically — you only need `import EPUBReaderSwiftUI`.

#### Open a book with no local state

`EPUBBookshelf` handles full-screen presentation, dismissal, zoom transitions, and reading state. Supply a cover, row, or any other SwiftUI label.

```swift
import SwiftUI
import EPUBReaderSwiftUI

struct BookCover: View {
    let url: URL

    var body: some View {
        EPUBBookshelf(source: .fileURL(url)) { entry in
            entry.button {
                Image("Cover").resizable().scaledToFit().frame(width: 140)
            }
        }
    }
}
```

The cover resumes the last position. To open a saved bookmark, use `entry.button(at: bookmark) { Text(bookmark.displayTitle) }` for each item in `entry.state.bookmarks`. The transition returns to that row, or to the default cover if the bookmark was deleted.

#### Open from a thumbnail or a Read button

Give each additional control for the same book a distinct, stable `sourceID`. Inside the shelf, you can keep your own button and mark it as the transition source. Use the same ID when calling `open`.

```swift
EPUBBookshelf(source: .fileURL(url)) { entry in
    VStack {
        entry.button(cornerRadius: 8) {
            Image("Cover").resizable().scaledToFit().frame(width: 140)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        Button { entry.open(sourceID: "read") } label: {
            Text("Read")
                .frame(width: 144, height: 46)
                .foregroundStyle(.white)
                .background(Color.accentColor, in: Capsule())
                .epubReaderTransitionSource(entry, sourceID: "read", cornerRadius: 23)
        }
        .buttonStyle(.plain)
    }
}
```

Apply the source modifier to the visible label before adding outer padding or expanding the tap area. Match its corner radius, using half the height for a capsule. If the shelf can handle the tap, use `entry.button(sourceID: "read") { Text("Read") }` instead. Both controls share the book's reading state.

#### Keep your own presentation binding

Mark the tapped view and attach `epubReaderCover` to a common ancestor. The content can be your own SwiftUI view, including a download or error screen. Clear the binding on close to animate back.

```swift
struct Episodes: View {
    struct Episode: Identifiable {
        let id: String
        let title: String
        let source: EPUBSource
    }

    let episodes: [Episode]
    @Namespace private var transition
    @State private var selected: Episode?

    var body: some View {
        List(episodes) { episode in
            Button(episode.title) { selected = episode }
                .epubReaderTransitionSource(id: episode.id, in: transition)
        }
        .epubReaderCover(item: $selected, sourceID: \.id, in: transition) { episode in
            EPUBReaderView(source: episode.source) { _, _ in selected = nil }
        }
    }
}
```

If your presentation has its own UUID, use `sourceID: { $0.episode.id }` to match the original button. You can set the binding after a download completes. For a single Boolean binding, use `.epubReaderCover(isPresented: $showReader, sourceID: "read", in: transition) { … }` and set `showReader = false` on close.

On iOS 18 and later the reader starts inside the marked view’s visible bounds and corner radius. Its outline expands to fill the screen and shrinks back to the control’s current position on close. The original icon or thumbnail stays in place throughout. If the source disappears or scrolls offscreen during reading, the reader fades out. Older systems, Reduce Motion, and missing sources at presentation use the standard full-screen cover.

#### Build a shelf with your own models

Give each book a unique, stable ID. A book keeps its position, font size, alignment, bookmarks, and highlights when the list changes order.

```swift
struct Library: View {
    struct Book: Identifiable {
        let id: String
        let title: String
        let source: EPUBSource
    }

    let books: [Book]

    var body: some View {
        EPUBBookshelf(books: books, source: \.source) { entries in
            List(entries) { entry in
                entry.button {
                    Label(entry.book.title, systemImage: "book.closed")
                }
            }
        }
    }
}
```

By default, each shelf holds state in memory for its SwiftUI lifetime. Add only the modifiers you need.

| Modifier | Behavior |
| --- | --- |
| `.selection($bookID)` | Open a book by setting its ID. Set the optional ID to `nil` to close it. |
| `.readingStates($states)` | Use your own `[Book.ID: EPUBReadingState]` dictionary. Each state is `Codable`, so your app can save it between launches. The single-source initializer uses the URL string as the ID. |
| `.zoomTransitionEnabled(false)` | Use standard full-screen presentation. Zoom is enabled by default on iOS 18+ unless Reduce Motion is on. |
| `.reader { session in … }` | Replace the whole reader interface while keeping the shelf’s presentation and state management. |

For a custom reader, append this modifier to the shelf. The shelf opens the book automatically. Provide a way to close even during loading or after an error.

```swift
.reader { session in
    VStack {
        Button("Library", action: session.close)
        session.content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if session.reader.isLoading { ProgressView() }
                if let error = session.reader.error { Text(error) }
            }
        Slider(value: session.$state.preferences.fontSize, in: 0.75...2, step: 0.25)
    }
}
```

`session.reader` exposes navigation and selection. Use `session.reader.chapterRows` and `session.reader.currentChapterIndex` for your own [contents view](#custom-table-of-contents). Edit `session.state.bookmarks` and `session.state.highlights` directly. For inline reading or your own presentation, use `EPUBReaderContent` below.

#### Request dismissal from your app

Keep an `EPUBReaderDismissAction` per reader in your view or main-actor model. Attach it to `EPUBReaderView` or `EPUBBookshelf`. The action adds no UI and is independent of page rendering, loading, errors, and toolbar visibility.

```swift
@State private var exitReader = EPUBReaderDismissAction()

// Inside the presentation
EPUBReaderView(url: file, initialLocator: savedLocator, initialPreferences: savedPreferences) { locator, preferences in
    savedLocator = locator
    savedPreferences = preferences
    showReader = false
}
.epubReaderDismissAction(exitReader)

// From your own action handler
exitReader.dismiss()
```

The request invokes the same `onClose` as the toolbar, using the initial locator if no position has been reported yet. A bookshelf dismisses automatically. Requests made before the reader is mounted are ignored. For a separate download screen or standalone `EPUBReaderContent`, your app owns presentation and can dismiss directly.

#### Use the book without default UI

`EPUBReaderContent` renders the book inside the bounds you give it. It adds no toolbar, loading or error screen, selection menu, highlight editor, sheets, dismissal behavior, or presentation transition. Native page gestures and text selection handles remain available. Use `EPUBReaderView` when you want the ready-made interface.

Keep one `EPUBReaderViewModel` per book surface. The following example supplies its own selection button. Remove the overlay for a book-only surface.

```swift
import SwiftUI
import EPUBReaderSwiftUI

struct MyReader: View {
    let url: URL
    @StateObject private var reader = EPUBReaderViewModel()
    @State private var preferences = EPUBReaderSwiftUIPreferences(textAlignment: .left)
    @State private var highlights: [EPUBHighlight] = []

    var body: some View {
        EPUBReaderContent(reader: reader, preferences: preferences, highlights: highlights)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if let selection = reader.selection {
                    Button("Highlight") {
                        highlights.append(EPUBHighlight(locator: selection.locator))
                        reader.clearSelection()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .task(id: url) {
                await reader.open(.fileURL(url))
            }
    }
}
```

| Your app controls | Public API |
| --- | --- |
| Loading, errors and retries | Observe `reader.isLoading`, `reader.loadingMessage` and `reader.error`. Call `open(_:at:)` again to retry. |
| Reading position and progress | Save `reader.currentLocator` and pass it to `open(_:at:)` to resume. Read `title`, `author`, `chapterTitle` and `totalProgression` from the model. |
| Seek previews | Call `reader.seekIndex.preview(at: fraction)` as the thumb moves between 0 and 1. The synchronous result includes `chapterTitle`, `position`, `positionCount` and `isFixedLayout`. Custom overlays can use `context.seekIndex` the same way. |
| Page and chapter controls | Await `goForward()`, `goBackward()`, `goToProgression(_:)`, `navigateToLink(_:)` or `navigateToLocator(_:)`. Use `reader.chapterRows` and `reader.currentChapterIndex` to build a [custom chapter list](#custom-table-of-contents). |
| Text controls | Bind your controls to `$preferences.fontSize`, `$preferences.theme` and `$preferences.textAlignment`. Check `reader.supportsTextAlignment` for fixed-layout books. |
| Selection and highlight editing | Use `reader.selection` for text, frame and locator. Handle `onHighlightTapped` and change the highlights array to edit colors, styles and notes or delete entries. |
| Bookmarks | Use `reader.makeBookmark()` and `reader.currentBookmark(in:)` with your own array. Navigate using the bookmark’s locator. |
| Reader events | Supply `onTap`, `onExternalURL` and `onNavigationError` as needed. Without a handler, external links do not open another app. |

Your app owns persistence. When switching books, supply the matching saved preferences, highlights, bookmarks and locator for the new book.

#### ① Remote URL with manual presentation

Pass a URL string directly. The package downloads, caches, and opens the file for you.

```swift
import SwiftUI
import EPUBReaderSwiftUI

struct RemoteURLExample: View {
    @State private var showReader = false
    @State private var savedLocator: EPUBReaderSwiftUILocator?
    @State private var savedPreferences = EPUBReaderSwiftUIPreferences()

    var body: some View {
        Button("Open Remote EPUB") {
            showReader = true
        }
        .fullScreenCover(isPresented: $showReader) {
            EPUBReaderView(
                remoteURL: "https://www.gutenberg.org/ebooks/9662.epub3.images",
                initialLocator: savedLocator,
                initialPreferences: savedPreferences
            ) { locator, preferences in
                savedLocator = locator
                savedPreferences = preferences
                showReader = false
            }
        }
    }
}
```

#### Default reader controls

<img src="Docs/Images/seeking.png" width="270" alt="Dragging from location 268 to Book VIII, location 401, with a marker at the starting position" />

Tap the page to show or hide the controls. The top corners close the book and toggle a bookmark. Long-press the bookmark to open saved places. The controls use Liquid Glass on iOS 26 and later, with a blurred material on earlier versions.

- Tap the chapter name to open Chapters, Bookmarks and, when enabled, Highlights. Tap the book title to return to the current chapter in the list. Select a chapter, bookmark or highlight to jump to it. Swipe a bookmark to delete it.
- Contents follow the EPUB’s own hierarchy. Nested entries appear underneath their parent, and flat books keep their published order. See [a dark-mode example with sample sections](Docs/Images/contents-nested.png). The number on the right is the starting page or location for a resource. Links further down the same file may have no separate number.
- Tap anywhere on the progress bar to jump. Drag to preview the destination chapter, location and percentage while the original position stays marked. Release to jump, then use the arrow to undo or redo the skip.
- Fixed-layout books show page numbers. Reflowable books use stable Readium locations that stay the same when font size changes. Readium aligns the destination to the visible text, so the final location can differ slightly from the preview. If position data is unavailable, the preview falls back to a percentage.
- In a reflowable book, tap **Aa** to choose Light, Sepia or Dark and adjust text size and paragraph alignment. **Reset** restores the default appearance.

Choose **Book** for the publisher’s formatting, or use the left, center, right, or justified icons. Left alignment keeps word spacing even and lets each line end naturally.

To start with left alignment, initialize the example’s saved preferences with the following value.

```swift
@State private var savedPreferences = EPUBReaderSwiftUIPreferences(textAlignment: .left)
```

The `onClose` callback returns the updated font size, theme and alignment together. Pass them back through `initialPreferences` when reopening the book. Custom overlays can bind controls to `context.theme` and `context.textAlignment` when `context.supportsTextAlignment` is true.

#### ② Local file URL

Load an `.epub` that's already on disk or in your app bundle.

```swift
struct LocalFileExample: View {
    @State private var showReader = false
    @State private var savedLocator: EPUBReaderSwiftUILocator?
    @State private var savedPreferences = EPUBReaderSwiftUIPreferences()

    var body: some View {
        Button("Open Local EPUB") {
            showReader = true
        }
        .fullScreenCover(isPresented: $showReader) {
            if let url = Bundle.main.url(forResource: "republic", withExtension: "epub") {
                EPUBReaderView(
                    url: url,
                    initialLocator: savedLocator,
                    initialPreferences: savedPreferences
                ) { locator, preferences in
                    savedLocator = locator
                    savedPreferences = preferences
                    showReader = false
                }
            }
        }
    }
}
```

#### ③ EPUBSource enum (choose at runtime)

Use the `EPUBSource` enum when you need to decide between local and remote at runtime.

```swift
struct SourceEnumExample: View {
    @State private var showReader = false
    @State private var savedLocator: EPUBReaderSwiftUILocator?
    @State private var savedPreferences = EPUBReaderSwiftUIPreferences()

    let source: EPUBSource = .remoteURL(
        "https://www.gutenberg.org/ebooks/9662.epub3.images",
        useCache: true
    )
    // Or: let source: EPUBSource = .fileURL(Bundle.main.url(forResource: "republic", withExtension: "epub")!)

    var body: some View {
        Button("Open EPUB") {
            showReader = true
        }
        .fullScreenCover(isPresented: $showReader) {
            EPUBReaderView(
                source: source,
                initialLocator: savedLocator,
                initialPreferences: savedPreferences
            ) { locator, preferences in
                savedLocator = locator
                savedPreferences = preferences
                showReader = false
            }
        }
    }
}
```

### Customization

#### Custom Overlay

Supply an `overlay` closure to replace the default reader chrome. You receive an `EPUBReaderOverlayContext` with all the state and actions you need (title, author, current locator, font-size binding, close/navigate callbacks, etc.).

```swift
struct CustomOverlayExample: View {
    @State private var showReader = false
    @State private var savedLocator: EPUBReaderSwiftUILocator?
    @State private var savedPreferences = EPUBReaderSwiftUIPreferences()

    var body: some View {
        Button("Open with Custom Overlay") {
            showReader = true
        }
        .fullScreenCover(isPresented: $showReader) {
            EPUBReaderView(
                remoteURL: "https://www.gutenberg.org/ebooks/9662.epub3.images",
                initialLocator: savedLocator,
                initialPreferences: savedPreferences
            ) { locator, preferences in
                savedLocator = locator
                savedPreferences = preferences
                showReader = false
            } overlay: { context in
                // Build any SwiftUI overlay you want.
                // 'context' exposes: .title, .author, .chapterTitle,
                // .totalProgression, .seekIndex, .showControls, .fontSize, .theme, .textAlignment,
                // .close(), .showTableOfContents(), .goToProgression(_:)
                VStack {
                    if context.showControls {
                        HStack {
                            Button(action: context.close) {
                                Image(systemName: "chevron.left")
                                Text("Library")
                            }
                            Spacer()
                            Button(action: context.showTableOfContents) {
                                Image(systemName: "list.bullet")
                            }
                        }
                        .padding()
                        .background(.ultraThinMaterial)
                    }
                    Spacer()
                }
            }
        }
    }
}
```

#### Custom Table of Contents

The reader model, `EPUBReaderTOCContext` and `EPUBReaderOverlayContext` expose the same chapter data. Use `tableOfContents` and each link’s `children` for an expandable tree. For an indented list, use the same public helpers as the default reader.

| API | What it gives you |
| --- | --- |
| `chapterRows` | All entries in publication order, with each parent followed by its children. Flat books keep their original order. |
| `row.id` | The zero-based index in this book’s flattened list. Use it for SwiftUI identity even when links share a URL. Save a locator for persistence. |
| `row.depth` | The indentation level, starting at zero. |
| `row.link` | The original link, including its title, destination and children. |
| `row.hasDestination` | Whether the entry supplies a target. Render headings with a blank or `#` target as plain text. |
| `currentChapterIndex` | The matching row ID, or `nil` if the reader cannot identify a chapter. |
| `seekIndex.startPosition(for: row.link)` | The starting page or location when available. Multiple anchors in one file may share a single known start. |

Pass this view to the `tocView` closure on `EPUBReaderView` to replace just the contents sheet. Selecting a destination closes the sheet automatically.

```swift
import SwiftUI
import EPUBReaderSwiftUI

struct BookContents: View {
    let context: EPUBReaderTOCContext

    var body: some View {
        NavigationView {
            List(context.chapterRows) { row in
                let title = Text(row.link.title ?? "Untitled")
                HStack {
                    if row.hasDestination {
                        Button { context.navigateToLink(row.link) } label: { title }
                    } else {
                        title.bold()
                    }
                    Spacer()
                    if row.id == context.currentChapterIndex {
                        Image(systemName: "book.fill").accessibilityLabel("Current chapter")
                    }
                    if let start = context.seekIndex.startPosition(for: row.link) {
                        Text("\(start)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, CGFloat(row.depth) * 16)
            }
            .navigationTitle(context.title ?? "Chapters")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close", action: context.dismiss)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct CustomTOCExample: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        EPUBReaderView(
            url: url,
            onClose: { _, _ in dismiss() },
            tocView: { BookContents(context: $0) }
        )
    }
}
```

For an inline list in a custom overlay, call `context.navigateToLink(row.link)`. Your overlay controls its own visibility. With `EPUBReaderContent`, call `await reader.navigateToLink(row.link)`. In a custom bookshelf reader, the same model is available as `session.reader`.

To match a saved locator without moving the reader, use the standalone helpers. The seek index helps match chapters that continue across multiple files.

```swift
let rows = EPUBChapterRow.flatten(reader.tableOfContents)
let index = EPUBChapterRow.currentIndex(
    in: rows, locator: savedLocator, seekIndex: reader.seekIndex
)
```

The contents context also includes the theme, current locator, bookmarks, highlights and navigation actions. Check `context.supportsHighlights` before showing a Highlights tab.

#### Highlighting & Notes

EPUBReaderSwiftUI has built-in highlighting support powered by Readium's Decoration API. Users can select text, tap **Highlight** in the context menu, and then tap existing highlights to change their color, style, add a note, or delete them.

Highlighting is **opt-in** — the "Highlight" menu item only appears when you provide an `onHighlightCreated` callback. Your app owns the `[EPUBHighlight]` array and is responsible for persisting it (UserDefaults, Core Data, CloudKit, etc.).

##### Minimal example (built-in edit UI)

Pass `highlights` and `onHighlightCreated` — the library provides a default popover for editing color, style, notes, and deleting:

```swift
struct HighlightExample: View {
    @State private var showReader = false
    @State private var savedLocator: EPUBReaderSwiftUILocator?
    @State private var savedPreferences = EPUBReaderSwiftUIPreferences()
    @State private var highlights: [EPUBHighlight] = []

    var body: some View {
        Button("Open Reader") { showReader = true }
        .fullScreenCover(isPresented: $showReader) {
            EPUBReaderView(
                remoteURL: "https://www.gutenberg.org/ebooks/1497.epub3.images",
                initialLocator: savedLocator,
                initialPreferences: savedPreferences,
                highlights: $highlights,
                onHighlightCreated: { highlights.append($0) },
                onClose: { locator, preferences in
                    savedLocator = locator
                    savedPreferences = preferences
                    showReader = false
                }
            )
        }
    }
}
```

##### Custom highlight tap handler

To replace the built-in edit UI with your own, provide an `onHighlightTapped` callback:

```swift
EPUBReaderView(
    remoteURL: "https://example.com/book.epub",
    highlights: $highlights,
    onHighlightCreated: { highlights.append($0) },
    onHighlightTapped: { event in
        // event.highlight — the tapped EPUBHighlight
        // event.rect      — bounding rect for anchoring a popover
        selectedHighlight = event.highlight
        showMyCustomEditor = true
    },
    onClose: { locator, preferences in
        showReader = false
    }
)
```

##### EPUBHighlight

| Property | Type | Description |
|---|---|---|
| `id` | `String` | Unique identifier (UUID by default). |
| `locator` | `Locator` | Readium locator — position in the book. |
| `color` | `EPUBHighlightColor` | `.yellow`, `.green`, `.blue`, `.red`, `.purple`. |
| `style` | `EPUBHighlightStyle` | `.highlight` (background) or `.underline`. |
| `note` | `String?` | Optional user note attached to the highlight. |
| `highlightText` | `String?` | The selected text (read-only, from the locator). |

`EPUBHighlight` conforms to `Codable`, `Identifiable`, `Equatable`, and `Hashable`, so you can serialize it directly with `JSONEncoder`/`JSONDecoder`.

#### Bookmarks

The reader keeps bookmarks in memory for the current session. Pass a `bookmarks` binding to keep them after closing the reader or to persist them in your app. A filled bookmark marks the current page.

##### Minimal example

```swift
struct BookmarkExample: View {
    @State private var showReader = false
    @State private var savedLocator: EPUBReaderSwiftUILocator?
    @State private var savedPreferences = EPUBReaderSwiftUIPreferences()
    @State private var bookmarks: [EPUBBookmark] = []

    var body: some View {
        Button("Open Reader") { showReader = true }
        .fullScreenCover(isPresented: $showReader) {
            EPUBReaderView(
                remoteURL: "https://www.gutenberg.org/ebooks/1497.epub3.images",
                initialLocator: savedLocator,
                initialPreferences: savedPreferences,
                bookmarks: $bookmarks,
                onClose: { locator, preferences in
                    savedLocator = locator
                    savedPreferences = preferences
                    showReader = false
                }
            )
        }
    }
}
```

##### Custom overlay with bookmarks

In custom overlays, use the bookmark properties on `EPUBReaderOverlayContext`:

```swift
// Inside your custom overlay:
Button(action: context.toggleBookmark) {
    Image(systemName: context.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
}

// List all bookmarks:
ForEach(context.bookmarks) { bookmark in
    Text(bookmark.chapterTitle ?? "Unknown")
}
```

##### EPUBBookmark

| Property | Type | Description |
|---|---|---|
| `id` | `String` | Unique identifier (UUID by default). |
| `locator` | `Locator` | Readium locator — position in the book. |
| `createdAt` | `Date` | When the bookmark was created. |
| `chapterTitle` | `String?` | Chapter title (read-only, from the locator). |
| `progression` | `Double?` | Overall reading progression 0.0–1.0 (read-only). |

`EPUBBookmark` conforms to `Codable`, `Identifiable`, `Equatable`, and `Hashable`.

## Optional passage chat

Add the **EPUBReaderChat** library product from this package to your app target. It uses the existing reader and Readium dependencies and supplies no UI. The default reader has no chat controls.

Call `capture(from:)` on the mounted content-only reader when someone taps Discuss. It uses their selection or, without a selection, the visible page. Keep the returned chat for follow-up questions about that moment in the book.

```swift
import EPUBReaderSwiftUI
import EPUBReaderChat

@MainActor
func beginDiscussion(in reader: EPUBReaderViewModel) async throws -> EPUBBookChat {
    let context = try await EPUBChatContext.capture(from: reader)
    return EPUBBookChat(context: context)
}

@MainActor
func discuss(_ message: String, in chat: EPUBBookChat, apiKey: String, model: String) async throws {
    try await chat.send(message, apiKey: apiKey, model: model)
}
```

The snapshot includes available title, author and chapter information. It prioritizes the passage, then fills the remaining space with earlier text from the same document and, when available, the end of the previous EPUB reading-order item. Capture can fail on image-only pages or if navigation changes. For precise control over the stopping point, select the text. For a standalone excerpt, use `EPUBBookChat(passage:)`.

Observe `chat.turns` for each `question` and streaming `answer`, and `chat.isSending` for request state. Cancel the calling task to stop. Failed or cancelled turns are removed. Create a new chat when switching passages or books.

Only `send` contacts OpenRouter. Show `chat.context` before sharing it with OpenRouter and the model provider. Each request includes book metadata, the passage and preceding text (up to 8,000 characters combined), the new message (up to 2,000), and at most six recent complete exchanges (8,000 characters combined). These character limits don't guarantee a fit for every model's token window. The chat keeps its transcript in memory and does not save the API key. The model is instructed to avoid spoilers but can draw on prior knowledge.

## 🔧 How it works (at a high level)

1. The EPUB file is unzipped into a temporary directory.  
2. The OPF file (manifest/spine) is parsed to discover chapters, metadata and Table of Contents.  
3. A `WKWebView` inside SwiftUI is used to display the HTML content of each chapter.  
4. Navigation controls allow moving between chapters or pages.  
5. State management handles current chapter, progress, bookmarks.

## 📚 Supported EPUB Features

- Standard EPUB 2/EPUB 3 packages (ZIP‑based).  
- Basic HTML + CSS rendering via WebKit.  
- Table of Contents.  
- Local images/fonts inside the EPUB.

## ⚠️ Limitations & Known Issues

- Does **not** support advanced EPUB features such as media overlays (audio syncing), fixed‑layout books, or interactive content (unless explicitly added).  
- Performance may degrade for very large books or very high font sizes — advisable to test on real devices.  
- Annotations beyond highlights and bookmarks are not included out-of-the-box (you may need to extend).  
- SwiftUI integration means there may be some bridging to UIKit/WebKit under the hood.

## 📖 License

MIT (or whichever license specified in the repository).  
See `LICENSE` for details.

## 🤝 Contributing

Contributions, bug reports and feature requests are welcome!  
Please open an issue or PR describing the improvement, and follow the code style (SwiftLint, SwiftFormat) as used in the project.

## 👤 Author

Created by [jtCodes](https://github.com/jtCodes) — thank you for sharing your work.

---

*Enjoy reading!*
