# Project Specification: Native macOS Floating AI Overlay ("Floatie")

## 1. Executive Summary & Product Vision
Build a 100% native macOS utility application in **Swift, SwiftUI, AppKit, and WebKit** that modernizes and expands the concept of `macos-gemini-overlay` into a fast, multi-provider floating AI browser window. 

Instead of forcing users to switch browser tabs or desktop Spaces to access web-based AI assistants, pressing a global keyboard shortcut summons a sleek, floating, resizable glass overlay directly over any active application or fullscreen Space. Users can switch effortlessly between **Google Gemini, Claude, ChatGPT, Perplexity, DeepSeek, or any custom AI web URL**, with isolated persistent sessions, a Spotlight-style quick prompt bar, and zero local CLI/coding workflow overhead.

### Core Design & Technical Mandates
* **100% Native macOS Stack:** Built with Swift 6, SwiftUI, AppKit (`NSPanel`, `NSWindow`, `NSScreen`), and WebKit (`WKWebView`, `WKWebsiteDataStore`). Zero Electron, Python, or PyObjC runtime dependencies.
* **True Floating Overlay Physics:** Subclasses `NSPanel` so the overlay floats above standard windows and fullscreen apps (`canJoinAllSpaces`, `fullScreenAuxiliary`), automatically focuses the web input field on summon, and dismisses cleanly via hotkey or `Escape`.
* **Multi-Provider Isolated Web Profiles:** Each configured AI provider or custom URL runs with its own persistent `WKWebsiteDataStore` (on macOS 14+ via `WKWebsiteDataStore(forIdentifier:)`), preserving cookies, Google/Apple SSO logins, dark mode preferences, and multi-account sessions independently.
* **Lightweight Menu Bar Resident:** Runs cleanly in the macOS menu bar (`LSUIElement = true`) with optional Dock icon toggle, consuming minimal memory when dismissed while keeping active web sessions warm in the background.

---

## 2. System Architecture & Directory Structure

Organize the Xcode / Swift Package Manager project into clean, decoupled modules:

```text
Floatie/
├── App/
│   ├── FloatieApp.swift          # App lifecycle, LSUIElement=true, Settings scene
│   ├── AppDelegate.swift               # Menu bar NSStatusItem, global hotkeys, window lifecycle
│   └── DependencyContainer.swift       # Shared @Observable stores & service coordinators
├── Core/
│   ├── Windowing/
│   │   ├── OverlayPanelController.swift # NSPanel lifecycle, multi-monitor positioning, persistence
│   │   ├── FloatingOverlayPanel.swift   # Custom NSPanel subclass (fullscreen overlay & key focus)
│   │   └── WindowFrameStore.swift       # Per-display / global frame & size persistence
│   ├── WebEngine/
│   │   ├── ProviderWebManager.swift     # Lifecycle & caching of WKWebView instances per provider
│   │   ├── ProfileDataStoreFactory.swift# Isolated WKWebsiteDataStore(forIdentifier:) management
│   │   ├── WebViewRepresentable.swift   # SwiftUI NSViewRepresentable with file upload & media permissions
│   │   ├── ChatGPTPerformanceScript.swift # Keeps long ChatGPT conversations responsive
│   │   └── WebPromptInjector.swift      # JS bridge for Spotlight quick-prompt injection & auto-focus
│   ├── Shortcuts/
│   │   └── ShortcutManager.swift        # Global & local hotkeys (sindresorhus/KeyboardShortcuts)
│   └── Persistence/
│       └── ProviderStore.swift          # JSON / @AppStorage persistence for providers, order & settings
├── Models/
│   ├── AIProvider.swift                 # Provider schema (id, name, URL, icon, profileUUID, shortcut)
│   └── PresetProviders.swift            # Built-in presets (Gemini, Claude, ChatGPT, Perplexity, etc.)
└── UI/
    ├── OverlayRootView.swift            # Top tab/switcher bar, Quick Prompt bar, WebView host, status footer
    ├── ProviderSwitcherBar.swift        # Compact provider pills, reload/back/forward, pin-on-top toggle
    ├── QuickPromptBar.swift             # Optional Spotlight-style input bar that injects into active web chat
    ├── AddProviderSheet.swift           # UI to add custom AI sites, custom URLs, or duplicate accounts
    └── Settings/
        └── SettingsView.swift           # Multi-tab Settings (General, Providers, Shortcuts, Appearance)
```

---

## 3. Core Feature Specifications

### 3.1 Floating Overlay Window Physics (`FloatingOverlayPanel`)
* **Window Subclass & Style:**
  * Subclass `NSPanel` configured with `styleMask: [.titled, .closable, .resizable, .fullSizeContentView]` (with `titlebarAppearsTransparent = true` and `titleVisibility = .hidden`) so users get native macOS window resizing, smooth rounded corners (`16pt` continuous radius), and subtle drop shadows without a bulky browser chrome.
