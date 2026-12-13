import SwiftUI

/// The default controls float above the page without changing the navigator's layout.
public struct DefaultEPUBReaderOverlay: View {
    public let context: EPUBReaderOverlayContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsAppearance = false
    @State private var isSeeking = false
    @State private var canRedo = false
    @State private var pendingLocation: EPUBReaderSwiftUILocator?
    @State private var returnLocation: EPUBReaderSwiftUILocator?

    public init(context: EPUBReaderOverlayContext) {
        self.context = context
    }

    public var body: some View {
        VStack(spacing: 0) {
            if context.showControls {
                header.transition(transition(from: .top))
            }
            Spacer(minLength: 0)
            if context.showControls {
                Group {
                    if showsAppearance {
                        appearance
                    } else {
                        navigation
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .frame(maxWidth: 540)
                .background {
                    if !isSeeking {
                        Color.clear.readerSurface(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                .background(ReaderEdgeFade(edge: .bottom, theme: context.theme.wrappedValue))
                .transition(transition(from: .bottom))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .preferredColorScheme(context.theme.wrappedValue.readerColorScheme)
        .onChange(of: context.currentLocator) { locator in
            if locator?.href == pendingLocation?.href { pendingLocation = nil }
        }
        .task(id: pendingLocation) {
            // A same-screen jump or a failed navigation may never produce a locator callback.
            guard pendingLocation != nil else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { pendingLocation = nil }
        }
        .onChange(of: context.showControls) { visible in
            if !visible {
                showsAppearance = false
                isSeeking = false
            }
        }
    }

    @ViewBuilder private var appearance: some View {
        let settings = ReaderAppearance(context: context, close: toggleAppearance)
        if #available(iOS 16, *) {
            ViewThatFits(in: .vertical) {
                settings.fixedSize(horizontal: false, vertical: true)
                ScrollView { settings }
            }
        } else {
            settings
        }
    }

    private func transition(from edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private func toggleAppearance() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { showsAppearance.toggle() }
    }

    @ViewBuilder private var header: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 8) { headerItems }
            } else {
                headerItems
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(ReaderEdgeFade(edge: .top, theme: context.theme.wrappedValue))
    }

    private var headerItems: some View {
        HStack(spacing: 12) {
            Button(action: context.close) {
                Image(systemName: "xmark")
                    .font(.body.weight(.medium))
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .readerSurface(Circle(), interactive: true)
            .accessibilityLabel("Close book")

            VStack(spacing: 2) {
                Text(context.title ?? "Reading")
                    .font(.system(.headline, design: .serif))
                if let author = context.author, !author.isEmpty {
                    Text(author).font(.caption).foregroundStyle(.primary.opacity(0.72))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)

            Button(action: context.toggleBookmark) {
                Image(systemName: context.isCurrentPageBookmarked ? "bookmark.fill" : "bookmark")
                    .font(.body.weight(.medium))
                    .foregroundStyle(context.isCurrentPageBookmarked ? Color.accentColor : .primary)
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
            }
            .readerSurface(Circle(), interactive: true)
            .disabled(context.currentLocator == nil)
            .accessibilityLabel(context.isCurrentPageBookmarked ? "Remove bookmark" : "Add bookmark")
            .contextMenu {
                Button(action: context.showBookmarkList) {
                    Label("Show bookmarks", systemImage: "bookmark")
                }
            }
        }
    }

    private func seek(to target: Double) {
        let origin = pendingLocation ?? context.currentLocator
        guard target != origin?.locations.totalProgression else { return }
        returnLocation = origin
        pendingLocation = context.seekIndex.locator(at: target)
        canRedo = false
        context.goToProgression(target)
    }

    private var navigation: some View {
        let progress = pendingLocation?.locations.totalProgression ?? context.totalProgression
        let chapter = pendingLocation?.locations.totalProgression.flatMap {
            context.seekIndex.preview(at: $0)?.chapterTitle
        } ?? context.chapterTitle
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: context.showTableOfContents) {
                    HStack(spacing: 10) {
                        Image(systemName: "list.bullet")
                        Text(chapter ?? "Contents")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.up")
                            .font(.caption2.bold()).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Table of contents and bookmarks")
                .accessibilityValue(chapter ?? "")

                if let location = returnLocation {
                    Button {
                        returnLocation = pendingLocation ?? context.currentLocator
                        pendingLocation = location
                        canRedo.toggle()
                        context.navigateToLocator(location)
                    } label: {
                        Image(systemName: canRedo ? "arrow.uturn.forward" : "arrow.uturn.backward")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(canRedo ? "Redo page skip" : "Undo page skip")
                }
                if context.supportsTextAlignment {
                    Button(action: toggleAppearance) {
                        Text("Aa").font(.system(.title3, design: .serif).weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Reading appearance")
                }
            }
            .opacity(isSeeking ? 0 : 1)
            .allowsHitTesting(!isSeeking)
            if let progress {
                ReaderSeekBar(progress: progress, index: context.seekIndex, isSeeking: $isSeeking, seek: seek)
            }
        }
    }
}

private struct ReaderAppearance: View {
    let context: EPUBReaderOverlayContext
    let close: () -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        VStack(spacing: verticalSizeClass == .compact ? 2 : 8) {
            HStack {
                Text("Appearance").font(.headline)
                Spacer()
                Button("Reset") {
                    context.fontSize.wrappedValue = 1
                    context.textAlignment.wrappedValue = .publisher
                    context.theme.wrappedValue = .light
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                Button(action: close) {
                    Image(systemName: "checkmark").font(.body.bold()).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Done")
            }

            HStack(spacing: 10) {
                theme(.light, "Light", .white)
                theme(.sepia, "Sepia", Color(red: 0.98, green: 0.94, blue: 0.84))
                theme(.dark, "Dark", Color(white: 0.11))
            }

            HStack(spacing: 6) {
                sizeButton(-0.25)
                Slider(value: context.fontSize, in: 0.75...2, step: 0.25)
                    .tint(.primary)
                    .accessibilityLabel("Text size")
                    .accessibilityValue(context.fontSize.wrappedValue.formatted(.percent))
                sizeButton(0.25)
                Text(context.fontSize.wrappedValue.formatted(.percent))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize().accessibilityHidden(true)
            }

            Picker("Text alignment", selection: context.textAlignment) {
                Text("Book").accessibilityLabel("Book default").tag(EPUBTextAlignment.publisher)
                Image(systemName: "text.alignleft").accessibilityLabel("Left").tag(EPUBTextAlignment.left)
                Image(systemName: "text.aligncenter").accessibilityLabel("Center").tag(EPUBTextAlignment.center)
                Image(systemName: "text.alignright").accessibilityLabel("Right").tag(EPUBTextAlignment.right)
                Image(systemName: "text.justify").accessibilityLabel("Justified").tag(EPUBTextAlignment.justified)
            }
            .pickerStyle(.segmented)
            .padding(.bottom, 10)
        }
    }

    private func sizeButton(_ change: Double) -> some View {
        let value = context.fontSize.wrappedValue
        return Button {
            context.fontSize.wrappedValue = min(2, max(0.75, value + change))
        } label: {
            Text("A").font(.system(change < 0 ? .subheadline : .title2, design: .serif))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(change < 0 ? "Decrease text size" : "Increase text size")
        .disabled(change < 0 ? value <= 0.75 : value >= 2)
    }

    private func theme(_ theme: EPUBReaderTheme, _ title: LocalizedStringKey, _ color: Color) -> some View {
        let selected = context.theme.wrappedValue == theme
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            context.theme.wrappedValue = theme
        } label: {
            Text(title).font(.system(.subheadline, design: .serif).weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundColor(theme == .dark ? .white : .black)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(color, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.14)))
                .overlay(shape.inset(by: -3).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension View {
    @ViewBuilder func readerSurface<S: Shape>(_ shape: S, interactive: Bool = false) -> some View {
        if #available(iOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.primary.opacity(0.09), lineWidth: 0.5).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        }
    }
}

/// Fade the underlying page at the screen edge without capturing taps on the text.
private struct ReaderEdgeFade: View {
    let edge: VerticalEdge
    let theme: EPUBReaderTheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let paper = theme == .sepia ? Color(red: 0.98, green: 0.96, blue: 0.91) : Color(uiColor: .systemBackground)
        Rectangle()
            .fill(.regularMaterial)
            .overlay(paper.opacity(reduceTransparency ? 1 : 0.52))
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.62),
                                         .init(color: .clear, location: 1)],
                                 startPoint: edge == .top ? .top : .bottom,
                                 endPoint: edge == .top ? .bottom : .top))
            .padding(edge == .top ? .bottom : .top, -42)
            .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
            .allowsHitTesting(false)
    }
}

struct ReaderLoadStatus: View {
    let message: String
    let dismiss: () -> Void
    let retry: (() -> Void)?
    @State private var showProgress = false

    var body: some View {
        Group {
            if let retry {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 16) {
                            Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.secondary)
                            Text("Couldn’t open this book").font(.title2.bold())
                            Text(message).font(.subheadline).foregroundStyle(.secondary)
                            Button("Try Again", action: retry).buttonStyle(.borderedProminent)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 66)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                    }
                }
            } else {
                // Only delay the progress indicator. Close and errors are immediately available.
                Color.clear
                    .overlay {
                        if showProgress { ProgressView(message).foregroundStyle(.secondary) }
                    }
                    .task {
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        if !Task.isCancelled { showProgress = true }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            Button(action: dismiss) {
                Image(systemName: "xmark").frame(width: 46, height: 46).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .readerSurface(Circle(), interactive: true)
            .accessibilityLabel("Close book")
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }
}

extension View {
    @ViewBuilder func readerEditorPresentation() -> some View {
        if #available(iOS 16, *) {
            presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        } else {
            self
        }
    }
}
