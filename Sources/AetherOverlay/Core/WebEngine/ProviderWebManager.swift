import AppKit
import Combine
import WebKit

/// Weak forwarding proxy so the user content controller (which retains its handlers) does not retain the manager.
@MainActor
private final class EscapeMessageProxy: NSObject, WKScriptMessageHandler {
    weak var manager: ProviderWebManager?
    init(manager: ProviderWebManager) { self.manager = manager }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        manager?.handleEscapeMessage(from: message.webView)
    }
}

/// Small transient message shown at the bottom of the panel (download finished / failed).
struct TransientBanner: Identifiable, Equatable {
    let id = UUID()
    let message: String
    /// When set, the banner offers "Show in Finder" for this file.
    let fileURL: URL?
    let isError: Bool
}

/// Owns one WKWebView per provider and routes navigation / popups.
@MainActor
final class ProviderWebManager: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, NSWindowDelegate {
    /// Matches the installed Safari (27.2). Note: WebKit supplies the "AppleWebKit/..." part itself.
    static let defaultApplicationName = "Version/27.2 Safari/605.1.15"

    let store: ProviderStore
    @Published private(set) var activeProviderID: UUID?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false

    /// Level of the overlay panel; popups open one level above it. Wired by the DependencyContainer.
    var panelLevelProvider: (@MainActor () -> NSWindow.Level)?
    /// The overlay panel; popups become its child windows so they hide / show with it and stay above it.
    var parentWindowProvider: (@MainActor () -> NSWindow?)?
    /// Called when a page reports an unhandled Escape key (the "aetherEsc" script message). Must be idempotent.
    var onEscape: (@MainActor () -> Void)?

    static let escapeMessageName = "aetherEsc"
    /// Internal-only scripts / handlers live in this named world, so page JavaScript (which runs in `.page`)
    /// can neither see nor post to them. The prompt injector deliberately stays in `.page`.
    static let internalWorld = WKContentWorld.world(name: "AetherOverlay")
    /// Bubble-phase listener: only fires when no page handler called preventDefault, so Esc still closes page
    /// menus / dialogs / stop-generation first. Plain Esc only (no modifiers, not during IME composition).
    private static let escapeScript = WKUserScript(
        source: """
        (function () {
          if (window.__aetherEscInstalled) return;
          window.__aetherEscInstalled = true;
          window.addEventListener('keydown', function (e) {
            if (e.key === 'Escape' && !e.defaultPrevented && !e.isComposing &&
                !e.metaKey && !e.ctrlKey && !e.altKey && !e.shiftKey) {
              try { window.webkit.messageHandlers.aetherEsc.postMessage(1); } catch (_) {}
            }
          }, false);
        })();
        """,
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: true,
        in: internalWorld
    )
    private lazy var escapeProxy = EscapeMessageProxy(manager: self)

    fileprivate func handleEscapeMessage(from webView: WKWebView?) {
        // Popups may share the opener's user content controller; only provider views dismiss the overlay.
        if let webView, popupViews.contains(ObjectIdentifier(webView)) { return }
        onEscape?()
    }

    static let minZoom = 0.5
    static let maxZoom = 3.0
    static let zoomStep = 0.1

    /// Optional custom UA override applied to all web views (nil = default Safari string).
    var customUserAgent: String? {
        didSet { for wv in webViews.values { wv.customUserAgent = customUserAgent } }
    }

    /// Bumped whenever a cached web view was replaced, so the container re-reads `webView(for:)`.
    @Published private(set) var webViewRevision = 0
    @Published private(set) var banner: TransientBanner?

    /// Idle minutes after which inactive provider web views are unloaded. 0 = never.
    var suspendAfterMinutes = 0