* **Floating & Fullscreen Space Behavior:**
  * Set `level = .floating` (or `.statusBar + 1` when "Float Above Fullscreen Apps" is enabled) so the window appears directly over fullscreen browsers, IDEs, or video players without triggering a macOS Space switch.
  * Set `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .moveToActiveSpace]`.
  * Set `isReleasedWhenClosed = false` so closing/dismissing simply hides the panel (`orderOut(nil)`), keeping active web sessions and ongoing AI responses alive in the background.
* **Summon & Dismiss Ergonomics:**
  * **Global Summon/Dismiss Hotkey:** Default `Option + Space` (customizable). Pressing when hidden summons the panel centered on the active mouse screen (or at its last saved coordinates) and immediately focuses the active AI chat input. Pressing again while active hides the panel and restores focus to the previous app.
  * **Auto-Hide on Focus Loss (Optional Toggle):** Configurable behavior to either stay pinned open when clicking into another window ("Pin Mode") or auto-dismiss when clicking outside the overlay.
  * **Draggable & Resizable with Persistence:** Drag via the top header bar; resize from any edge/corner. Save exact `NSRect` frame coordinates per display resolution so the window always reappears at the user's preferred size and corner/center position.

### 3.2 Multi-Provider Web Engine & Isolated Sessions
* **Built-In Provider Presets:**
  * **Google Gemini** (`https://gemini.google.com/app`)
  * **Claude** (`https://claude.ai/new`)
  * **ChatGPT** (`https://chatgpt.com`)
  * **Perplexity** (`https://www.perplexity.ai`)
  * **Microsoft Copilot** (`https://copilot.microsoft.com`)
  * **DeepSeek** (`https://chat.deepseek.com`)
* **Custom AI Sites & Multi-Account Profiles:**
  * Users can add **any arbitrary URL** (e.g., local Open WebUI `http://localhost:3000`, Poe, Grok, NotebookLM, or internal company AI portals) with a custom name, SF Symbol / favicon, and dedicated profile ID.
  * Users can create **multiple instances of the same provider** (e.g., *"Gemini — Personal"* and *"Gemini — Work"*), each backed by a unique `UUID` passed to `WKWebsiteDataStore(forIdentifier:)` (macOS 14+) so logins and cookies never collide.
* **Full Modern Web Capabilities (`WKWebViewConfiguration`):**
  * **Desktop Safari User-Agent:** Configure a clean modern macOS Safari `applicationNameForUserAgent` string so Google OAuth ("Sign in with Google"), Cloudflare Turnstile checks, and modern web apps load smoothly without "unsupported browser" warnings.
  * **File Uploads & Drag-and-Drop:** Implement `WKUIDelegate` (`webView(_:runOpenPanelWith:initiatedByFrame:completionHandler:)`) so clicking attachment buttons in Gemini/Claude/ChatGPT opens a native macOS `NSOpenPanel`, and dragging images/PDFs from Finder directly onto the web view works natively.
  * **Microphone & Camera Permissions:** Handle `WKUIDelegate` media capture permission requests so Gemini Live / ChatGPT Voice Mode can access the microphone seamlessly.
  * **External Link Handling:** Intercept `target="_blank"` or external non-provider domain clicks (`decidePolicyFor navigationAction`) to open external citations/links in the user's default system browser (`NSWorkspace.shared.open(url)`) while keeping OAuth login popups inside a clean sheet/popup window.
  * **Keep-Alive vs. Memory Saver:** Option to keep all initialized provider `WKWebView`s warm in memory for instant `0ms` tab switching, or unload inactive tabs after a configurable idle timeout.
  * **Long ChatGPT Conversations:** On `chatgpt.com` only, inject a user script (`ChatGPTPerformanceScript`) that hides the contents of messages, and of blocks inside long messages, far outside the viewport (`display: none` on their children, measured height and margins preserved) and restores them before they scroll into view, because WebKit otherwise restyles nearly the whole page while typing and recomputes layer overlap on every scroll step. Never hide the end of the conversation, or anything with focus or selected text. Find the conversation by its layout rather than ChatGPT's class names or test IDs, ignore conversations the page keeps hidden, and leave the page working normally if nothing is found.

### 3.3 Spotlight-Style Quick Prompt Bar (Optional Overlay Mode)
* **Unified Input Bar:** A toggleable compact input bar at the top or bottom of the overlay (or summonable via a separate "Quick Ask" shortcut) where the user can type a prompt immediately—even while the webpage is still warming up—and press `Return` to inject and submit it directly into the active provider's chat box via lightweight, site-specific DOM injection scripts (`WebPromptInjector`).
* **Clipboard / Quick Attach Action:** One-click **"Paste Clipboard"** or **"Capture Screen Region"** (`screencapture -i -c`) button in the header bar that copies a screenshot to the pasteboard and triggers `Cmd+V` into the active AI chat input so users can ask questions about anything on their screen in two clicks.

