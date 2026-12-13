import Combine
import SwiftUI

/// A presentation-independent dismissal request. Keep one instance per reader.
/// Requests made without an active reader are ignored, never queued for a later book.
@MainActor
public final class EPUBReaderDismissAction {
    fileprivate let requests = PassthroughSubject<Void, Never>()

    public init() {}

    public func dismiss() {
        requests.send(())
    }
}

private struct ReaderDismissActionKey: EnvironmentKey {
    static let defaultValue: EPUBReaderDismissAction? = nil
}

private extension EnvironmentValues {
    var readerDismissAction: EPUBReaderDismissAction? {
        get { self[ReaderDismissActionKey.self] }
        set { self[ReaderDismissActionKey.self] = newValue }
    }
}

public extension View {
    /// Connect an app-owned action without adding any controls. EPUBReaderView
    /// invokes onClose. EPUBBookshelf closes the currently presented book.
    func epubReaderDismissAction(_ action: EPUBReaderDismissAction) -> some View {
        environment(\.readerDismissAction, action)
    }
}

/// Listen for requests independently of loading, navigation, or toolbar visibility.
struct ReaderDismissHandler: ViewModifier {
    @Environment(\.readerDismissAction) private var action
    let dismiss: () -> Void

    func body(content: Self.Content) -> some View {
        if let action {
            content.onReceive(action.requests) { dismiss() }
        } else {
            content
        }
    }
}
