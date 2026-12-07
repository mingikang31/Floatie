import SwiftUI

/// Add / edit / duplicate sheet for a provider.
@MainActor
struct AddProviderSheet: View {
    enum Mode: Identifiable {
        case add
        case edit(AIProvider)
        case duplicate(AIProvider)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let p): return "edit-\(p.id)"
            case .duplicate(let p): return "dup-\(p.id)"
            }
        }
    }

    let mode: Mode
    let onSave: (AIProvider) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var startURL: String
    @State private var newChatURL: String
    @State private var icon: String
    @State private var isolated: Bool
    /// Profile minted when an edit switches shared -> isolated; created once per sheet so toggling back and
    /// forth within one edit session never produces more than one new profile.
    @State private var freshProfileID = UUID()

    init(mode: Mode, onSave: @escaping (AIProvider) -> Void) {
        self.mode = mode
        self.onSave = onSave
        switch mode {
        case .add:
            _name = State(initialValue: "")
            _startURL = State(initialValue: "")
            _newChatURL = State(initialValue: "")
            _icon = State(initialValue: "globe")
            _isolated = State(initialValue: true)
        case .edit(let p):
            _name = State(initialValue: p.name)
            _startURL = State(initialValue: p.startURL.absoluteString)
            _newChatURL = State(initialValue: p.newChatURL?.absoluteString ?? "")
            _icon = State(initialValue: p.icon)
            _isolated = State(initialValue: p.isolatedProfile)
        case .duplicate(let p):
            _name = State(initialValue: "\(p.name) — 2")
            _startURL = State(initialValue: p.startURL.absoluteString)
            _newChatURL = State(initialValue: p.newChatURL?.absoluteString ?? "")
            _icon = State(initialValue: p.icon)
            _isolated = State(initialValue: true)
        }
    }

    private var title: String {
        switch mode {
        case .add: return "Add Custom Provider"
        case .edit: return "Edit Provider"
        case .duplicate: return "Duplicate Account"
        }
    }

    private var isDuplicate: Bool { if case .duplicate = mode { return true } else { return false } }

    // MARK: Validation

    /// Parses a user-typed URL. A missing scheme defaults to http for local hosts (localhost, *.local,
    /// single-label names, private / loopback IPs) and https for everything else. http is accepted for local
    /// hosts only (ATS blocks plain http elsewhere).
    enum URLParse {
        case success(URL)
        case failure(String)
    }

    /// localhost, *.localhost, *.local, single-label hosts, 10/8, 172.16/12, 192.168/16, 127/8 and ::1.
    static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h.isEmpty { return false }
        if h.contains(":") { return h == "::1" }
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 4, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && Int($0) != nil }) {
            let o = parts.compactMap { Int($0) }
            guard o.count == 4, o.allSatisfy({ (0...255).contains($0) }) else { return false }
            return o[0] == 10 || o[0] == 127 || (o[0] == 172 && (16...31).contains(o[1])) || (o[0] == 192 && o[1] == 168)
        }
        return parts.count == 1   // single-label host (e.g. "myserver")
    }

    static func parse(_ text: String) -> URLParse {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .failure("Required") }
        if !t.contains("://") {
            let probeHost = URL(string: "https://" + t)?.host ?? ""
            t = (isLocalHost(probeHost) ? "http://" : "https://") + t
        }
        guard let url = URL(string: t), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            return .failure("Not a valid URL")
        }
        switch scheme {
        case "https": return .success(url)
        case "http":
            return isLocalHost(host) ? .success(url)
                : .failure("http is only allowed for localhost, .local names and private / loopback addresses. Use https for \(host).")
        default: return .failure("Use an http or https URL")
        }
    }

    private var startResult: URLParse { Self.parse(startURL) }
    private var newChatResult: URLParse? {
        newChatURL.trimmingCharacters(in: .whitespaces).isEmpty ? nil : Self.parse(newChatURL)
    }
    private func errorText(_ r: URLParse?) -> String? {
        if case .failure(let m)? = r { return m }
        return nil
    }
    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, case .success = startResult else { return false }
        if case .failure? = newChatResult { return false }
        return true
    }

    // MARK: View

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Form {
                TextField("Name", text: $name)
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Start URL", text: $startURL, prompt: Text("https://… or http://localhost:3000"))
                    if !startURL.isEmpty, let e = errorText(startResult) { Text(e).font(.caption).foregroundStyle(.red) }
                }
                VStack(alignment: .leading, spacing: 2) {
                    TextField("New-Chat URL (optional)", text: $newChatURL, prompt: Text("Defaults to the start URL"))
                    if let e = errorText(newChatResult) { Text(e).font(.caption).foregroundStyle(.red) }
                }
                HStack {
                    TextField("Icon", text: $icon, prompt: Text("Emoji or SF Symbol name"))
                    ProviderIconView(icon: icon.trimmingCharacters(in: .whitespaces), size: 18)
                }
                Picker("Cookie Store", selection: $isolated) {
                    Text("Isolated (own login)").tag(true)
                    Text("Shared (default store)").tag(false)
                }
                .disabled(isDuplicate)
                if isDuplicate {
                    Text("A duplicate is always isolated so both accounts can be signed in at once.").font(.caption).foregroundStyle(.secondary)
                } else if case .edit(let p) = mode, p.isolatedProfile != isolated {
                    Text("Changing the cookie store reloads this provider and signs you out of it.").font(.caption).foregroundStyle(.orange)
                }
            }
            .formStyle(.columns)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saveTitle) { save() }.keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var saveTitle: String {
        switch mode {
        case .add: return "Add"
        case .edit: return "Save"
        case .duplicate: return "Duplicate"
        }
    }

    private func save() {
        guard case .success(let start) = startResult else { return }
        let chat: URL? = { if case .success(let u)? = newChatResult { return u } else { return nil } }()
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedIcon = icon.trimmingCharacters(in: .whitespaces)
        let finalIcon = trimmedIcon.isEmpty ? "globe" : trimmedIcon
        switch mode {
        case .add:
            onSave(AIProvider(name: trimmedName, startURL: start, newChatURL: chat, icon: finalIcon, profileID: UUID(), isolatedProfile: isolated))
        case .duplicate(let p):
            onSave(AIProvider(id: UUID(), name: trimmedName, startURL: start, newChatURL: chat, icon: finalIcon, profileID: UUID(),
                              isolatedProfile: true, allowedHosts: Self.hosts(p.allowedHosts, including: start)))
        case .edit(var p):
            p.name = trimmedName
            p.startURL = start
            p.newChatURL = chat
            p.icon = finalIcon
            if p.isolatedProfile != isolated {
                p.isolatedProfile = isolated
                if isolated { p.profileID = freshProfileID }
            }
            p.allowedHosts = Self.hosts(p.allowedHosts, including: start)
            onSave(p)
        }
    }

    /// Keeps an explicit host list in step with an edited URL (nil stays nil: it is derived from the URL).
    private static func hosts(_ hosts: [String]?, including url: URL) -> [String]? {
        guard let hosts, let h = url.host else { return hosts }
        return HostPolicy.host(h, inAny: hosts) ? hosts : hosts + [h.lowercased()]
    }
}
