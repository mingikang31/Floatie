import SwiftUI
import AppKit
import WebKit

/// Container that swaps the active web view in as its only subview and keeps it first responder (without stealing focus from native text inputs).
@MainActor
final class WebContainerView: NSView {
    private(set) weak var currentWebView: WKWebView?
    private var keyObserver: NSObjectProtocol?

    /// Shown instead of a web view while a provider's store is being deleted (no view may exist then).
    private lazy var spinner: NSProgressIndicator = {
        let p = NSProgressIndicator()
        p.style = .spinning
        p.controlSize = .regular
        p.isIndeterminate = true
        p.isDisplayedWhenStopped = false
        p.translatesAutoresizingMaskIntoConstraints = false
        addSubview(p)
        NSLayoutConstraint.activate([p.centerXAnchor.constraint(equalTo: centerXAnchor), p.centerYAnchor.constraint(equalTo: centerYAnchor)])
        return p
    }()

    func show(_ webView: WKWebView?, pending: Bool = false) {
        if webView == nil && pending {
            spinner.startAnimation(nil)
        } else {
            (subviews.first { $0 is NSProgressIndicator } as? NSProgressIndicator)?.stopAnimation(nil)
        }
        guard webView !== currentWebView else { return }
        currentWebView?.removeFromSuperview()
        currentWebView = webView
        guard let webView else { return }
        webView.frame = bounds
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
        focusSoon()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        keyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusSoon() }
        }
        focusSoon()
    }

    private func focusSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.isKeyWindow, let wv = self.currentWebView else { return }
            if let responder = window.firstResponder as? NSView {
                // Keep focus when it is already in the web view / container, or in a native text input
                // elsewhere in the panel (e.g. the Phase 4 prompt field).
                if responder.isDescendant(of: self) { return }
                if responder is NSTextView || responder is NSTextField { return }
            }
            window.makeFirstResponder(wv)
        }
    }
}

struct WebViewRepresentable: NSViewRepresentable {
    let manager: ProviderWebManager
    let providerID: UUID?
    /// Changes whenever the manager replaced a web view, so SwiftUI re-runs `updateNSView`.
    var revision = 0

    func makeNSView(context: Context) -> WebContainerView {
        let c = WebContainerView()
        c.show(providerID.flatMap { manager.webView(for: $0) }, pending: providerID != nil)
        return c
    }

    func updateNSView(_ nsView: WebContainerView, context: Context) {
        nsView.show(providerID.flatMap { manager.webView(for: $0) }, pending: providerID != nil)
    }
}
