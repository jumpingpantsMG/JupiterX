//
//  Privacy.swift
//  JupiterX
//
//  Browsing sessions (normal / private), the site blocklist, the content
//  blocker and TLS connection info.
//

import Foundation
import SwiftUI
import WebKit

// MARK: - Browsing session (normal or private)

/// One per window. A private session uses a non-persistent WebKit data store, so
/// cookies, cache and local storage disappear when the window closes.
final class BrowsingSession {
    let id = UUID()
    let isPrivate: Bool
    let dataStore: WKWebsiteDataStore

    init(isPrivate: Bool) {
        self.isPrivate = isPrivate
        self.dataStore = isPrivate ? WKWebsiteDataStore.nonPersistent() : WKWebsiteDataStore.default()
    }

    static let standard = BrowsingSession(isPrivate: false)
}

extension EnvironmentValues {
    @Entry var browsingSession: BrowsingSession = .standard
}

// MARK: - TLS info

struct TLSInfo: Equatable {
    var isValid: Bool
    var subject: String?
    var issuer: String?
    var failureReason: String?
}

// MARK: - Blocklist helpers

enum BlockList {
    /// "https://www.Example.com/path?x" -> "example.com". Returns nil if it isn't a plausible domain.
    static func normalize(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = s.range(of: "://") {
            s = String(s[range.upperBound...])
        }
        if let end = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<end])
        }
        if s.hasPrefix("www.") { s.removeFirst(4) }

        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !s.isEmpty, s.contains("."), s.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return s
    }

    /// True if `host` is one of the blocked domains or a subdomain of one.
    static func isBlocked(host: String?, domains: [String]) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return domains.contains { entry in
            let domain = normalize(entry) ?? entry.lowercased()
            return host == domain || host.hasSuffix("." + domain)
        }
    }
}

// MARK: - Content blocker (WKContentRuleList)

/// Compiles the blocklist into a WebKit content rule list so requests to those
/// domains (and their subdomains) are blocked on every page, not just warned about.
final class ContentBlocker {
    static let shared = ContentBlocker()

    private var cache: [String: WKContentRuleList] = [:]
    private var inFlight: [String: Task<WKContentRuleList?, Never>] = [:]

    func ruleList(for domains: [String]) async -> WKContentRuleList? {
        let cleaned = Array(Set(domains.compactMap { BlockList.normalize($0) })).sorted()
        guard !cleaned.isEmpty else { return nil }
        let key = cleaned.joined(separator: ",")

        if let cached = cache[key] { return cached }
        if let running = inFlight[key] { return await running.value }

        let task = Task { await Self.compile(domains: cleaned) }
        inFlight[key] = task
        let list = await task.value
        inFlight[key] = nil
        if let list { cache[key] = list }
        return list
    }

    private static func compile(domains: [String]) async -> WKContentRuleList? {
        let rules: [[String: Any]] = domains.map { domain in
            let escaped = NSRegularExpression.escapedPattern(for: domain)
            return [
                "trigger": ["url-filter": "^[^:]+://+([^:/]+\\.)?\(escaped)[:/]"],
                "action": ["type": "block"]
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else { return nil }

        do {
            return try await WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "JupiterXBlocklist",
                encodedContentRuleList: json
            )
        } catch {
            print("[ContentBlocker] compile failed:", error)
            return nil
        }
    }
}
