import SwiftUI
import AppKit

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct OverlayRootView: View {
    let container: DependencyContainer
    @ObservedObject private var manager: ProviderWebManager
    @ObservedObject private var prompt: QuickPromptModel
    @ObservedObject private var store: ProviderStore

    init(container: DependencyContainer) {
        self.container = container
        self.manager = container.manager
        self.prompt = container.prompt
        self.store = container.store
    }

    var body: some View {
        ZStack {
            VisualEffectBackground()
            VStack(spacing: 0) {
                ProviderSwitcherBar(container: container)
                if prompt.isVisible && prompt.position == .top {
                    QuickPromptBar(model: prompt, manager: manager)
                }
                if store.visibleProviders.isEmpty {
                    AllProvidersHiddenView { container.perform(.openSettings) }
                } else {
                    WebViewRepresentable(manager: manager, providerID: manager.activeProviderID, revision: manager.webViewRevision)
                }
                if prompt.isVisible && prompt.position == .bottom {
                    QuickPromptBar(model: prompt, manager: manager)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let banner = manager.banner {
                DownloadBannerView(banner: banner, manager: manager)
                    .padding(.horizontal, 12)
                    .padding(.bottom, prompt.isVisible && prompt.position == .bottom ? 64 : 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: manager.banner)
        .ignoresSafeArea()
    }
}

/// Shown instead of the web view when every provider is hidden (or there are none).
struct AllProvidersHiddenView: View {
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "eye.slash").font(.system(size: 28)).foregroundStyle(.secondary)
            Text("All providers are hidden").font(.headline)
            Text("Enable one in Settings → Providers.").foregroundStyle(.secondary)
            Button("Open Settings", action: openSettings)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Small transient banner (download finished / failed), auto-dismissed by the manager after ~6 s.
struct DownloadBannerView: View {
    let banner: TransientBanner
    let manager: ProviderWebManager

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "arrow.down.circle.fill")
                .foregroundStyle(banner.isError ? Color.orange : Color.green)
            Text(banner.message)
                .font(.system(size: 12))
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if banner.fileURL != nil {
                Button("Show in Finder") { manager.revealBannerFile() }
                    .controlSize(.small)
            }
            Button { manager.dismissBanner() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                .buttonStyle(.plain)
                .help("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}
