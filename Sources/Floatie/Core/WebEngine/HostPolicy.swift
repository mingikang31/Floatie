import Foundation

/// Pure host-matching helpers for link routing, popups and media permissions.
enum HostPolicy {
    /// Exact host or dot-suffix match (`a.example.com` matches `example.com`; `badexample.com` does not).
    /// Case-insensitive; a trailing "." (fully-qualified form) is ignored on both sides.
    static func host(_ host: String, matches domain: String) -> Bool {
        let h = normalized(host)
        let d = normalized(domain)
        guard !h.isEmpty, !d.isEmpty else { return false }
        return h == d || h.hasSuffix("." + d)
    }

    private static func normalized(_ s: String) -> String {
        var h = s.lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    static func host(_ host: String, inAny domains: [String]) -> Bool {
        domains.contains { Self.host(host, matches: $0) }
    }

    /// Hosts whose content may stay in the provider view (and which are trusted for media capture).
    static func allowedHosts(for provider: AIProvider) -> [String] {
        // Built-in presets: always union the stored list with the current preset list, so providers.json
        // files written by an older build still pick up newly added hosts (e.g. ChatGPT's auth hosts).
        let preset = PresetProviders.all.first(where: { $0.id == provider.id })?.allowedHosts
        if let explicit = provider.allowedHosts, !explicit.isEmpty {
            guard let preset else { return explicit }
            return explicit + preset.filter { p in !explicit.contains { $0.lowercased() == p.lowercased() } }
        }
        if let preset { return preset }
        if let h = provider.startURL.host?.lowercased() { return [h] }
        return []
    }

    static func isAllowed(_ url: URL, for provider: AIProvider) -> Bool {
        guard let h = url.host else { return false }
        return host(h, inAny: allowedHosts(for: provider))
    }

    private struct IdPRule {
        let domain: String
        let pathPrefixes: [String]?   // nil = any path
        /// Extra path patterns (regular expressions anchored at the start), e.g. Facebook's versioned OAuth dialog.
        var pathPatterns: [String] = []
    }

    /// Identity providers. Allowed in popups and for redirects, never for main-frame content link clicks.
    ///
    /// Multi-tenant providers (okta.com, auth0.com, facebook.com) are matched by domain AND path: tenant
    /// subdomains (`acme.okta.com`, `acme.us.auth0.com`) are accepted only on the sign-in / OAuth paths below,
    /// so a page that merely lives on a tenant domain is not treated as an identity provider.
    private static let idpRules: [IdPRule] = [
        IdPRule(domain: "accounts.google.com", pathPrefixes: nil),
        IdPRule(domain: "accounts.youtube.com", pathPrefixes: nil),
        IdPRule(domain: "appleid.apple.com", pathPrefixes: nil),
        IdPRule(domain: "idmsa.apple.com", pathPrefixes: nil),
        IdPRule(domain: "login.microsoftonline.com", pathPrefixes: nil),
        IdPRule(domain: "login.live.com", pathPrefixes: nil),
        IdPRule(domain: "login.microsoft.com", pathPrefixes: nil),
        IdPRule(domain: "login.windows.net", pathPrefixes: nil),
        IdPRule(domain: "github.com", pathPrefixes: ["/login", "/session", "/sessions"]),
        IdPRule(domain: "facebook.com", pathPrefixes: ["/login", "/login.php", "/dialog/oauth"], pathPatterns: ["^/v[0-9.]+/dialog/oauth"]),
        IdPRule(domain: "x.com", pathPrefixes: ["/i/oauth2", "/oauth", "/i/flow"]),
        IdPRule(domain: "twitter.com", pathPrefixes: ["/i/oauth2", "/oauth", "/i/flow"]),
        IdPRule(domain: "okta.com", pathPrefixes: ["/oauth2", "/login", "/authorize", "/u/login", "/sso"]),
        IdPRule(domain: "auth0.com", pathPrefixes: ["/oauth2", "/login", "/authorize", "/u/login", "/sso"]),
        IdPRule(domain: "challenges.cloudflare.com", pathPrefixes: nil)
    ]

    static func isIdP(_ url: URL) -> Bool {
        guard let h = url.host else { return false }
        for rule in idpRules where host(h, matches: rule.domain) {
            guard let prefixes = rule.pathPrefixes else { return true }
            let path = url.path
            if prefixes.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
            if rule.pathPatterns.contains(where: { path.range(of: $0, options: .regularExpression) != nil }) { return true }
        }
        return false
    }

    /// Dedicated sign-in hosts of built-in providers. They are in the provider's allowed hosts (so login flows
    /// stay in the view), but a page on them is never a signed-in chat page.
    private static let authHosts = ["auth.openai.com", "auth0.openai.com"]
    private static let authPathPrefixes = ["/login", "/auth", "/signin", "/sign-in", "/log-in", "/authorize", "/oauth", "/oauth2"]

    /// True for a sign-in / auth page: a dedicated auth host, an identity provider, or a sign-in path on any
    /// host. Such a page is never a target for prompt injection, nor a page to reopen after unloading.
    static func isSignInPage(_ url: URL) -> Bool {
        guard let h = url.host else { return false }
        if host(h, inAny: authHosts) || isIdP(url) { return true }
        let path = url.path.lowercased()
        return authPathPrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }
}
