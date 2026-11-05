//
//  ConnectionIsSafe.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/4/26.
//

import Foundation
import Security

struct ConnectionIsSafe {

    /// Checks if a URL is safe to connect to
    /// - Parameters:
    ///   - url: The URL to check
    ///   - advancedDataProtection: If true, enforces stricter rules
    /// - Returns: true if the connection is considered safe
    static func check(url: URL, advancedDataProtection: Bool = false) async -> (isSafe: Bool, unsafenessLevel: Int) {
        // Unsafeness levels (higher means more unsafe)
        // 0: No issues detected
        // 1: Non-HTTPS scheme
        // 2: Invalid/malformed URL components (missing host)
        // 3: Blacklisted domain (advancedDataProtection)
        // 4: Network response not HTTP or unacceptable status code
        // 5: Network error / no response
        // 6: TLS verification failure (advancedDataProtection)

        // 1) Basic validation: scheme must be https
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            return (false, 1)
        }

        // 1b) Basic structure: must have host
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return (false, 2)
        }

        // 2) Advanced Data Protection: blocklist (matches subdomains too)
        if advancedDataProtection,
           BlockList.isBlocked(host: host, domains: Config.load().websiteBlacklist) {
            return (false, 3)
        }

        // 3) Try HEAD first, then fall back to a lightweight GET.
        //    Ephemeral session: these probes never touch your cookies or cache.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }

        func performRequest(method: String) async throws -> HTTPURLResponse {
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.timeoutInterval = 5.0
            let (_, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw URLError(.badServerResponse)
            }
            return httpResponse
        }

        var httpResponse: HTTPURLResponse
        do {
            httpResponse = try await performRequest(method: "HEAD")
        } catch {
            do {
                httpResponse = try await performRequest(method: "GET")
            } catch {
                return (false, 5)
            }
        }

        // 4) Acceptable status codes (2xx or 3xx)
        guard (200..<400).contains(httpResponse.statusCode) else {
            return (false, 4)
        }

        // 5) Real TLS certificate verification
        if advancedDataProtection {
            let validTLS = await verifyTLS(url: url)
            if !validTLS {
                return (false, 6)
            }
        }

        return (true, 0)
    }

    /// Opens a connection and evaluates the server's certificate chain with the
    /// system trust store (expiry, hostname, chain of trust, revocation policy).
    private static func verifyTLS(url: URL) async -> Bool {
        let evaluator = TrustEvaluator()
        let session = URLSession(configuration: .ephemeral, delegate: evaluator, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5.0

        // The request may fail for other reasons; only the trust decision matters here.
        _ = try? await session.data(for: request)
        return evaluator.trustResult == true
    }
}

/// URLSession delegate that evaluates the server trust itself and records the verdict.
private nonisolated final class TrustEvaluator: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var result: Bool?

    var trustResult: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return result
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        var error: CFError?
        let trusted = SecTrustEvaluateWithError(trust, &error)

        lock.lock()
        result = trusted
        lock.unlock()

        if trusted {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
