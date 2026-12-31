<p align="center"><img src="Resources/AppIcon-1024.png" width="128" alt="App icon"></p>

# Floatie

## What it is

A floating macOS overlay that keeps your AI chat sites (Gemini, Claude, ChatGPT, Perplexity, Copilot, DeepSeek, plus custom providers) one hotkey away. Each provider runs in its own `WKWebView` with an optional isolated cookie store, so you can stay signed in to several accounts at once. A quick prompt bar and one-click screen capture send text and images straight into the page's chat box. See `project-description.md` for the full spec.

## Requirements

- macOS 14 or later
- Xcode with Swift 6 (Swift Package Manager)

## Install

```sh
scripts/install.sh              # release build → /Applications/Floatie.app, then launches it
scripts/install.sh --no-open    # install without launching
DEST_DIR=~/Applications scripts/install.sh   # install somewhere else
```

The installer quits any running copy (from `/Applications` or `build/`), replaces the bundle and refreshes Launch Services so the icon updates. Settings, providers, logins and hotkeys are kept: they are stored per bundle identifier, not inside the app bundle. Turn on Launch at Login from the installed copy (Settings → General), since it registers the app at its current location.

## Build & run (development)

```sh
scripts/bundle.sh                 # release build (default), ad-hoc signed app bundle in build/
CONFIG=debug scripts/bundle.sh    # debug build
SIGN_IDENTITY="Apple Development: …" scripts/bundle.sh   # sign with a real identity instead of ad hoc
open build/Floatie.app
```

Only one copy runs at a time: launching a second copy opens the running one's Settings and exits, so quit the old copy first when switching between `build/` and `/Applications`.

## App icon

The icon is drawn in code by `scripts/make-icon.swift` (no text, so it survives a rename). Regenerate `Resources/AppIcon.icns` and the preview `Resources/AppIcon-1024.png` with:

```sh
scripts/make-icon.sh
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

In Settings → Providers, the eye button (or right-click → Hide / Show) hides a provider you don't use. A hidden provider disappears from the switcher bar, ⌘1–9 and its global hotkey, and its web view is unloaded, but its logins, data and saved hotkey are kept, so showing it again restores everything (and, while Floatie keeps running, reopens the page it was on). If every provider is hidden, the overlay shows a prompt to open Settings.

Global hotkeys fire on key-down, so the overlay reacts as soon as you press the chord. While the app is active, the standard app menu keys also work: ⌘Q quits Floatie and ⌘H hides it.

## Memory use

Each provider page runs in its own WebKit process, and a loaded chat site typically uses several hundred MB, about the same as a Safari tab. Floatie only loads a provider when you first switch to it, and limits how many stay loaded:

- **Keep providers loaded** (Settings → Advanced, default **Up to 2**): over the limit, the least recently used background provider is unloaded. Choose *Only the active one* for the smallest footprint or *No limit* for instant switching between every provider.
- **Low memory**: when macOS reports memory pressure, every background provider is unloaded, whatever the limit.
- **Suspend inactive providers after** 15 or 30 minutes of inactivity (off by default).

An unloaded provider keeps its login and, when you select it again, reopens the page you were on (for example the same conversation). The scroll position and any unsent text in the page's chat box are lost. The active provider is never unloaded. Neither is a background one that is still loading, using the microphone or camera, or has a sign-in popup open, nor (except under critical memory pressure) one you used in the last 90 seconds, since a reply may still be coming in. Those are retried every minute, so after a quick run of switches the limit can be exceeded for a minute or two. Sign-in pages are never reopened, and restored pages are remembered only while Floatie runs: after a relaunch each provider opens at its start URL.

In Activity Monitor the processes show up as "Floatie Web Content", plus one "Networking" and one "GPU" process shared by all providers.

## Long ChatGPT conversations

In long conversations, ChatGPT's page makes WebKit recompute styles for nearly the whole page as you type, and recalculate the overlap of every code block, formula and sticky header on each scroll step, which shows up as lag. Floatie adds a small script that acts only on `chatgpt.com`:

- Messages far outside the visible area have their contents hidden while keeping their height, and come back before you scroll to them. In a long message that is partly visible, the far-away blocks (paragraphs, code blocks) are hidden instead. The end of the newest messages always stays, since a reply may be coming in. Each change is checked before it is drawn and undone if anything on screen would move. If parts keep being hidden and shown again, the script turns itself off for that conversation, and conversations under about 3,000 elements are left alone.
- Load events from ChatGPT's icons, each of which could trigger another restyle, are kept from the page.

Side effect: Select All copies only the messages currently rendered. The script finds the conversation by its layout (the scrolling area holding most of the page), not by ChatGPT's labels. If a redesign breaks that, nothing is hidden and the lag may return. To check, open a long conversation, wait 15 seconds, and run the command below. It logs only counts and tag names, never page content; most elements should be reported as hidden.

```sh
/usr/bin/log show --last 5m --predicate 'subsystem == "io.github.mingikang31.floatie"'
```

The code is in `Core/WebEngine/ChatGPTPerformanceScript.swift`.

## Permissions

- **Microphone / Camera**: requested when a provider page (for example voice input) asks for them.
- **Screen Recording**: requested the first time you use screen capture.

The app is signed ad hoc, so every rebuild looks like a new app to macOS and these prompts may appear again.

## Renaming the app

The scripts and the in-app strings (menus, Settings window title, status item) read the name from `Resources/Info.plist`, so a rename touches only a few places:

1. `Resources/Info.plist`: `CFBundleName`, `CFBundleDisplayName`, `CFBundleExecutable` and the microphone/camera usage strings.
2. `Package.swift`: the package, product and target name (must equal `CFBundleExecutable`). Rename `Sources/Floatie/` to match, or keep the folder and set `path:` on the target.
3. Optional: `CFBundleIdentifier`. Changing it starts the app fresh: settings, hotkeys, Launch at Login, granted permissions and WebKit logins are all stored per bundle identifier.
4. Optional: the data folder name in `ProviderStore.defaultFileURL()` (`~/Library/Application Support/Floatie/providers.json`). If you change it, move the old folder or your custom providers won't be found.
5. Update this README and `project-description.md`, then rebuild with `scripts/install.sh`. Delete the old `/Applications/<OldName>.app` by hand.

## Known limitation: Google sign-in

Google deliberately blocks sign-in from embedded browsers (`WKWebView`). This is an intentional security policy, not a user-agent problem: the app already sends the same user agent as Safari. If a provider shows "This browser or app may not be secure":

- Click **Try again** on that page. Some users report it is a soft block that sometimes lets you through.
- Clear that provider's cookies (Settings → Providers → Clear Cookies) and retry.
- For Claude and ChatGPT, sign in with email instead of "Continue with Google".

Gemini only offers Google sign-in, so it is the provider most likely to stay affected. The app does not try to disguise itself to get around Google's check.

## Known deviations from the spec

- `.moveToActiveSpace` is omitted from the panel's collection behavior: combined with `.canJoinAllSpaces` it throws an AppKit exception.
- The app uses an AppKit entry point (`FloatieMain`) with its own main menu instead of the SwiftUI `App` lifecycle with a `Settings { }` scene. For an `LSUIElement` app SwiftUI opened or restored that scene's window at launch, before the app was set up, which left an empty "Starting…" window. A single custom Settings window controller serves every entry point.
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
11. Suspension and the loaded-page limit don't unload a tab that is loading, using the mic or camera, or has a sign-in popup open.
12. Dock/menu bar toggles plus the reopen path, and the Launch at Login message on an ad-hoc build.
13. Download banner, long non-ASCII filenames, duplicate names.
14. Opacity, appearance and Float Above Fullscreen live.
15. Esc cascade: page menus first; prompt bar clear → page → dismiss.
16. Hide a provider in Settings → Providers: it leaves the switcher bar, ⌘N badges and keys renumber, its direct-summon hotkey stops working (and returns when shown again, still logged in). Hiding the active provider switches to the first visible one. Hiding all shows the empty state with a working "Open Settings" button. Relaunch keeps the hidden state.
17. Keep providers loaded = Up to 2: open a conversation in provider A, then switch to B and C. About 90–150 s later, Activity Monitor shows two "Floatie Web Content" processes with pages (plus possibly a small one hosting a site's shared worker, which goes away with its page). Switching back to A reopens the same conversation, still signed in. *Only the active one* leaves one page; *No limit* keeps all. A reply still streaming in A when you switch away finishes before A is unloaded (if it takes under 90 s).
18. An unloaded provider reopens at its start URL after Reset Default URL, Clear Cookies, Clear All Data, or a cookie-store change in Edit, never at its old page, and never at a sign-in page (e.g. auth.openai.com).
19. Long ChatGPT conversation: typing is responsive; scrolling up and down shows no blank messages or jumps; a streaming reply and switching conversations work. Select All copies only the messages currently rendered.

## Source layout

```
Sources/Floatie
├── App
│   ├── FloatieApp.swift      AppKit entry point and main menu
│   ├── AppInfo.swift               app name / bundle ID from Info.plist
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
│   │                               ChatGPT performance script,
│   │                               data store factory, web view container
│   └── Windowing/                  floating panel, panel controller, frame store, key equivalents
└── UI
    ├── OverlayRootView.swift, ProviderSwitcherBar.swift, QuickPromptBar.swift
    ├── AddProviderSheet.swift, ProviderIconView.swift
    └── Settings/                   General, Providers, Shortcuts, Advanced, window controller
