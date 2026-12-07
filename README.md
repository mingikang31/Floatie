# AetherOverlay

## What it is

A floating macOS overlay that keeps your AI chat sites (Gemini, Claude, ChatGPT, Perplexity, Copilot, DeepSeek, plus custom providers) one hotkey away. Each provider runs in its own `WKWebView` with an optional isolated cookie store, so you can stay signed in to several accounts at once. A quick prompt bar and one-click screen capture send text and images straight into the page's chat box. See `project-description.md` for the full spec.

## Requirements

- macOS 14 or later
- Xcode with Swift 6 (Swift Package Manager)

## Build & run

```sh
scripts/bundle.sh                 # release build (default), ad-hoc signed app bundle in build/
CONFIG=debug scripts/bundle.sh    # debug build
open build/AetherOverlay.app
```

## Default shortcuts

| Shortcut | Action |
| --- | --- |
| ⌥Space | Toggle the overlay (global) |
| ⌥⇧Space | Summon and capture a screen region into the composer (global) |
| Quick Ask | Show overlay with the prompt bar focused (global, unset by default) |
| ⌘1 – ⌘9 | Switch provider (follows Providers order, skipping hidden ones) |
| ⌘N | New chat (overlay only, rebindable) |
| ⌘P | Pin / unpin (overlay only, rebindable) |
| ⌘L | Show / focus the prompt bar |
| ⌘R | Reload |
| ⌘[  ⌘] | Back / Forward |
| ⌘=  ⌘−  ⌘0 | Zoom in / out / actual size |
| ⌘W | Hide the overlay (closes a popup window) |
| ⌘, | Settings |
| Esc | Page menus first, then prompt bar clear, page, dismiss |

## Hiding providers

In Settings → Providers, the eye button (or right-click → Hide / Show) hides a provider you don't use. A hidden provider disappears from the switcher bar, ⌘1–9 and its global hotkey, and its web view is unloaded, but its logins, data and saved hotkey are kept, so showing it again restores everything. If every provider is hidden, the overlay shows a prompt to open Settings.

Global hotkeys fire on key-down, so the overlay reacts as soon as you press the chord. While the app is active, the standard app menu keys also work: ⌘Q quits AetherOverlay and ⌘H hides it.

## Permissions

- **Microphone / Camera**: requested when a provider page (for example voice input) asks for them.
- **Screen Recording**: requested the first time you use screen capture.

The app is signed ad hoc, so every rebuild looks like a new app to macOS and these prompts may appear again.

## Known limitation: Google sign-in

Google deliberately blocks sign-in from embedded browsers (`WKWebView`). This is an intentional security policy, not a user-agent problem: the app already sends the same user agent as Safari. If a provider shows "This browser or app may not be secure":

- Click **Try again** on that page. Some users report it is a soft block that sometimes lets you through.
- Clear that provider's cookies (Settings → Providers → Clear Cookies) and retry.
- For Claude and ChatGPT, sign in with email instead of "Continue with Google".

Gemini only offers Google sign-in, so it is the provider most likely to stay affected. The app does not try to disguise itself to get around Google's check.

## Known deviations from the spec

- `.moveToActiveSpace` is omitted from the panel's collection behavior: combined with `.canJoinAllSpaces` it throws an AppKit exception.
- The app uses an AppKit entry point (`AetherOverlayMain`) with its own main menu instead of the SwiftUI `App` lifecycle with a `Settings { }` scene. For an `LSUIElement` app SwiftUI opened or restored that scene's window at launch, before the app was set up, which left an empty "Starting…" window. A single custom Settings window controller serves every entry point.
- SwiftPM is used instead of an `.xcodeproj`.
- Secondary header controls (reload, zoom, paste, open in browser) live in an overflow menu.
- Main-frame redirects are unrestricted, so SSO flows work.

## Manual test checklist

1. ⌥Space over a fullscreen app: no Space switch, composer focused, toggling again returns focus to the previous app.
2. Per-display frame persistence, and Remember vs Center mode.
3. Auto-hide mode: hides on outside click, stays for Settings, popups and the file picker.
4. OAuth sign-in (Google/Apple/Microsoft) via popups; login persists after relaunch.
5. Quick Prompt injection on each provider, sent exactly once; signed-out gate message.
6. ⌥⇧Space capture pastes into the composer; Screen Recording prompt.
7. AZERTY ⌘1–9.
8. Rebound ⌘N/⌘P are not intercepted system-wide.
9. Providers tab: reorder (⌘1–9 follow), custom localhost, duplicate account with two simultaneous logins, delete.
10. Clear Cookies (isolated and shared) and Clear All Data.
11. Suspension doesn't kill a mid-generation tab.
12. Dock/menu bar toggles plus the reopen path, and the Launch at Login message on an ad-hoc build.
13. Download banner, long non-ASCII filenames, duplicate names.
14. Opacity, appearance and Float Above Fullscreen live.
15. Esc cascade: page menus first; prompt bar clear → page → dismiss.
16. Hide a provider in Settings → Providers: it leaves the switcher bar, ⌘N badges and keys renumber, its direct-summon hotkey stops working (and returns when shown again, still logged in). Hiding the active provider switches to the first visible one. Hiding all shows the empty state with a working "Open Settings" button. Relaunch keeps the hidden state.

## Source layout

```
Sources/AetherOverlay
├── App
│   ├── AetherOverlayApp.swift      entry point
│   ├── AppDelegate.swift           status item, single-instance handling, reopen
│   └── DependencyContainer.swift   long-lived objects and command dispatch
├── Models
│   ├── AIProvider.swift
│   └── PresetProviders.swift       built-in providers (stable IDs)
├── Core
│   ├── Capture/ScreenCaptureHelper.swift
│   ├── Persistence/                AppSettings, ProviderStore (providers.json)
│   ├── Shortcuts/                  global hotkeys, per-provider hotkeys
│   ├── WebEngine/                  ProviderWebManager, prompt injector, host policy,
│   │                               data store factory, web view container
│   └── Windowing/                  floating panel, panel controller, frame store, key equivalents
└── UI
    ├── OverlayRootView.swift, ProviderSwitcherBar.swift, QuickPromptBar.swift
    ├── AddProviderSheet.swift, ProviderIconView.swift
    └── Settings/                   General, Providers, Shortcuts, Advanced, window controller
```
