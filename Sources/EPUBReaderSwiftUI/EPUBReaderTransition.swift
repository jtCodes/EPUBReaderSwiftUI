import SwiftUI

public extension View {
    /// Marks the cover or row the reader zooms from and back to.
    /// Use a stable, unique ID for each visible source in the namespace.
    @ViewBuilder
    func epubReaderTransitionSource<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
    }

    /// Presents the reader full screen, matching the source on iOS 18 and later.
    /// Set the binding to false in the reader's onClose callback.
    func epubReaderCover<ID: Hashable, Reader: View>(
        isPresented: Binding<Bool>,
        sourceID: ID,
        in namespace: Namespace.ID,
        @ViewBuilder content: @escaping () -> Reader
    ) -> some View {
        fullScreenCover(isPresented: isPresented) {
            content().modifier(ReaderZoom(sourceID: sourceID, namespace: namespace))
        }
    }
}

struct ReaderZoom<ID: Hashable>: ViewModifier {
    let sourceID: ID
    let namespace: Namespace.ID
    var enabled = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Self.Content) -> some View {
        if #available(iOS 18.0, *), enabled, !reduceMotion {
            content
                .navigationTransition(.zoom(sourceID: sourceID, in: namespace))
                // Keep dismissal on the reader's onClose path so progress is saved.
                .interactiveDismissDisabled()
        } else {
            content
        }
    }
}