```

## Progress

Status: **all five spec phases are implemented**. The app is in daily use from `/Applications/Floatie.app`. Clean release builds have 0 warnings under Swift 6.

| Area | Status |
| --- | --- |
| Phase 1: floating panel, global hotkey, frame persistence | ✅ Done |
| Phase 2: multi-provider web engine, isolated profiles, link routing | ✅ Done |
| Phase 3: switcher bar, shortcuts, uploads, mic/camera, drag-and-drop | ✅ Done |
| Phase 4: quick prompt injection, screen capture, auto-focus | ✅ Done |
| Phase 5: four-tab Settings, provider manager, shortcut recorders | ✅ Done |
| Hide / show providers | ✅ Done |
| Memory: loaded-page limit, reopen last page, unload on low memory | ✅ Done |
| ChatGPT lag in long conversations | 🧪 Workaround in testing |
| App icon, `/Applications` installer | ✅ Done |
| Google sign-in inside the overlay | ⚠️ Blocked by Google's embedded-browser policy (see above) |
| Rename to Floatie | ✅ Done |
| Public GitHub repo | ✅ [mingikang31/Floatie](https://github.com/mingikang31/Floatie) |

### Changelog

- **2026-12-30**: work around ChatGPT lag in long conversations. Profiling showed WebKit restyling almost the whole page on input and recalculating layer overlap on every scroll step; a real conversation had over 50,000 elements.
  - On chatgpt.com only, messages (and blocks inside long messages) far off-screen have their contents hidden, with height and margins kept, and return before you scroll to them. Icon `load` events that forced extra restyles are hidden from the page.
  - In a simulated conversation with 52,000 elements, a restyle takes about 10 ms instead of 498 ms, and a scroll step under 1 ms instead of 300 ms.
  - The script checks every change before it is drawn and turns itself off for a conversation if anything keeps moving. An earlier test build made the page flash; this guard is the fix for that.
  - New README section "Long ChatGPT conversations".
- **2026-12-06**: lower memory use. Measured on a 16 GB Mac, four loaded providers took about 1.8 GB, almost all of it in the chat sites' WebKit processes (400–650 MB each). Every provider used to stay loaded once opened.
  - New **Keep providers loaded** setting (Settings → Advanced, default Up to 2) unloads the least recently used background providers.
  - Background providers are unloaded when macOS reports memory pressure.
  - An unloaded provider (limit, low memory, idle suspension or hiding) reopens the page it was on instead of its start URL.
  - New README section "Memory use".
- **2026-12-06**: `.gitignore` now excludes `claude-sessions/`, a local archive of Claude Code session transcripts that is never committed.
- **2026-12-06**: added the MIT license section to the README.
- **2026-12-06**: renamed the project to **Floatie** (app, Swift target and folder, bundle ID `io.github.mingikang31.floatie`, data folder, docs) and published it to GitHub.
- **2026-12-06**
  - Added `scripts/install.sh`, which builds and installs the app into `/Applications`.
  - Added an app icon, generated by `scripts/make-icon.sh`.
  - Scripts and in-app strings now read the app name from `Info.plist`, which makes a rename easier.
  - Added hide/show for providers.
  - Fixed the empty "Starting…" Settings window at launch by moving to an AppKit entry point with its own main menu.
  - Global hotkeys now fire on key-down, and show/hide animations are off, to reduce latency.
  - Documented the Google sign-in limitation.
  - Initial git commit.
- **2026-12-06**: initial build of Phases 1–5. Each phase went through implementer and reviewer passes, including final audit fixes: AZERTY shortcuts, release build, safe tab suspension, prompt double-send, and popup handling.

## License

Floatie is released under the [MIT License](LICENSE). Copyright (c) 2026 Mingi Kang.

You're free to use, copy, modify, merge, publish, distribute, sublicense and sell copies of the software, provided the copyright notice and permission notice are included in all copies or substantial portions. The software is provided "as is", without warranty of any kind. See [`LICENSE`](LICENSE) for the full text.
