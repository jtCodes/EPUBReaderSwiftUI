import SwiftUI

public extension View {
    /// Mark the visible label before adding outer padding or enlarging its tap area.
    /// The reader takes only the bounds and corner radius of this view.
    /// Use half the height for a capsule.
    @ViewBuilder
    func epubReaderTransitionSource<ID: Hashable>(
        id: ID, in namespace: Namespace.ID, cornerRadius: CGFloat? = nil
    ) -> some View {
        if #available(iOS 18, *) {
            modifier(ReaderSource(id: ReaderSourceID(namespace: namespace, value: id), radius: cornerRadius))
        } else {
            self
        }
    }

    /// Present a full-screen reader. Set isPresented to false in the reader's onClose callback.
    func epubReaderCover<ID: Hashable, Reader: View>(
        isPresented: Binding<Bool>, sourceID: ID, in namespace: Namespace.ID,
        @ViewBuilder content: @escaping () -> Reader
    ) -> some View {
        let item = Binding<SingleReader?>(
            get: { isPresented.wrappedValue ? SingleReader() : nil },
            set: { isPresented.wrappedValue = $0 != nil }
        )
        return epubReaderCover(item: item, sourceID: { _ in sourceID }, in: namespace) { _ in content() }
    }

    /// Use an existing item binding. The source ID can differ from the presentation item's ID.
    /// Set the binding to nil to animate back to the source, including on loading and error screens.
    @ViewBuilder
    func epubReaderCover<Item: Identifiable, ID: Hashable, Reader: View>(
        item: Binding<Item?>, sourceID: @escaping (Item) -> ID, in namespace: Namespace.ID,
        zoomEnabled: Bool = true, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Reader
    ) -> some View {
        if #available(iOS 18, *), zoomEnabled {
            modifier(ReaderCover(item: item, sourceID: sourceID, namespace: namespace,
                                 onDismiss: onDismiss, reader: content))
        } else {
            fullScreenCover(item: item, onDismiss: onDismiss, content: content)
        }
    }
}

private struct SingleReader: Identifiable {
    let id = 0
}

private struct ReaderSourceID: Hashable {
    let namespace: Namespace.ID
    let value: AnyHashable
}

private struct ReaderSources: PreferenceKey {
    static var defaultValue: [ReaderSourceID: ReaderAnchor] { [:] }

    static func reduce(value: inout [ReaderSourceID: ReaderAnchor],
                       nextValue: () -> [ReaderSourceID: ReaderAnchor]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

/// Look up geometry only at the two endpoints. Scrolling doesn't publish frame changes.
@MainActor
final class ReaderAnchor: NSObject {
    weak var view: UIView?
    var radius: CGFloat?

    var frame: CGRect? {
        guard let view, !view.isHidden, let window = view.window, !view.bounds.isEmpty else { return nil }
        let frame = view.convert(view.bounds, to: window)
        var visible = frame.intersection(window.bounds)
        var ancestor = view.superview
        while let parent = ancestor, !visible.isEmpty {
            guard !parent.isHidden else { return nil }
            if parent.clipsToBounds || parent is UIScrollView {
                visible = visible.intersection(parent.convert(parent.bounds, to: window))
            }
            ancestor = parent.superview
        }
        return visible.isEmpty ? nil : visible
    }

    var target: ReaderZoomTarget? {
        frame.map { ReaderZoomTarget(frame: $0, radius: radius) }
    }
}

private struct ReaderAnchorView: UIViewRepresentable {
    let anchor: ReaderAnchor
    let radius: CGFloat?

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        anchor.view = view
        anchor.radius = radius
    }
}

private struct ReaderSource: ViewModifier {
    let id: ReaderSourceID
    let radius: CGFloat?
    @State private var anchor = ReaderAnchor()

    func body(content: Self.Content) -> some View {
        content
            .background(ReaderAnchorView(anchor: anchor, radius: radius))
            .preference(key: ReaderSources.self, value: [id: anchor])
    }
}

struct ReaderZoomTarget {
    let frame: CGRect
    let radius: CGFloat

    init(frame: CGRect, radius: CGFloat?) {
        self.frame = frame
        let shortSide = min(frame.width, frame.height)
        self.radius = min(shortSide / 2, max(0, radius ?? min(12, shortSide * 0.1)))
    }

    func scale(in bounds: CGRect) -> CGFloat {
        guard !frame.isEmpty, !bounds.isEmpty else { return 1 }
        return max(frame.width / bounds.width, frame.height / bounds.height)
    }

