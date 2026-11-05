//
//  WebViewStore.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/5/26.
//

import Foundation
import Combine
import WebKit

// MARK: - Models

/// A page-load failure shown as a friendly error page with a retry button.
struct LoadError: Equatable {
    var title: String
    var message: String
    var symbol: String
    var url: URL?
    var canRetry: Bool = true

    /// Returns nil for errors that shouldn't show an error page
    /// (cancelled loads, loads that became downloads, non-web URL schemes).
    static func make(from error: Error, url: URL?) -> LoadError? {
        let ns = error as NSError

        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return nil }
        // WebKit: 101 = cannot show URL, 102 = frame load interrupted (became a download)
        if ns.domain == "WebKitErrorDomain" && (ns.code == 101 || ns.code == 102) { return nil }
        if let scheme = url?.scheme?.lowercased(), !["http", "https"].contains(scheme) { return nil }

        let host = url?.host ?? "this site"

        guard ns.domain == NSURLErrorDomain else {
            return LoadError(title: "Can't Open Page",
                             message: ns.localizedDescription,
                             symbol: "exclamationmark.triangle",
                             url: url)
        }

        switch URLError.Code(rawValue: ns.code) {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return LoadError(title: "You're Offline",
                             message: "Check your internet connection and try again.",
                             symbol: "wifi.slash",
                             url: url)
        case .cannotFindHost, .dnsLookupFailed:
            return LoadError(title: "Can't Find the Server",
                             message: "The server for “\(host)” couldn't be found. Check the address for typos.",
                             symbol: "questionmark.circle",
                             url: url)
        case .timedOut:
            return LoadError(title: "Page Timed Out",
                             message: "“\(host)” took too long to respond.",
                             symbol: "clock",
                             url: url)
        case .cannotConnectToHost:
            return LoadError(title: "Can't Connect to the Server",
                             message: "“\(host)” refused the connection or is currently unavailable.",
                             symbol: "exclamationmark.triangle",
                             url: url)
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
             .clientCertificateRejected, .clientCertificateRequired:
            return LoadError(title: "Secure Connection Failed",
                             message: "A secure connection to “\(host)” couldn't be established.",
                             symbol: "lock.slash",
                             url: url)
        default:
            return LoadError(title: "Can't Open Page",
                             message: ns.localizedDescription,
                             symbol: "exclamationmark.triangle",
                             url: url)
        }
    }
}

/// A JavaScript alert / confirm / prompt waiting for the user.
struct JSDialog: Identifiable {
    enum Kind {
        case alert
        case confirm
        case prompt(defaultText: String)
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let message: String
}

/// One file download, shown as a banner.
struct DownloadStatus: Identifiable, Equatable {
    enum Phase: Equatable {
        case downloading(Double?) // nil = unknown progress
        case finished
        case failed(String)
    }

    let id: UUID
    var name: String
    var fileURL: URL?
    var phase: Phase
}

// MARK: - Store

final class WebViewStore: ObservableObject {
    weak var webView: WKWebView? {
        didSet {
            observeWebView()
        }
    }

    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var progress: Double = 1.0
    /// True when the page is scrolled down. Set by a script message from the page,
    /// so it works on both iOS and macOS (macOS WKWebView has no scrollView).
    @Published var isScrolled: Bool = false

    @Published var loadError: LoadError?
    @Published var jsDialog: JSDialog?
    @Published var downloads: [DownloadStatus] = []

    // Find in page / zoom / desktop site
    @Published var findNotFound = false
    @Published var zoom: Double = 1.0
    @Published var requestDesktopSite = false

    // Certificate details for the current https page
    @Published var tlsInfo: TLSInfo?

    private var observations: [NSKeyValueObservation] = []
    private var pendingDialogCompletion: ((Bool, String?) -> Void)?

    private static let zoomSteps: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    private func observeWebView() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        guard let webView else { return }

        observations.append(
            webView.observe(\WKWebView.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                DispatchQueue.main.async { self?.progress = webView.estimatedProgress }
            }
        )
        observations.append(
            webView.observe(\WKWebView.canGoBack, options: [.new]) { [weak self] webView, _ in
                DispatchQueue.main.async { self?.canGoBack = webView.canGoBack }
            }
        )
        observations.append(
            webView.observe(\WKWebView.canGoForward, options: [.new]) { [weak self] webView, _ in
                DispatchQueue.main.async { self?.canGoForward = webView.canGoForward }
            }
        )
    }

    // MARK: Page actions

    func scrollToTop() {
        webView?.evaluateJavaScript("window.scrollTo({ top: 0, behavior: 'smooth' });")
    }

    /// Reload after a failure by loading the URL that failed.
    func retry() {
        guard let webView else { return }
        if let error = loadError, !error.canRetry { return }
        let target = loadError?.url
        loadError = nil
        if let target {
            webView.load(URLRequest(url: target))
        } else {
            webView.reload()
        }
    }

    // MARK: Find in page

    func find(_ text: String, backwards: Bool = false) {
        guard let webView else { return }
        guard !text.isEmpty else {
            findNotFound = false
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.caseSensitive = false
        configuration.wraps = true
        webView.find(text, configuration: configuration) { [weak self] result in
            DispatchQueue.main.async { self?.findNotFound = !result.matchFound }
        }
    }

    func clearFind() {
        findNotFound = false
        webView?.evaluateJavaScript("window.getSelection().removeAllRanges();")
    }

    // MARK: Zoom

    func zoomIn() {
        if let next = Self.zoomSteps.first(where: { $0 > zoom + 0.001 }) { setZoom(next) }
    }

    func zoomOut() {
        if let previous = Self.zoomSteps.last(where: { $0 < zoom - 0.001 }) { setZoom(previous) }
    }

    func resetZoom() {
        setZoom(1.0)
    }

    private func setZoom(_ value: Double) {
        zoom = value
        webView?.pageZoom = CGFloat(value)
    }

    // MARK: Desktop site (applied per navigation in the coordinator)

    func toggleDesktopSite() {
        requestDesktopSite.toggle()
        webView?.reload()
    }

    // MARK: JavaScript dialogs

    func presentDialog(_ dialog: JSDialog, completion: @escaping (Bool, String?) -> Void) {
        // WebKit requires every completion handler to be called exactly once.
        pendingDialogCompletion?(false, nil)
        pendingDialogCompletion = completion
        jsDialog = dialog
    }

    func resolveDialog(confirmed: Bool, text: String? = nil) {
        guard let completion = pendingDialogCompletion else { return }
        pendingDialogCompletion = nil
        jsDialog = nil
        completion(confirmed, text)
    }

    // MARK: Downloads

    private func updateDownload(_ id: UUID, _ change: (inout DownloadStatus) -> Void) {
        guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        change(&downloads[index])
    }

    func beginDownload(id: UUID, name: String) {
        downloads.append(DownloadStatus(id: id, name: name, fileURL: nil, phase: .downloading(nil)))
    }

    func updateDownloadProgress(id: UUID, fraction: Double?) {
        updateDownload(id) { $0.phase = .downloading(fraction) }
    }

    func finishDownload(id: UUID, fileURL: URL) {
        updateDownload(id) {
            $0.fileURL = fileURL
            $0.phase = .finished
        }
    }

    func failDownload(id: UUID, message: String) {
        updateDownload(id) { $0.phase = .failed(message) }
    }

    func dismissDownload(id: UUID) {
        downloads.removeAll { $0.id == id }
    }

    deinit {
        observations.forEach { $0.invalidate() }
        // Never leave a WebKit completion handler uncalled.
        pendingDialogCompletion?(false, nil)
    }
}