    private var webViews: [UUID: WKWebView] = [:]
    private var lastActive: [UUID: Date] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var suspendTimer: Timer?
    private var providerForWebView: [ObjectIdentifier: AIProvider] = [:]
    private var popups: [ObjectIdentifier: NSWindow] = [:]
    private var popupViews: Set<ObjectIdentifier> = []
    private var navObservers: [NSKeyValueObservation] = []
    /// Title / URL observations per cached view: any change counts as activity for background suspension.
    private var activityObservers: [UUID: [NSKeyValueObservation]] = [:]
    /// Isolated profiles whose store is being deleted: no web view may be (re)created on them meanwhile.
    /// Reference-counted so overlapping teardowns of the same profile (e.g. Clear Cookies + an edit that drops
    /// the profile) don't unblock view creation when the first one finishes.
    private var teardownCounts: [UUID: Int] = [:]
    private var isTearingDownAll = false
    private var lastExternalOpen: [ObjectIdentifier: Date] = [:]
    private static let maxPopups = 3
    private static let externalOpenInterval: TimeInterval = 2
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]

    init(store: ProviderStore, customUserAgent: String? = nil) {
        self.store = store
        super.init()
        self.customUserAgent = customUserAgent   // before the first web view exists, so its first request uses it
        activeProviderID = store.selectedProvider?.id
        if let id = activeProviderID { _ = webView(for: id) }
        observeActive()
        // Keep web views in step with the provider list (removal, URL / isolation edits, reorder).
        store.$providers.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcileProviders() }
        }.store(in: &cancellables)
        suspendTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.suspendIdleWebViews() }
        }
    }
    // No deinit invalidating `suspendTimer`: a nonisolated deinit cannot touch this @MainActor property in
    // Swift 6, and `isolated deinit` needs macOS 15.4+. The manager lives for the whole app run, and the timer
    // only holds `self` weakly.

    var activeWebView: WKWebView? {
        activeProviderID.flatMap { webViews[$0] }
    }

    private func observeActive() {
        navObservers.removeAll()
        guard let wv = activeWebView else { canGoBack = false; canGoForward = false; return }
        navObservers = [
            wv.observe(\.canGoBack, options: [.initial, .new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refreshNavState() }
            },
            wv.observe(\.canGoForward, options: [.initial, .new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refreshNavState() }
            }
        ]
    }

    private func refreshNavState() {
        let wv = activeWebView
        let back = wv?.canGoBack ?? false
        let fwd = wv?.canGoForward ?? false
        if canGoBack != back { canGoBack = back }
        if canGoForward != fwd { canGoForward = fwd }
    }

    // MARK: - Commands

    func goBack() { activeWebView?.goBack() }
    func goForward() { activeWebView?.goForward() }

    func reload() {
        guard let wv = activeWebView else { return }
        if wv.url == nil, let p = activeProvider { wv.load(URLRequest(url: p.startURL)) } else { wv.reload() }
    }

    func newChat() {
        guard let p = activeProvider, let wv = activeWebView else { return }
        wv.load(URLRequest(url: p.newChatURL ?? p.startURL))
    }

    func openCurrentInBrowser() {
        guard let url = activeWebView?.url ?? activeProvider?.startURL else { return }
        NSWorkspace.shared.open(url)
    }

    private static func zoomKey(_ id: UUID) -> String { "provider.zoom.\(id.uuidString)" }

    func zoom(for id: UUID) -> Double {
        let v = UserDefaults.standard.double(forKey: Self.zoomKey(id))
        return v > 0 ? min(max(v, Self.minZoom), Self.maxZoom) : 1.0
    }

    private func setZoom(_ value: Double) {
        guard let id = activeProviderID, let wv = activeWebView else { return }
        let clamped = min(max((value * 10).rounded() / 10, Self.minZoom), Self.maxZoom)
        wv.pageZoom = clamped
        UserDefaults.standard.set(clamped, forKey: Self.zoomKey(id))
    }

    func zoomIn() { if let wv = activeWebView { setZoom(wv.pageZoom + Self.zoomStep) } }
    func zoomOut() { if let wv = activeWebView { setZoom(wv.pageZoom - Self.zoomStep) } }
    func zoomReset() { setZoom(1.0) }

    /// Switches to the provider at `index` among the visible providers (Cmd+1..9).
    func selectProvider(at index: Int) {
        let visible = store.visibleProviders
        guard visible.indices.contains(index) else { return }
        selectProvider(visible[index].id)
    }

    var activeProvider: AIProvider? {
        store.providers.first { $0.id == activeProviderID }
    }

    func selectProvider(_ id: UUID) {
        guard store.providers.contains(where: { $0.id == id && !$0.isHidden }) else { return }
        let now = Date()
        if let old = activeProviderID { lastActive[old] = now }
        lastActive[id] = now
        activeProviderID = id
        store.selectedID = id
        _ = webView(for: id)
        observeActive()
    }

    /// Returns the cached web view for a provider, creating (and loading) it on first use.
    func webView(for id: UUID) -> WKWebView? {
        if let existing = webViews[id] { return existing }
        guard let provider = store.providers.first(where: { $0.id == id }), !provider.isHidden else { return nil }
        // While a store is being deleted, creating a view would resurrect it (and make the removal fail).
        if isTearingDownAll || (provider.isolatedProfile && teardownCounts[provider.profileID, default: 0] > 0) { return nil }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = ProfileDataStoreFactory.shared.dataStore(for: provider)
        config.applicationNameForUserAgent = Self.defaultApplicationName
        // OAuth popups are often opened after an await (no user gesture), so scripted window.open must reach
        // createWebViewWith; that method filters by host and rate-limits (see maxPopups / externalOpenInterval).
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        config.userContentController.addUserScript(Self.escapeScript)
        config.userContentController.add(escapeProxy, contentWorld: Self.internalWorld, name: Self.escapeMessageName)
        let wv = makeWebView(configuration: config, provider: provider)
        webViews[id] = wv
        lastActive[id] = Date()
        activityObservers[id] = [
            wv.observe(\.title, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.lastActive[id] = Date() }
            },
            wv.observe(\.url, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.lastActive[id] = Date() }
            }
        ]
        wv.load(URLRequest(url: provider.startURL))
        return wv
    }

    private func makeWebView(configuration: WKWebViewConfiguration, provider: AIProvider) -> WKWebView {
        let wv = WKWebView(frame: .zero, configuration: configuration)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true
        if let customUserAgent { wv.customUserAgent = customUserAgent }
        wv.pageZoom = zoom(for: provider.id)
        providerForWebView[ObjectIdentifier(wv)] = provider
        return wv
    }

    // MARK: - Prompt injection / focus / paste

    /// Injects `text` into the active provider's composer and submits it.
    func inject(_ text: String) async -> PromptInjectionResult {
        guard let wv = activeWebView else { return .failure("no-webview") }
        return await WebPromptInjector.inject(text, into: wv, provider: activeProvider)
    }

    /// Makes the active web view first responder (native keyboard focus). Returns false if it is not in a window.
    @discardableResult
    func focusWebView() -> Bool {
        guard let wv = activeWebView, let window = wv.window else { return false }
        return window.makeFirstResponder(wv)
    }

    /// Focuses the page's chat box (caret at the end). `skipIf` is re-checked after any waiting so a bar the
    /// user started typing in is never stolen from.
    func focusComposer(skipIf: (@MainActor () -> Bool)? = nil) async {
        // The web view may still be getting swapped into the window after a provider switch.
        var tries = 0
        while activeWebView?.window == nil, tries < 10 {
            try? await Task.sleep(for: .milliseconds(50))
            tries += 1
        }
        guard let wv = activeWebView, wv.window != nil else { return }
        if skipIf?() == true { return }
        wv.window?.makeFirstResponder(wv)
        let provider = activeProvider
        await WebPromptInjector.focusComposer(in: wv, provider: provider)
    }

    /// Focuses the composer and pastes the pasteboard through the responder chain (no synthesized events).
    func pasteClipboard() async {
        await focusComposer()
        guard let wv = activeWebView, let window = wv.window else { return }
        // The panel may still be coming up (e.g. right after a screen capture): give it up to ~1 s to become key.
        var waited = 0
        while !window.isKeyWindow, waited < 20 {
            try? await Task.sleep(for: .milliseconds(50))
            waited += 1
        }
        if !window.isKeyWindow { window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(wv)
        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
    }

    // MARK: - Link routing

    private static let userOpenableSchemes: Set<String> = ["mailto", "tel", "facetime"]

    private func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Whether a user-clicked link to `url` may stay in `webView`.
    ///
    /// Rules:
    ///  - Allowed hosts of the provider always stay.
    ///  - In a popup, only IdP hosts stay (everything else goes to the browser).
    ///  - In the main view, IdP hosts are normally NOT allowed from content links (a chat answer linking to
    ///    github.com/login should open in the browser), BUT when the view is already "mid-auth" (its current
    ///    host is not one of the provider's allowed hosts, e.g. on accounts.google.com or auth.openai.com)
    ///    links to IdP or allowed hosts stay, so multi-step login pages keep working.
    ///  - Anything else from a provider page goes to the default browser.
    private func linkStaysInView(_ url: URL, webView: WKWebView, provider: AIProvider) -> Bool {
        if HostPolicy.isAllowed(url, for: provider) { return true }
        let isPopup = popupViews.contains(ObjectIdentifier(webView))
        if isPopup { return HostPolicy.isIdP(url) }
        if let current = webView.url, current.host != nil, !HostPolicy.isAllowed(current, for: provider) {
            return HostPolicy.isIdP(url)   // (allowed targets already returned true above)
        }
        return false
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        if navigationAction.shouldPerformDownload { return .download }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        switch url.scheme?.lowercased() ?? "" {
        case "http", "https":
            break
        case "about":
            return .allow
        case "data":
            // Top-level navigation to data: is a classic phishing / spoofing vector; subframes (inline images,
            // embeds) are fine.
            return isMainFrame ? .cancel : .allow
        case "blob":
            // Main-frame blob: only for downloads (handled above via shouldPerformDownload).
            return isMainFrame ? .cancel : .allow
        case "file":
            return .cancel
        default:
            // Only mailto: / tel: / facetime: from a real user click reach the system. Every other custom
            // scheme (and every script / redirect driven one) is dropped silently.
            if navigationAction.navigationType == .linkActivated, Self.userOpenableSchemes.contains(url.scheme?.lowercased() ?? "") {
                open(url)
            }
            return .cancel
        }
        // Redirects, form posts and script navigations are always allowed so OAuth flows work.
        guard navigationAction.navigationType == .linkActivated else { return .allow }
        // Link clicks inside iframes are left alone.
        if let target = navigationAction.targetFrame, !target.isMainFrame { return .allow }
        guard let provider = providerForWebView[ObjectIdentifier(webView)] else { return .allow }
        guard linkStaysInView(url, webView: webView, provider: provider) else {
            open(url)
            return .cancel
        }
        if navigationAction.targetFrame == nil {
            // Internal target=_blank: navigate this view instead of spawning a window.
            webView.load(navigationAction.request)
            return .cancel
        }
        return .allow
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let provider = providerForWebView[ObjectIdentifier(webView)] else { return nil }
        let url = navigationAction.request.url
        let sourceIsPopup = popupViews.contains(ObjectIdentifier(webView))

        if let url, let scheme = url.scheme?.lowercased(), scheme != "about" {
            guard scheme == "http" || scheme == "https" else {
                if navigationAction.navigationType == .linkActivated, Self.userOpenableSchemes.contains(scheme) { open(url) }
                return nil
            }
            if HostPolicy.isIdP(url) {
                // OAuth / IdP popup
            } else if HostPolicy.isAllowed(url, for: provider) {
                if !sourceIsPopup {
                    webView.load(navigationAction.request)   // internal window.open: use the main view
                    return nil
                }
            } else {
                // Scripted window.open no longer needs a user gesture: at most one browser launch per 2 s per view.
                let key = ObjectIdentifier(webView)
                let now = Date()
                if let last = lastExternalOpen[key], now.timeIntervalSince(last) < Self.externalOpenInterval { return nil }
                lastExternalOpen[key] = now
                open(url)
                return nil
            }
        }
        // Otherwise: IdP, internal-from-popup, or about:blank / empty window.open (script fills it in later).
        // WebKit requires using the supplied configuration so window.opener keeps working.
        guard popupViews.count < Self.maxPopups else { return nil }
        let popup = makeWebView(configuration: configuration, provider: provider)
        popupViews.insert(ObjectIdentifier(popup))
        let width = max(windowFeatures.width?.doubleValue ?? 500, 360)
        let height = max(windowFeatures.height?.doubleValue ?? 650, 400)
        let window = PopupWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = popup
        window.level = popupLevel()
        window.collectionBehavior = FloatingOverlayPanel.overlayCollectionBehavior
        window.delegate = self
        window.title = url?.host ?? provider.name
        window.center()
        popups[ObjectIdentifier(popup)] = window
        // Child of the overlay panel: hides / shows with it and stays ordered above it. A child keeps its own
        // level (set above to panel level + 1), so it also stays above the panel when the panel floats.
        if let parent = parentWindowProvider?(), parent.isVisible {
            parent.addChildWindow(window, ordered: .above)
        }
        window.makeKeyAndOrderFront(nil)
        return popup
    }

    private func popupLevel() -> NSWindow.Level {
        let panelLevel = panelLevelProvider?() ?? .floating
        return NSWindow.Level(rawValue: max(panelLevel.rawValue, NSWindow.Level.floating.rawValue) + 1)
    }

    /// Re-applies the popup level (call when the panel level changes, e.g. Float Above Fullscreen).
    func refreshPopupLevels() {
        let level = popupLevel()
        for window in popups.values { window.level = level }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canCreateDirectories = false
        guard let window = webView.window else {
            return panel.runModal() == .OK ? panel.urls : nil
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<[URL]?, Never>) in
            panel.beginSheetModal(for: window) { response in
                continuation.resume(returning: response == .OK ? panel.urls : nil)
            }
        }
    }

    func webView(
        _ webView: WKWebView,
        decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo,
        type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        guard let provider = providerForWebView[ObjectIdentifier(webView)] else { return .prompt }
        return HostPolicy.host(origin.host, inAny: HostPolicy.allowedHosts(for: provider)) ? .grant : .prompt
    }

    func webViewDidClose(_ webView: WKWebView) {
        let key = ObjectIdentifier(webView)
        // window.close() from a main provider view is ignored; only popups are torn down.
        guard popupViews.contains(key) else { return }
        closePopup(key)
    }

    private func closePopup(_ key: ObjectIdentifier) {
        providerForWebView[key] = nil
        popupViews.remove(key)
        lastExternalOpen[key] = nil
        if let window = popups.removeValue(forKey: key) {
            window.delegate = nil
            window.parent?.removeChildWindow(window)
            (window.contentView as? WKWebView)?.stopLoading()
            window.contentView = nil
            window.close()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let window = popups[ObjectIdentifier(webView)], let title = webView.title, !title.isEmpty {
            window.title = title
        }
    }

    // MARK: - Downloads

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let fm = FileManager.default
        guard let dir = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return nil }
        var name = (suggestedFilename as NSString).lastPathComponent
        if name.isEmpty || name == "." || name == ".." { name = "download" }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        // Skip names that exist on disk AND names reserved by other downloads still in flight.
        let reserved = Set(downloadDestinations.values)
        var candidate = dir.appendingPathComponent(Self.fittedFilename(base: base, suffix: "", ext: ext))
        var n = 2
        while fm.fileExists(atPath: candidate.path) || reserved.contains(candidate) {
            candidate = dir.appendingPathComponent(Self.fittedFilename(base: base, suffix: " \(n)", ext: ext))
            n += 1
        }
        downloadDestinations[ObjectIdentifier(download)] = candidate
        return candidate
    }

    /// `base + suffix + .ext`, with `base` truncated so the whole name stays within `maxBytes` UTF-8 bytes
    /// (the common filesystem limit) while the extension is preserved.
    nonisolated static func fittedFilename(base: String, suffix: String, ext: String, maxBytes: Int = 255) -> String {
        var extPart = ext.isEmpty ? "" : "." + ext
        if extPart.utf8.count > 64 { extPart = "" }   // pathological extension: drop it rather than lose the name
        var b = base
        while !b.isEmpty, (b + suffix + extPart).utf8.count > maxBytes { b.removeLast() }
        if b.isEmpty { b = "download" }
        return b + suffix + extPart
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloadDestinations.removeValue(forKey: ObjectIdentifier(download)) else { return }
        showBanner(TransientBanner(message: "Downloaded \(url.lastPathComponent)", fileURL: url, isError: false))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let name = downloadDestinations.removeValue(forKey: ObjectIdentifier(download))?.lastPathComponent
        NSLog("AetherOverlay: download failed: \(error)")
        if (error as NSError).code == NSURLErrorCancelled { return }
        showBanner(TransientBanner(message: "Download failed" + (name.map { " (\($0))" } ?? "") + ": \(error.localizedDescription)", fileURL: nil, isError: true))
    }

    // MARK: - Banner

    func showBanner(_ new: TransientBanner) {
        banner = new
        let id = new.id
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.banner?.id == id { self?.banner = nil }
        }
    }

    func dismissBanner() { banner = nil }

    func revealBannerFile() {
        if let url = banner?.fileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        banner = nil
    }

    // MARK: - NSWindowDelegate (popups)

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let popup = window.contentView as? WKWebView else { return }
        window.parent?.removeChildWindow(window)
        let key = ObjectIdentifier(popup)
        popups[key] = nil
        providerForWebView[key] = nil
        popupViews.remove(key)
        lastExternalOpen[key] = nil
        popup.stopLoading()
        window.contentView = nil
    }

    /// Called when a popup loses key status (the container re-checks auto-hide for an unpinned panel).
    var onPopupResignKey: (@MainActor () -> Void)?

    func windowDidResignKey(_ notification: Notification) {
        onPopupResignKey?()
    }

    // MARK: - Provider list changes

    /// Applies the current `store.providers` to cached web views: evicts removed providers, refreshes the
    /// per-provider config (host policy, URLs) and recreates the view when the cookie store changed.
    private func reconcileProviders() {
        let providers = store.providers
        var replaced = false
        for id in Array(webViews.keys) {
            guard let wv = webViews[id] else { continue }
            guard let new = providers.first(where: { $0.id == id }) else {
                evictWebView(id)
                replaced = true
                continue
            }
            if new.isHidden {
                // Frees memory and closes its popups; cookies / data stay in the (untouched) data store.
                evictWebView(id)
                continue
            }
            let key = ObjectIdentifier(wv)
            guard let old = providerForWebView[key], old != new else { continue }
            if old.isolatedProfile != new.isolatedProfile || old.profileID != new.profileID {
                evictWebView(id)
                replaced = true
            } else {
                providerForWebView[key] = new   // URL / name / icon / hosts changed: no new web view needed
            }
        }
        // Popups carry a provider snapshot too; keep their host policy current.
        for (key, p) in providerForWebView where popupViews.contains(key) {
            if let new = providers.first(where: { $0.id == p.id }) { providerForWebView[key] = new }
        }
        let visible = providers.filter { !$0.isHidden }
        if let active = activeProviderID, !visible.contains(where: { $0.id == active }) {
            activeProviderID = store.selectedProvider?.id
            replaced = true
        } else if activeProviderID == nil, let first = visible.first {
            activeProviderID = first.id
            replaced = true
        }
        if let active = activeProviderID {
            if store.selectedID != active { store.selectedID = active }
            if webViews[active] == nil { _ = webView(for: active); replaced = true }
        }
        if replaced {
            observeActive()
            webViewRevision += 1
        }
    }

    // MARK: - Teardown / suspension

    /// Fully drops the cached web view for a provider, and any popup opened from it.
    func evictWebView(_ id: UUID) {
        closePopups { $0.id == id }
        guard let wv = webViews.removeValue(forKey: id) else { return }
        if id == activeProviderID { navObservers.removeAll() }
        activityObservers.removeValue(forKey: id)?.forEach { $0.invalidate() }
        lastExternalOpen[ObjectIdentifier(wv)] = nil
        wv.stopLoading()
        wv.removeFromSuperview()
        wv.navigationDelegate = nil
        wv.uiDelegate = nil
        wv.configuration.userContentController.removeAllScriptMessageHandlers()
        wv.configuration.userContentController.removeAllUserScripts()
        providerForWebView[ObjectIdentifier(wv)] = nil
        lastActive[id] = nil
    }

    private func closePopups(where matches: (AIProvider) -> Bool) {
        for key in popupViews where providerForWebView[key].map(matches) ?? true {
            closePopup(key)
        }
    }

    /// Unloads inactive provider web views idle for longer than `suspendAfterMinutes`. Never the active one,
    /// and never one with an open popup (an OAuth flow may be in progress).
    private func suspendIdleWebViews() {
        let now = Date()
        if let active = activeProviderID { lastActive[active] = now }
        guard suspendAfterMinutes > 0 else { return }
        let limit = TimeInterval(suspendAfterMinutes * 60)
        let withPopups = Set(popupViews.compactMap { providerForWebView[$0]?.id })
        for id in Array(webViews.keys) where id != activeProviderID && !withPopups.contains(id) {
            guard let wv = webViews[id] else { continue }
            // Never unload a view that is mid-load / mid-response, or using the camera or microphone.
            if wv.isLoading || wv.cameraCaptureState != .none || wv.microphoneCaptureState != .none {
                lastActive[id] = now
                continue
            }
            if now.timeIntervalSince(lastActive[id] ?? now) > limit { evictWebView(id) }
        }
    }

    /// Recreates the active web view after a teardown and tells the container to pick it up.
    private func restoreActiveWebView() {
        if let active = activeProviderID { _ = webView(for: active) }
        observeActive()
        webViewRevision += 1
    }

    /// Navigates the (cached) web view of a provider to its start URL, if it has one loaded.
    func navigateToStartURL(of id: UUID) {
        guard let wv = webViews[id], let p = store.providers.first(where: { $0.id == id }) else { return }
        wv.load(URLRequest(url: p.startURL))
    }

    // MARK: - Data removal

    private static func removeIsolatedStore(profileID: UUID) async -> Error? {
        var lastError: Error?
        for _ in 0..<6 {
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: profileID)
                return nil
            } catch {
                lastError = error
                try? await Task.sleep(for: .milliseconds(400))   // let the torn-down web views deallocate
            }
        }
        return lastError
    }

    /// Clears cookies / site data for a provider ("Log Out").
    /// Isolated profile: every web view (and popup) using the store is dropped first, because
    /// `WKWebsiteDataStore.remove(forIdentifier:)` fails while one still exists; the active view is recreated
    /// afterwards. The profile is marked "torn down" meanwhile so nothing recreates the store mid-removal.
    /// Shared store: only records whose display name matches the provider's hosts are removed.
    func clearData(for provider: AIProvider) async -> (ok: Bool, message: String) {
        if provider.isolatedProfile {
            let error = await tearDownProfile(provider.profileID)
            if let error { return (false, "Couldn't clear data: \(error.localizedDescription)") }
            return (true, "Signed out. All data for this profile was removed.")
        }
        let ds = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let hosts = HostPolicy.allowedHosts(for: provider)
        let records = await ds.dataRecords(ofTypes: types).filter { record in
            hosts.contains { HostPolicy.host($0, matches: record.displayName) }
        }
        guard !records.isEmpty else { return (true, "Nothing stored for this provider in the shared store.") }
        await ds.removeData(ofTypes: types, for: records)
        webViews[provider.id]?.reload()
        let names = records.map(\.displayName).sorted().joined(separator: ", ")
        return (true, "Removed shared-store data for: \(names)")
    }

    /// Evicts every view on an isolated profile, deletes its store (with retries) and rebuilds the active view.
    private func tearDownProfile(_ profileID: UUID) async -> Error? {
        beginTeardown(profileID)
        // Match on the web view's actual data store, not the provider's current settings: after an edit that
        // switched a provider to the shared store, its still-cached view is on the old isolated store.
        let affected = webViews.filter { id, wv in
            if wv.configuration.websiteDataStore.identifier == profileID { return true }
            guard let p = providerFor(id) else { return false }
            return p.isolatedProfile && p.profileID == profileID
        }.map(\.key)
        for id in affected { evictWebView(id) }
        closePopups { $0.isolatedProfile && $0.profileID == profileID }
        for key in Array(popupViews) {
            if let wv = popups[key]?.contentView as? WKWebView,
               wv.configuration.websiteDataStore.identifier == profileID { closePopup(key) }
        }
        ProfileDataStoreFactory.shared.dropStore(profileID: profileID)
        webViewRevision += 1   // show the placeholder while the store is being removed
        let error = await Self.removeIsolatedStore(profileID: profileID)
        endTeardown(profileID)
        restoreActiveWebView()
        return error
    }

    private func beginTeardown(_ profileID: UUID) { teardownCounts[profileID, default: 0] += 1 }

    private func endTeardown(_ profileID: UUID) {
        let n = teardownCounts[profileID, default: 0] - 1
        teardownCounts[profileID] = n > 0 ? n : nil
    }

    /// The provider a cached web view belongs to (store entry, or its snapshot if already removed from the store).
    private func providerFor(_ id: UUID) -> AIProvider? {
        if let p = store.providers.first(where: { $0.id == id }) { return p }
        return webViews[id].flatMap { providerForWebView[ObjectIdentifier($0)] }
    }

    /// Deletes the on-disk store of an isolated profile that no provider uses any more (e.g. after an edit
    /// switched the provider to the shared store).
    func removeProfileIfUnused(_ profileID: UUID) async {
        guard !store.providers.contains(where: { $0.isolatedProfile && $0.profileID == profileID }) else { return }
        _ = await tearDownProfile(profileID)
    }

    /// Removes a provider and (for isolated profiles) its on-disk data store.
    func removeProvider(_ provider: AIProvider) async {
        let unusedAfter = provider.isolatedProfile
            && !store.providers.contains { $0.id != provider.id && $0.isolatedProfile && $0.profileID == provider.profileID }
        if provider.isolatedProfile { beginTeardown(provider.profileID) }
        evictWebView(provider.id)
        if provider.isolatedProfile { ProfileDataStoreFactory.shared.dropStore(profileID: provider.profileID) }
        store.remove(id: provider.id)
        if unusedAfter { _ = await Self.removeIsolatedStore(profileID: provider.profileID) }
        if provider.isolatedProfile { endTeardown(provider.profileID) }
        restoreActiveWebView()
    }

    /// Wipes every web view, every profile data store and the default store.
    func clearAllData() async -> (ok: Bool, message: String) {
        isTearingDownAll = true
        defer { isTearingDownAll = false }
        for id in Array(webViews.keys) { evictWebView(id) }
        closePopups { _ in true }
        ProfileDataStoreFactory.shared.dropAll()
        webViewRevision += 1
        var failures = 0
        let ids = await WKWebsiteDataStore.allDataStoreIdentifiers
        for id in ids where await Self.removeIsolatedStore(profileID: id) != nil { failures += 1 }
        let ds = WKWebsiteDataStore.default()
        await ds.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        isTearingDownAll = false
        restoreActiveWebView()
        if failures > 0 { return (false, "Cleared the default store, but \(failures) of \(ids.count) profile stores couldn't be removed.") }
        return (true, "Cleared the default store and \(ids.count) profile store(s).")
    }
}
