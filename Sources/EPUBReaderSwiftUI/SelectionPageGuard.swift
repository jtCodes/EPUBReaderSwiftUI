import UIKit
import WebKit
import ReadiumNavigator

/// Observe the native selection handles without competing with WebKit's gestures.
/// WebKit can cancel DOM touch events as soon as it starts a selection.
final class SelectionPageGuard: UIGestureRecognizer, WKScriptMessageHandler {
    weak var navigator: EPUBNavigatorViewController?
    private weak var selectedView: WKWebView?
    private var observation: NSKeyValueObservation?
    private var forwardLimit: CGFloat = 0
    private var pageWidth: CGFloat = 0
    private let edge = SelectionEdge()

    func install(in controller: WKUserContentController) {
        controller.add(self, contentWorld: .defaultClient, name: "epubSelection")
        controller.addUserScript(WKUserScript(
            source: Self.selectionScript, injectionTime: .atDocumentStart,
            forMainFrameOnly: true, in: .defaultClient
        ))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let webView = message.webView else { return }
        if message.body as? Bool != true {
            if webView === selectedView { stopObserving() }
            return
        }

        let scroll = webView.scrollView
        guard scroll.isPagingEnabled, scroll.bounds.width > 0 else { return }
        edge.reset()
        selectedView = webView
        forwardLimit = scroll.contentOffset.x
        pageWidth = scroll.bounds.width
        observation = scroll.observe(\.contentOffset) { [weak self] scroll, _ in
            // UIKit delivers content offset changes synchronously on the main thread.
            MainActor.assumeIsolated { self?.limitAutoScroll(scroll) }
        }
    }

    private func stopObserving() {
        edge.reset()
        observation = nil
        selectedView = nil
    }

    private var rtl: Bool { navigator?.presentation.readingProgression == .rtl }

    private func limitAutoScroll(_ scroll: UIScrollView) {
        // Readium clears the selection when a normal page swipe begins.
        guard scroll.isPagingEnabled, scroll.bounds.width == pageWidth,
              !scroll.isDragging, !scroll.isDecelerating else {
            stopObserving()
            return
        }
        let x = scroll.contentOffset.x
        if rtl ? x < forwardLimit - 0.5 : x > forwardLimit + 0.5 {
            scroll.contentOffset.x = forwardLimit
        }
    }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        edge.reset()
        guard numberOfTouches == 1 else {
            state = .failed
            return
        }
        // A handle can be picked up repeatedly without clearing the selection.
        // Never reuse an unconsumed page turn from the previous drag.
        if let webView = selectedView {
            setLimit(in: webView, allowNext: false)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let webView = selectedView, let touch = touches.first else { return }
        let scroll = webView.scrollView
        guard !scroll.isDragging, !scroll.isDecelerating else {
            edge.reset()
            return
        }
        edge.update(from: touch.previousLocation(in: webView), to: touch.location(in: webView),
                    size: webView.bounds.size, rtl: rtl) { [weak self, weak webView] in
            guard let self, let webView, self.selectedView === webView,
                  self.numberOfTouches == 1, webView.window != nil,
                  !webView.scrollView.isDragging, !webView.scrollView.isDecelerating else { return }
            self.setLimit(in: webView, allowNext: true)
        }
    }

    override func reset() {
        edge.reset()
        super.reset()
    }

    private func setLimit(in webView: WKWebView, allowNext: Bool) {
        let distance = allowNext ? pageWidth : 0
        forwardLimit = webView.scrollView.contentOffset.x + (rtl ? -distance : distance)
        webView.evaluateJavaScript("window.setSelectionPageLimit?.(\(allowNext))", in: nil,
                                   in: .defaultClient, completionHandler: nil)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        edge.reset()
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        edge.reset()
        state = .failed
    }

    // A selection can spill into the next CSS column even without scrolling.
    // Restore its last in-page endpoint before Readium reads the range.
    private static let selectionScript = """
    (() => {
        let last, limit, direction;
        const notify = active => webkit.messageHandlers.epubSelection.postMessage(active);
        const reset = () => {
            if (last) notify(false);
            last = null;
        };
        window.addEventListener('resize', reset);
        window.addEventListener('pagehide', reset);
        window.setSelectionPageLimit = allowNext => {
            limit = direction * scrollX + (allowNext ? 2 : 1) * innerWidth;
        };
        document.addEventListener('selectionchange', () => {
            const selection = getSelection();
            if (!selection || selection.isCollapsed || !selection.rangeCount) return reset();
            if (document.documentElement.style.getPropertyValue('--USER__view').trim() === 'readium-scroll-on') return reset();
            const range = selection.getRangeAt(0);
            if (!last) {
                const style = getComputedStyle(document.documentElement);
                direction = style.direction === 'rtl' || style.writingMode === 'vertical-rl' ? -1 : 1;
                window.setSelectionPageLimit(false);
                notify(true);
            } else if (range.endContainer !== last.endContainer || range.endOffset !== last.endOffset) {
                const caret = range.cloneRange();
                caret.collapse(false);
                const rect = caret.getClientRects()[0];
                if (!rect) return;
                const fromLeadingEdge = direction < 0 ? innerWidth - rect.right : rect.left;
                if (direction * scrollX + fromLeadingEdge > limit + 1) {
                    range.setEnd(last.endContainer, last.endOffset);
                    return;
                }
            }
            last = range.cloneRange();
        });
    })();
    """
}

/// A stationary finger produces no more touch events, so time the hold independently.
@MainActor
final class SelectionEdge {
    private let edgeWidth: CGFloat = 18
    private var hold: Task<Void, Never>?
    private var didAdvance = false

    func reset() {
        hold?.cancel()
        hold = nil
        didAdvance = false
    }

    func update(from previous: CGPoint, to point: CGPoint, size: CGSize, rtl: Bool,
                onHold: @escaping @MainActor () -> Void) {
        let distance = rtl ? point.x : size.width - point.x
        if distance > 2 * edgeWidth { didAdvance = false }
        guard distance <= edgeWidth, point.y >= size.height - min(72, size.height * 0.1) else {
            hold?.cancel()
            hold = nil
            return
        }

        let previousDistance = rtl ? previous.x : size.width - previous.x
        guard !didAdvance, hold == nil, previousDistance > edgeWidth else { return }
        hold = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_000_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.hold = nil
            self.didAdvance = true
            onHold()
        }
    }
}
