import AppKit
import WebKit

enum PromptInjectionResult: Sendable, Equatable {
    case success
    /// Machine-readable reason, e.g. "no-composer", "insert-failed", "js-error".
    case failure(String)
}

/// Injects a prompt into a provider's chat composer, and focuses the composer, via `callAsyncJavaScript`.
///
/// Safety: the prompt is passed as a call ARGUMENT (never interpolated into the script source), so no
/// escaping bugs or script injection are possible. Everything runs in the `.page` content world so page
/// frameworks (React / ProseMirror / Quill) see the same DOM events a user would produce.
@MainActor
enum WebPromptInjector {
    // MARK: Selector sets (ordered candidates; chat UIs change often, so keep these data-driven)

    struct SelectorSet: Sendable {
        let composers: [String]
        let sendButtons: [String]
    }

    /// Generic send-button candidates. Only ever searched inside the composer's own form / nearby container
    /// (never document-wide), so a stray submit button elsewhere on the page can't be clicked.
    private static let genericSend = [
        "button[type=\"submit\"]",
        "button[data-testid*=\"send\" i]",
        "button[aria-label*=\"Send\" i]",
        "button[aria-label*=\"Submit\" i]"
    ]

    static func selectors(for provider: AIProvider?) -> SelectorSet {
        let host = provider?.startURL.host?.lowercased() ?? ""
        func has(_ s: String) -> Bool { host == s || host.hasSuffix("." + s) }
        let set: SelectorSet
        if has("chatgpt.com") || has("openai.com") {
            set = SelectorSet(
                composers: ["#prompt-textarea", "div.ProseMirror[contenteditable=\"true\"]", "textarea"],
                sendButtons: ["button[data-testid=\"send-button\"]", "#composer-submit-button"])
        } else if has("claude.ai") {
            set = SelectorSet(
                composers: ["div.ProseMirror[contenteditable=\"true\"]", "[data-testid=\"chat-input\"]"],
                sendButtons: ["button[aria-label=\"Send message\"]", "button[aria-label*=\"Send\"]"])
        } else if has("gemini.google.com") {
            set = SelectorSet(
                composers: ["rich-textarea .ql-editor", "div.ql-editor[contenteditable=\"true\"]"],
                sendButtons: ["button.send-button", "button[aria-label*=\"Send\"]"])
        } else if has("perplexity.ai") {
            set = SelectorSet(
                composers: ["#ask-input", "textarea", "[contenteditable=\"true\"]"],
                sendButtons: ["button[aria-label=\"Submit\"]", "button[aria-label*=\"Submit\"]"])
        } else if has("copilot.microsoft.com") {
            set = SelectorSet(
                composers: ["textarea#userInput", "textarea"],
                sendButtons: ["button[aria-label*=\"Submit\"]", "button[aria-label*=\"Send\"]"])
        } else if has("deepseek.com") {
            set = SelectorSet(composers: ["textarea#chat-input", "textarea"], sendButtons: [])
        } else {
            set = SelectorSet(composers: [], sendButtons: [])   // custom provider: guarded generic matching (see commonJS)
        }
        return set
    }

    /// Whole-operation budget for `inject` (page load wait + composer polling + retries).
    private static let totalBudgetSeconds: Double = 25

    // MARK: Public API

    /// Types `text` into the active composer and submits it. Waits for the page to finish loading and polls
    /// (inside the page) for the composer to appear. The whole call is capped at ~25 s across retries.
    static func inject(_ text: String, into webView: WKWebView, provider: AIProvider?, submit: Bool = true) async -> PromptInjectionResult {
        let sel = selectors(for: provider)
        let args: [String: Any] = [
            "text": text,
            "composers": sel.composers,
            "sends": sel.sendButtons,
            "genericSends": genericSend,
            "genericMode": sel.composers.isEmpty,
            "timeout": 15000,
            "submit": submit
        ]
        let start = Date()
        let overall = start.addingTimeInterval(totalBudgetSeconds)
        // Phase 1 (find composer, insert, verify) is idempotent (it replaces the composer content), so it may be
        // retried on JS exceptions. It leaves the last few seconds of the budget for phase 2.
        let phase1Deadline = start.addingTimeInterval(totalBudgetSeconds - 6)
        switch await run(commonJS + insertJS, args: args, in: webView, provider: provider, deadline: phase1Deadline) {
        case .blocked(let message): return .failure(message)
        case .failed: return .failure("js-error")
        case .reply(let reply):
            guard reply.hasPrefix("ok") else { return .failure(reply.replacingOccurrences(of: "error:", with: "")) }
        }
        guard submit else { return .success }
        // Phase 2 (click send / Enter fallback) runs exactly once: a retry could send the prompt twice.
        var submitArgs = args
        submitArgs["timeout"] = 3000
        switch await run(commonJS + submitJS, args: submitArgs, in: webView, provider: provider, deadline: overall, maxAttempts: 1) {
        case .blocked(let message): return .failure(message)
        case .failed: return .failure("submit-unknown")
        case .reply(let reply):
            return reply.hasPrefix("ok") ? .success : .failure(reply.replacingOccurrences(of: "error:", with: ""))
        }
    }

