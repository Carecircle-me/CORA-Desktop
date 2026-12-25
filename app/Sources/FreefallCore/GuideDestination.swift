import Foundation

/// The Guide destination both peers must agree on before capture. Empty
/// strings mean explicit Off. Missing fields mean the peer did not negotiate.
public struct GuideDestination: Equatable, Sendable {
    public let spec: String
    public let endpoint: String
    public static let off = GuideDestination(spec: "", endpoint: "")

    private init(spec: String, endpoint: String) {
        self.spec = spec
        self.endpoint = endpoint
    }

    private static let defaults = [
        "openai": "https://api.openai.com/v1",
        "openrouter": "https://openrouter.ai/api/v1",
        "anthropic": "https://api.anthropic.com/v1",
        "gemini": "https://generativelanguage.googleapis.com/v1beta",
        "deepseek": "https://api.deepseek.com",
        "vercel": "https://ai-gateway.vercel.sh/v1",
    ]

    public init?(spec: String, baseURL: (String) -> String?) {
        let vendor = String(spec.prefix { $0 != ":" }).lowercased()
        guard let standard = Self.defaults[vendor] ?? BrainLaunch.defaultSelfHostedURL(vendor),
              let endpoint = Self.canonicalURL(baseURL(vendor) ?? standard) else { return nil }
        self.init(spec: spec, endpoint: endpoint)
    }

    public func matches(_ created: SessionCreated) -> Bool {
        created.provider?.split(separator: ":").first == "cora"
            && created.guide_provider == spec && created.guide_endpoint == endpoint
    }

    /// Same deliberately limited grammar as safety/egress.py. Never display
    /// or persist userinfo, queries, fragments or an unparseable destination.
    public static func canonicalURL(_ raw: String) -> String? {
        guard raw.utf8.count <= 2048,
              let regex = try? NSRegularExpression(
                pattern: #"^(https?)://(\[::1\]|[a-zA-Z0-9.-]+)(?::([1-9][0-9]{0,4}))?((?:/[a-zA-Z0-9._~-]+)*)/*\z"#),
              let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) else { return nil }
        func part(_ i: Int) -> String {
            guard let r = Range(match.range(at: i), in: raw) else { return "" }
            return String(raw[r])
        }
        let scheme = part(1), host = part(2).lowercased(), port = part(3), path = part(4)
        guard (port.isEmpty || UInt16(port) != nil),
              !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        if host != "[::1]" {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard host.count <= 253, labels.allSatisfy({
                (1...63).contains($0.count) && !$0.hasPrefix("-") && !$0.hasSuffix("-")
            }) else { return nil }
            if labels.last?.allSatisfy(\.isNumber) == true {
                guard labels.count == 4, labels.allSatisfy({
                    UInt8($0) != nil && ($0.count == 1 || !$0.hasPrefix("0"))
                }) else { return nil }
            }
        }
        guard scheme == "https" || Disclosure.isLoopback(host: host) else { return nil }
        return scheme + "://" + host + (port.isEmpty ? "" : ":" + port) + path
    }
}
