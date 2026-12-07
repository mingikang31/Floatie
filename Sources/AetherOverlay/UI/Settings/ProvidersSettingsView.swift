import SwiftUI

@MainActor
struct ProvidersSettingsView: View {
    @ObservedObject var store: ProviderStore
    let manager: ProviderWebManager

    private struct Status: Equatable { var ok: Bool; var text: String }

    @State private var selection: UUID?
    @State private var sheet: AddProviderSheet.Mode?
    @State private var deleteTarget: AIProvider?
    @State private var clearTarget: AIProvider?
    @State private var busy: Set<UUID> = []
    @State private var statuses: [UUID: Status] = [:]

    /// ⌘N index among visible providers (nil for hidden ones).
    private func shortcutIndex(of p: AIProvider) -> Int? {
        store.visibleProviders.firstIndex { $0.id == p.id }
    }

    private var selected: AIProvider? { store.providers.first { $0.id == selection } }
    private func preset(for p: AIProvider) -> AIProvider? { PresetProviders.all.first { $0.id == p.id } }

    var body: some View {
        VStack(spacing: 8) {
            List(selection: $selection) {
                ForEach(store.providers) { provider in
                    row(provider)
                        .tag(provider.id)
                        .contextMenu { actions(for: provider) }
                }
                .onMove { store.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.inset)
            .overlay { if store.providers.isEmpty { Text("No providers. Add one below.").foregroundStyle(.secondary) } }
            .confirmationDialog(
                "Delete \(deleteTarget?.name ?? "provider")?",
                isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }),
                titleVisibility: .visible, presenting: deleteTarget
            ) { p in
                Button("Delete", role: .destructive) { Task { await manager.removeProvider(p) } }
                Button("Cancel", role: .cancel) {}
            } message: { p in
                Text(p.isolatedProfile ? "Its login and site data will be removed too." : "It uses the shared cookie store, which is left untouched.")
            }

            if let selected, let status = statuses[selected.id] {
                Text(status.text).font(.caption).foregroundStyle(status.ok ? Color.secondary : Color.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Drag to reorder. ⌘1–⌘9 follow this order (hidden providers are skipped).")
                    Text("Hidden providers keep their logins and data; they're just removed from the switcher bar, ⌘1–9 and global hotkeys.")
                }
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("Add Custom Provider…") { sheet = .add }
                Button("Restore Built-in Providers") { restorePresets() }
                    .disabled(missingPresets.isEmpty)
                    .help(missingPresets.isEmpty ? "All built-in providers are present." : "Re-add: " + missingPresets.map(\.name).joined(separator: ", "))
                Spacer()
                if let p = selected {
                    Button("Edit…") { sheet = .edit(p) }
                    Button("Duplicate Account…") { sheet = .duplicate(p) }
                    Button("Reset Default URL") { resetURL(p) }.disabled(preset(for: p) == nil)
                    Button("Clear Cookies / Log Out…") { clearTarget = p }.disabled(busy.contains(p.id))
                    Button("Delete…", role: .destructive) { deleteTarget = p }
                }
            }
            .controlSize(.small)
            .confirmationDialog(
                "Clear cookies for \(clearTarget?.name ?? "provider")?",
                isPresented: Binding(get: { clearTarget != nil }, set: { if !$0 { clearTarget = nil } }),
                titleVisibility: .visible, presenting: clearTarget
            ) { p in
                Button("Clear & Log Out", role: .destructive) { clear(p) }
                Button("Cancel", role: .cancel) {}
            } message: { p in
                Text(p.isolatedProfile ? "Removes this provider's whole profile (cookies, storage, caches)."
                                       : "Removes site data for this provider's hosts from the shared store (other providers on the same site are signed out too).")
            }
        }
        .padding(12)
        .sheet(item: $sheet) { mode in
            AddProviderSheet(mode: mode) { provider in
                switch mode {
                case .edit:
                    let old = store.providers.first { $0.id == provider.id }
                    store.update(provider)
                    // The edit dropped an isolated profile: delete its store unless another provider still uses it.
                    if let old, old.isolatedProfile, !provider.isolatedProfile || provider.profileID != old.profileID {
                        Task { await manager.removeProfileIfUnused(old.profileID) }
                    }
                case .add, .duplicate:
                    store.add(provider)
                    selection = provider.id
                }
            }
        }
    }

    private func row(_ p: AIProvider) -> some View {
        let index = shortcutIndex(of: p)
        return HStack(spacing: 8) {
            Button { store.setHidden(!p.isHidden, for: p.id) } label: {
                Image(systemName: p.isHidden ? "eye.slash" : "eye")
                    .frame(width: 20)
                    .foregroundStyle(p.isHidden ? Color.secondary : Color.primary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(p.isHidden ? "Show in the switcher bar and ⌘1–9" : "Hide from the switcher bar and ⌘1–9 (keeps logins and data)")
            .accessibilityLabel(p.isHidden ? "Show \(p.name)" : "Hide \(p.name)")
            ProviderIconView(icon: p.icon, size: 15)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name).lineLimit(1)
                Text(p.startURL.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if p.isHidden {
                Text("Hidden")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.2)))
            }
            if busy.contains(p.id) { ProgressView().controlSize(.small) }
            Text(p.isolatedProfile ? "Isolated" : "Shared")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(p.isolatedProfile ? Color.green.opacity(0.2) : Color.orange.opacity(0.2)))
            Text(index.map { $0 < 9 ? "⌘\($0 + 1)" : "" } ?? "")
                .font(.caption.monospaced()).foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
        }
        .padding(.vertical, 2)
        .opacity(p.isHidden ? 0.5 : 1)
    }

    @ViewBuilder private func actions(for p: AIProvider) -> some View {
        Button(p.isHidden ? "Show" : "Hide") { store.setHidden(!p.isHidden, for: p.id) }
        Divider()
        Button("Edit…") { sheet = .edit(p) }
        Button("Duplicate Account…") { sheet = .duplicate(p) }
        Button("Reset Default URL") { resetURL(p) }.disabled(preset(for: p) == nil)
        Button("Clear Cookies / Log Out…") { clearTarget = p }
        Divider()
        Button("Delete…", role: .destructive) { deleteTarget = p }
    }

    private var missingPresets: [AIProvider] {
        let ids = Set(store.providers.map(\.id))
        return PresetProviders.all.filter { !ids.contains($0.id) }
    }

    /// Re-adds any built-in provider (matched by preset id) that was deleted, at the end of the list.
    private func restorePresets() {
        let missing = missingPresets
        guard !missing.isEmpty else { return }
        store.setProviders(store.providers + missing)
    }

    private func resetURL(_ p: AIProvider) {
        guard let base = preset(for: p) else { return }
        var updated = p
        updated.startURL = base.startURL
        updated.newChatURL = base.newChatURL
        store.update(updated)
        manager.navigateToStartURL(of: p.id)
        statuses[p.id] = Status(ok: true, text: "Start URL reset to \(base.startURL.absoluteString).")
    }

    private func clear(_ p: AIProvider) {
        busy.insert(p.id)
        statuses[p.id] = Status(ok: true, text: "Clearing…")
        Task { @MainActor in
            let r = await manager.clearData(for: p)
            statuses[p.id] = Status(ok: r.ok, text: r.message)
            busy.remove(p.id)
        }
    }
}