    /// Focuses the composer and puts the caret at the end. Returns false when no composer was found.
    @discardableResult
    static func focusComposer(in webView: WKWebView, provider: AIProvider?, timeoutMS: Int = 4000) async -> Bool {
        let sel = selectors(for: provider)
        let args: [String: Any] = [
            "composers": sel.composers,
            "sends": [String](),
            "genericSends": [String](),
            "genericMode": sel.composers.isEmpty,
            "timeout": timeoutMS,
            "submit": false
        ]
        let deadline = Date().addingTimeInterval(Double(timeoutMS) / 1000 + 8)
        guard case .reply(let reply) = await run(commonJS + focusJS, args: args, in: webView, provider: provider, deadline: deadline) else { return false }
        return reply.hasPrefix("ok")
    }

    // MARK: Sign-in / host gate

    private static let authHosts = ["auth.openai.com", "auth0.openai.com"]
    private static let authPathPrefixes = ["/login", "/auth", "/signin", "/sign-in", "/log-in"]

    /// Returns a user-facing message when the web view is not on a signed-in page of the provider (wrong host,
    /// a known auth host / path, or an identity provider). Nothing is injected or focused in that case.
    static func authBlockMessage(for webView: WKWebView, provider: AIProvider?) -> String? {
        guard let provider else { return nil }
        let message = "Sign in to \(provider.name) first"
        guard let url = webView.url, let host = url.host else { return message }
        guard HostPolicy.host(host, inAny: HostPolicy.allowedHosts(for: provider)) else { return message }
        if HostPolicy.host(host, inAny: authHosts) || HostPolicy.isIdP(url) { return message }
        let path = url.path.lowercased()
        if authPathPrefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return message }
        return nil
    }

    // MARK: Plumbing

    private enum RunOutcome {
        case reply(String)
        case blocked(String)
        case failed
    }

    /// Runs the script, waiting for any in-flight load first (the prompt is effectively queued while the page
    /// warms up) and retrying if a navigation destroyed the JS context mid-run. Never exceeds `deadline`.
    private static func run(_ body: String, args: [String: Any], in webView: WKWebView, provider: AIProvider?, deadline: Date, maxAttempts: Int = 3) async -> RunOutcome {
        for attempt in 0..<maxAttempts {
            let remaining = deadline.timeIntervalSinceNow
            if remaining < 1 { break }
            await waitForLoad(webView, maxSeconds: min(20, remaining))
            if let message = authBlockMessage(for: webView, provider: provider) { return .blocked(message) }
            // Leave room after composer polling for the insert / send / verify steps (~3 s).
            let pollMS = Int((deadline.timeIntervalSinceNow - 3) * 1000)
            guard pollMS > 500 else { break }
            var a = args
            a["timeout"] = min((args["timeout"] as? Int) ?? 15000, pollMS)
            do {
                let value = try await webView.callAsyncJavaScript(body, arguments: a, in: nil, contentWorld: .page)
                if let s = value as? String { return .reply(s) }
                return .failed
            } catch {
                if attempt == maxAttempts - 1 { NSLog("AetherOverlay: prompt script failed: \(error)") }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        return .failed
    }

    private static func waitForLoad(_ webView: WKWebView, maxSeconds: Double) async {
        var waited = 0.0
        while webView.isLoading && waited < maxSeconds {
            try? await Task.sleep(for: .milliseconds(200))
            waited += 0.2
        }
    }

    // MARK: JavaScript (function bodies for callAsyncJavaScript; arguments arrive as variables)

    private static let commonJS = #"""
    const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
    const isVisible = (el) => {
      const r = el.getBoundingClientRect();
      if (r.width < 4 || r.height < 4) return false;
      const s = getComputedStyle(el);
      return s.visibility !== 'hidden' && s.display !== 'none' && s.opacity !== '0';
    };
    const isUsable = (el) => isVisible(el) && !el.disabled && !el.readOnly &&
      el.getAttribute('aria-disabled') !== 'true' && el.getAttribute('aria-hidden') !== 'true';
    const bySelectors = (sels, root) => {
      for (const sel of sels) {
        let list;
        try { list = (root || document).querySelectorAll(sel); } catch (e) { continue; }
        for (const el of list) { if (isUsable(el)) return el; }
      }
      return null;
    };
    // Generic matching is for custom providers only (composers is empty). It is deliberately narrow: never an
    // <input>, and refused entirely on pages that look like a sign-in form.
    const generic = () => {
      if (document.querySelector('input[type="password"], [autocomplete="username"], [autocomplete="email"]')) return null;
      const els = Array.from(document.querySelectorAll(
        'textarea, [contenteditable="true"], [role="textbox"]'
      )).filter((el) => !(el instanceof HTMLInputElement) && isUsable(el));
      let best = null, bestScore = -1;
      const vh = window.innerHeight || 1;
      for (const el of els) {
        const r = el.getBoundingClientRect();
        const score = r.width * r.height * Math.max(0.1, Math.min(1, r.bottom / vh));
        if (score > bestScore) { best = el; bestScore = score; }
      }
      return best;
    };
    const findComposer = () => genericMode ? generic() : bySelectors(composers);
    const waitComposer = async () => {
      const start = Date.now();
      for (;;) {
        const el = findComposer();
        if (el) return el;
        if (Date.now() - start > timeout) return null;
        await sleep(250);
      }
    };
    const isField = (el) => el instanceof HTMLTextAreaElement || el instanceof HTMLInputElement;
    const caretToEnd = (el) => {
      if (isField(el)) { try { el.setSelectionRange(el.value.length, el.value.length); } catch (e) {} return; }
      const s = window.getSelection();
      const r = document.createRange();
      r.selectNodeContents(el);
      r.collapse(false);
      s.removeAllRanges();
      s.addRange(r);
    };
    """#

    private static let focusJS = #"""
    const el = await waitComposer();
    if (!el) return 'error:no-composer';
    el.focus();
    caretToEnd(el);
    return 'ok';
    """#

    private static let insertJS = #"""
    const el = await waitComposer();
    if (!el) return 'error:no-composer';
    el.focus();
    const norm = (v) => String(v || '').replace(/\s+/g, ' ').trim();
    const readText = () => isField(el) ? el.value : (el.innerText || el.textContent || '');
    const want = norm(text);
    const nl = (v) => String(v).replace(/\r\n?/g, '\n');

    if (isField(el)) {
      const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
      const setValue = () => {
        setter.call(el, text);
        el.dispatchEvent(new Event('input', { bubbles: true }));
        el.dispatchEvent(new Event('change', { bubbles: true }));
        caretToEnd(el);
      };
      setValue();
      await sleep(60);
      if (nl(el.value) !== nl(text)) { setValue(); await sleep(60); }
      if (nl(el.value) !== nl(text)) return 'error:insert-failed';
    } else {
      const sel = window.getSelection();
      // Always replace the whole composer content so a stale draft can never be sent along with the prompt.
      const selectAll = () => {
        el.focus();
        const range = document.createRange();
        range.selectNodeContents(el);
        sel.removeAllRanges();
        sel.addRange(range);
      };
      const has = () => norm(readText()).includes(want);
      selectAll();
      if (text.indexOf('\n') !== -1) {
        // Multi-line: a synthetic paste keeps line breaks as paragraphs in ProseMirror / Quill.
        try {
          const dt = new DataTransfer();
          dt.setData('text/plain', text);
          el.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));
        } catch (e) {}
      } else {
        document.execCommand('insertText', false, text);
      }
      await sleep(80);
      if (!has()) {
        selectAll();
        document.execCommand('insertText', false, text);
        await sleep(80);
      }
      if (!has()) return 'error:insert-failed';
    }
    return 'ok';
    """#

    /// Phase 2: re-find the composer, click send (or fall back to Enter) and verify. Never retried.
    private static let submitJS = #"""
    const el = await waitComposer();
    if (!el) return 'error:no-composer';
    const norm = (v) => String(v || '').replace(/\s+/g, ' ').trim();
    const readText = () => isField(el) ? el.value : (el.innerText || el.textContent || '');
    const want = norm(text);
    // Wait (up to ~1.5 s) for the send button to exist and become enabled (isUsable excludes disabled).
    // Known providers: the composer's form first, then their own site-specific selectors document-wide.
    // Custom providers (generic mode): only inside the composer's form / nearby containers, never document-wide.
    const findSend = () => {
      const form = el.closest('form');
      if (!genericMode) {
        return (form ? bySelectors(sends.concat(genericSends), form) : null) || bySelectors(sends);
      }
      const scopes = [];
      if (form) scopes.push(form);
      let p = el.parentElement;
      for (let i = 0; i < 5 && p && p !== document.body && p !== document.documentElement; i++) {
        scopes.push(p);
        p = p.parentElement;
      }
      for (const scope of scopes) {
        const b = bySelectors(genericSends, scope);
        if (b) return b;
      }
      return null;
    };
    await sleep(120);
    let btn = null;
    const t0 = Date.now();
    while (Date.now() - t0 < 1500) {
      btn = findSend();
      if (btn) break;
      await sleep(100);
    }
    if (btn) { btn.click(); return 'ok'; }

    el.focus();
    for (const type of ['keydown', 'keypress', 'keyup']) {
      el.dispatchEvent(new KeyboardEvent(type, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }));
    }
    // Only report success when the composer was actually cleared (i.e. the page took the Enter as "send").
    const tc = Date.now();
    while (Date.now() - tc < 1500) {
      await sleep(100);
      const left = norm(readText());
      if (left === '' || !left.includes(want)) return 'ok:enter';
    }
    return 'error:submit-unknown';
    """#
}
