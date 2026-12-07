import SwiftUI

@MainActor
struct AdvancedSettingsView: View {
    @ObservedObject var settings: AppSettings
    let manager: ProviderWebManager
    @State private var userAgentDraft = ""
    @State private var confirmClearAll = false
    @State private var isClearing = false
    @State private var result: (ok: Bool, text: String)?

    var body: some View {
        Form {
            Section("User-Agent") {
                TextField("Custom User-Agent", text: $userAgentDraft, prompt: Text("Empty = default Safari string"))
                    .onSubmit(applyUserAgent)
                HStack {
                    Button("Apply", action: applyUserAgent)
                        .disabled(userAgentDraft.trimmingCharacters(in: .whitespacesAndNewlines) == settings.customUserAgent)
                    Button("Reset") { userAgentDraft = ""; applyUserAgent() }
                        .disabled(userAgentDraft.isEmpty && settings.customUserAgent.isEmpty)
                    Spacer()
                    Text("Applies live; reload a page to use it.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Memory") {
                Picker("Keep providers loaded", selection: $settings.maxLoadedProviders) {
                    Text("Only the active one").tag(1)
                    Text("Up to 2").tag(2)
                    Text("Up to 3").tag(3)
                    Text("No limit").tag(0)
                }
                Picker("Suspend inactive providers after", selection: $settings.suspendMinutes) {
                    Text("Never").tag(0)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                }
                Text("Each loaded chat site uses several hundred MB. Over the limit, the least recently used background provider is unloaded; background providers are also unloaded when macOS runs low on memory. An unloaded provider keeps its login and reopens the page you were on (scroll position and unsent text are lost). The active provider is never unloaded.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Privacy") {
                HStack {
                    Button("Clear All Web Caches & Data…", role: .destructive) { confirmClearAll = true }
                        .disabled(isClearing)
                    if isClearing { ProgressView().controlSize(.small) }
                }
                if let result {
                    Text(result.text).font(.caption).foregroundStyle(result.ok ? Color.secondary : Color.red)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { userAgentDraft = settings.customUserAgent }
        .confirmationDialog("Clear all web caches and data?", isPresented: $confirmClearAll, titleVisibility: .visible) {
            Button("Clear Everything", role: .destructive) { clearAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This signs you out of every provider and removes all cookies, caches and site data.")
        }
    }

    private func applyUserAgent() {
        settings.customUserAgent = userAgentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        userAgentDraft = settings.customUserAgent
    }

    private func clearAll() {
        isClearing = true
        result = nil
        Task { @MainActor in
            let r = await manager.clearAllData()
            result = (r.ok, r.message)
            isClearing = false
        }
    }
}