### 3.4 Compact Browser Chrome & Controls (`ProviderSwitcherBar`)
Keep the top bar minimal (`38pt` height) with translucent vibrancy (`NSVisualEffectView` `.hudWindow` / `.headerView`):
* **Provider Switcher Pills:** Horizontal scrollable/compact tabs with favicons and keyboard shortcut badges (`Cmd+1` through `Cmd+9`).
* **Navigation & Utility Controls:**
  * Back / Forward / Reload (`Cmd+R`) buttons
  * **"New Chat"** button (`Cmd+N` — navigates directly to the provider's fresh chat route)
  * **Zoom Controls** (`Cmd+` / `Cmd-` / `Cmd+0` via `wkWebView.pageZoom`)
  * **Pin Window (`Always on Top`)** toggle button
  * **Open in Default Browser** button (hands off the current conversation URL to Safari/Chrome)
  * **Settings Gear** button

---

## 4. Comprehensive Settings & Customization

Build a native SwiftUI `Settings` window (`Settings { SettingsView() }`) organized into 4 focused tabs:

1. **General & Window Behavior:**
   * Launch at Login (`SMAppService.mainApp`)
   * Show/Hide Menu Bar icon and Show/Hide Dock icon toggles
   * Window positioning mode: *Remember Last Position & Size* vs. *Center on Active Screen*
   * Dismissal behavior: *Hide on Escape / Hotkey only (Sticky)* vs. *Auto-hide when clicking outside*
   * Opacity slider (`85% – 100%`) and Dark/Light appearance override
2. **AI Providers & Profiles:**
   * Reorderable list (`List` with `.onMove`) of configured AI providers
   * Add Custom Provider / Duplicate Account modal (Name, Start URL, Custom Icon/Emoji, Isolated vs. Shared Cookie Store)
   * Per-provider **"Clear Cookies / Log Out"** and **"Reset Default URL"** buttons
3. **Keyboard Shortcuts:**
   * Native `KeyboardShortcuts.Recorder` controls for:
     * Toggle Floating Overlay (`Option + Space` default)
     * Summon & Capture Screen Selection (`Option + Shift + Space`)
     * Switch to Provider 1–9 (`Cmd + 1` ... `Cmd + 9` inside overlay, plus optional global direct-summon hotkeys per provider)
     * Start New Chat in Active Provider (`Cmd + N`)
     * Toggle Pin / Auto-Dismiss Mode (`Cmd + P`)
4. **Advanced & Privacy:**
   * Custom User-Agent string override (if needed for strict SSO portals)
   * Background tab suspension timer (Never / 15 min / 30 min)
   * Clear All Web Caches & Data button

---

## 5. Phased Execution Roadmap for Claude Code / Antigravity

Execute this build incrementally, verifying compilation (`xcodebuild` / `swift build`) and runtime window/WebView behavior at each milestone:

* **Phase 1 — Floating `NSPanel` Shell & Global Hotkey:**
  Set up the macOS Xcode project (`LSUIElement = YES`), `FloatingOverlayPanel` (`canJoinAllSpaces`, `fullScreenAuxiliary`, translucent header, native resizing), `WindowFrameStore` position persistence, and `KeyboardShortcuts` (`Option + Space`) summon/dismiss toggling.
* **Phase 2 — Multi-Provider `WKWebView` Engine & Isolated Profiles:**
  Implement `AIProvider` models, `PresetProviders` (Gemini, Claude, ChatGPT, Perplexity, etc.), `ProfileDataStoreFactory` using `WKWebsiteDataStore(forIdentifier:)`, `ProviderWebManager` tab switching, desktop User-Agent configuration, and external link routing.
* **Phase 3 — Native Web Capabilities & Compact Header UI:**
  Build `ProviderSwitcherBar` (tabs, `Cmd+1..9` switching, reload, New Chat, page zoom, Pin toggle), `WKUIDelegate` file upload `NSOpenPanel` support, drag-and-drop file attachment handling, and microphone permissions for Voice Mode.
* **Phase 4 — Quick Prompt Injection & Screen Capture Action:**
  Add `QuickPromptBar` with JS prompt injection + auto-focus on window activation, plus the one-click screen-region capture (`screencapture -i -c`) paste helper.
* **Phase 5 — Full 4-Tab Settings Window & Custom Provider Manager:**
  Build `SettingsView` with provider reordering, custom URL / multi-account creation (`AddProviderSheet`), per-profile cookie clearing, Launch at Login (`SMAppService`), and custom shortcut recorders.

---

## 6. How to Use This Specification
1. **In Claude Code:** Create a new directory (`mkdir Floatie && cd Floatie`), save this file as `SPEC.md`, run `claude`, and prompt:
   > *"Read SPEC.md thoroughly. Initialize the native macOS Swift/SwiftUI/AppKit Xcode project structure and implement Phase 1 first, verifying that the floating NSPanel appears over fullscreen Spaces via Option+Space and persists its frame across toggles."*