    func offset(in bounds: CGRect) -> CGSize {
        guard !frame.isEmpty else { return .zero }
        return CGSize(width: frame.midX - bounds.midX, height: frame.midY - bounds.midY)
    }
}

// Keep the original item and its source together until the cover actually dismisses.
private struct ReaderPresentation<Item: Identifiable>: Identifiable {
    var id: Item.ID { book.id }
    let book: Item
    let source: ReaderZoomTarget?
}

@available(iOS 18, *)
private struct ReaderCover<Item: Identifiable, ID: Hashable, Reader: View>: ViewModifier {
    @Binding var item: Item?
    let sourceID: (Item) -> ID
    let namespace: Namespace.ID
    let onDismiss: (() -> Void)?
    let reader: (Item) -> Reader
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchors: [ReaderSourceID: ReaderAnchor] = [:]
    @State private var presented: ReaderPresentation<Item>?
    @State private var destination: ReaderZoomTarget?

    func body(content: Self.Content) -> some View {
        content
            .onPreferenceChange(ReaderSources.self) { anchors = $0 }
            .fullScreenCover(item: $presented, onDismiss: didDismiss) { presentation in
                if let source = presentation.source {
                    ReaderZoomSurface(source: source, destination: $destination, onClosed: { setPresented(nil) }) {
                        reader(presentation.book)
                    }
                    .interactiveDismissDisabled()
                    .presentationBackground(.clear)
                } else {
                    reader(presentation.book)
                }
            }
            .onChange(of: item?.id, initial: true) { _, _ in synchronize() }
    }

    private func target(for book: Item) -> ReaderZoomTarget? {
        guard !reduceMotion else { return nil }
        let key = ReaderSourceID(namespace: namespace, value: sourceID(book))
        return anchors[key]?.target
    }

    private func synchronize() {
        guard destination == nil, item?.id != presented?.id else { return }
        if let presented {
            // Resolve again in case the original control moved or was removed.
            destination = target(for: presented.book) ?? ReaderZoomTarget(frame: .zero, radius: 0)
            if presented.source == nil { self.presented = nil }
        } else if let item {
            let presentation = ReaderPresentation(book: item, source: target(for: item))
            if presentation.source == nil {
                presented = presentation
            } else {
                setPresented(presentation)
            }
        }
    }

    private func setPresented(_ presentation: ReaderPresentation<Item>?) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { presented = presentation }
    }

    private func didDismiss() {
        // An environment dismiss can also close the system cover directly.
        let replacing = destination != nil && item != nil
        if destination == nil { item = nil }
        destination = nil
        onDismiss?()
        if replacing { synchronize() }
    }
}

@available(iOS 18, *)
private struct ReaderZoomSurface<Reader: View>: View {
    let source: ReaderZoomTarget
    @Binding var destination: ReaderZoomTarget?
    let onClosed: () -> Void
    @ViewBuilder let reader: () -> Reader
    @State private var expanded = false

    var body: some View {
        GeometryReader { proxy in
            let bounds = proxy.frame(in: .global)
            let target = destination ?? source
            let insets = proxy.safeAreaInsets
            let canvas = CGSize(width: bounds.width + 2 * max(insets.leading, insets.trailing),
                                height: bounds.height + 2 * max(insets.top, insets.bottom))
            let full = expanded || target.frame.isEmpty
            let clip = full ? canvas : target.frame.size
            reader()
                .frame(width: bounds.width, height: bounds.height)
                // Keep the paper behind the safe areas even while the view is transformed.
                .frame(width: canvas.width, height: canvas.height)
                .background(Color(uiColor: .systemBackground))
                .scaleEffect(full ? 1 : target.scale(in: bounds))
                .mask {
                    RoundedRectangle(cornerRadius: full ? 0 : target.radius, style: .circular)
                        .frame(width: clip.width, height: clip.height)
                }
                .frame(width: bounds.width, height: bounds.height)
                .offset(full ? .zero : target.offset(in: bounds))
                // Reveal the actual control under the page before the shrink finishes.
                .animation(.easeInOut(duration: 0.15).delay(target.frame.isEmpty ? 0 : 0.12)) {
                    $0.opacity(expanded || destination == nil ? 1 : 0)
                }
                .allowsHitTesting(expanded && destination == nil)
        }
        .task {
            // Start in a new transaction after the unanimated cover has mounted.
            await Task.yield()
            guard !Task.isCancelled, destination == nil else { return }
            withAnimation(.snappy(duration: 0.34)) { expanded = true }
        }
        .onChange(of: destination != nil, initial: true) { _, closing in
            guard closing else { return }
            let animation: Animation = destination?.frame.isEmpty == true ? .easeOut(duration: 0.15) : .snappy(duration: 0.32)
            withAnimation(animation, completionCriteria: .logicallyComplete) {
                expanded = false
            } completion: {
                onClosed()
            }
        }
    }
}
