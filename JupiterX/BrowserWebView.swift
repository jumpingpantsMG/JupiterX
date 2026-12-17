//
//  BrowserWebView.swift
//  JupiterX
//
//  WKWebView wrapper for iOS + macOS. Handles navigation, new tabs,
//  JavaScript dialogs, file downloads, load failures, history recording,
//  zoom, desktop-site requests, private browsing, site blocking and TLS info.
//

import SwiftUI
import WebKit
import Security
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct BrowserWebView: PlatformRepresentable {
    @Binding var url: URL
    @Binding var urlString: String
    @ObservedObject var store: WebViewStore
    @Binding var htmlTitle: String?
    @Binding var faviconURL: URL?
    let config: Config
    /// Normal or private session (decides the data store and whether history is recorded).
    let session: BrowsingSession
    /// False while this tab is in the background, so WebKit can stop rendering it.
    var isVisible: Bool = true
    /// Called when a page asks for a new tab (target="_blank", window.open, ⌘-click).
    let onOpenInNewTab: (URL) -> Void

    // MARK: Shared logic

    private func makeWebView(context: Context) -> WKWebView {
        let userContent = WKUserContentController()
        let scrollScript = WKUserScript(
            source: """
            (function() {
              var last = false;
              window.addEventListener('scroll', function() {
                var s = window.scrollY > 0;
                if (s !== last) {
                  last = s;
                  window.webkit.messageHandlers.scroll.postMessage(s);
                }
              }, { passive: true });
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        userContent.addUserScript(scrollScript)
        userContent.add(context.coordinator, name: "scroll")
        context.coordinator.contentController = userContent

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContent
        // Private windows get a non-persistent store: nothing is written to disk.
        configuration.websiteDataStore = session.dataStore

        #if os(macOS)
        let webView = JXWebView(frame: .zero, configuration: configuration)
        #else
        let webView = WKWebView(frame: .zero, configuration: configuration)
        #endif
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.pageZoom = CGFloat(store.zoom)
        store.webView = webView
        context.coordinator.lastLoaded = url
        context.coordinator.applyBlocking(config: config)
        webView.load(URLRequest(url: url))
        return webView
    }

    private func updateWebView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applyBlocking(config: config)
        // A hidden web view lets WebKit pause rendering for background tabs.
        webView.isHidden = !isVisible
        webView.allowsBackForwardNavigationGestures = config.navActions
        webView.allowsLinkPreview = config.linkPreviews
        #if os(macOS)
        webView.allowsMagnification = config.magnification
        #endif
        // Only load when the address bar changed, not after link taps
        if context.coordinator.lastLoaded != url {
            context.coordinator.lastLoaded = url
            webView.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    // MARK: Platform entry points

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateNSView(_ nsView: WKWebView, context: Context) { updateWebView(nsView, context: context) }
    #else
    func makeUIView(context: Context) -> WKWebView { makeWebView(context: context) }
    func updateUIView(_ uiView: WKWebView, context: Context) { updateWebView(uiView, context: context) }
    #endif

    // MARK: Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
        var parent: BrowserWebView
        var lastLoaded: URL?
        var contentController: WKUserContentController?

        private var appliedBlockKey = ""
        private var lastPopupDate = Date.distantPast

        private struct ActiveDownload {
            let id: UUID
            let destination: URL
            let observation: NSKeyValueObservation?
        }
        private var activeDownloads: [ObjectIdentifier: ActiveDownload] = [:]

        init(_ parent: BrowserWebView) { self.parent = parent }

        // MARK: Site blocking (content rule list)

        /// Installs a content rule list that blocks every request to the blocked
        /// domains. Only active while Advanced Data Protection is on.
        func applyBlocking(config: Config) {
            let domains = config.AdvancedDataProtection ? config.websiteBlacklist : []
            let key = domains.compactMap { BlockList.normalize($0) }.sorted().joined(separator: ",")
            guard key != appliedBlockKey else { return }
            appliedBlockKey = key

            Task { [weak self] in
                let list = await ContentBlocker.shared.ruleList(for: domains)
                guard let self, self.appliedBlockKey == key, let controller = self.contentController else { return }
                controller.removeAllContentRuleLists()
                if let list { controller.add(list) }
            }
        }

        // MARK: Scroll messages

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            if message.name == "scroll", let scrolled = message.body as? Bool {
                parent.store.isScrolled = scrolled
            }
        }

        // MARK: Navigation policy

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     preferences: WKWebpagePreferences,
                     decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            // Blocked websites (Advanced Data Protection)
            let config = parent.config
            if config.AdvancedDataProtection,
               BlockList.isBlocked(host: navigationAction.request.url?.host, domains: config.websiteBlacklist) {
                if navigationAction.targetFrame?.isMainFrame ?? true {
                    let host = navigationAction.request.url?.host ?? "this site"
                    parent.store.loadError = LoadError(
                        title: "Website Blocked",
                        message: "“\(host)” is on your blocked websites list.",
                        symbol: "nosign",
                        url: nil,
                        canRetry: false
                    )
                }
                decisionHandler(.cancel, preferences)
                return
            }

            #if os(iOS)
            // "Request Desktop Site" toggle
            preferences.preferredContentMode = parent.store.requestDesktopSite ? .desktop : .mobile
            #endif

            #if os(macOS)
            // ⌘-click or middle-click on a link opens a new tab
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               navigationAction.modifierFlags.contains(.command) || navigationAction.buttonNumber == 2 {
                parent.onOpenInNewTab(url)
                decisionHandler(.cancel, preferences)
                return
            }
            #endif

            // <a download> links
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download, preferences)
                return
            }
            decisionHandler(.allow, preferences)
        }

        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            guard navigationResponse.isForMainFrame else {
                decisionHandler(.allow)
                return
            }

            // Content-Disposition: attachment => download
            if let http = navigationResponse.response as? HTTPURLResponse,
               let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
               disposition.lowercased().hasPrefix("attachment") {
                decisionHandler(.download)
                return
            }

            // Anything WebKit can't display (zip, dmg, ...) => download
            decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
        }

        // MARK: Navigation lifecycle

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.store.loadError = nil
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            parent.store.isScrolled = false
            parent.store.tlsInfo = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let current = webView.url {
                lastLoaded = current
                parent.url = current
                parent.urlString = current.absoluteString
                // Private windows never record history
                if !parent.session.isPrivate {
                    BrowserDataStore.shared.recordVisit(url: current, title: webView.title)
                }
            }
            parent.htmlTitle = webView.title
            parent.store.tlsInfo = tlsInfo(for: webView)

            let js = """
            (function() {
              var rels = ['icon', 'shortcut icon', 'apple-touch-icon', 'apple-touch-icon-precomposed', 'logo'];
              var links = document.getElementsByTagName('link');
              for (var r = 0; r < rels.length; r++) {
                for (var i = 0; i < links.length; i++) {
                  var rel = (links[i].getAttribute('rel') || '').toLowerCase().trim();
                  if (rel !== rels[r]) continue;
                  if (links[i].href) return links[i].href;
                  var src = links[i].getAttribute('src');
                  if (src) return new URL(src, document.baseURI).href;
                }
              }
              return location.origin + '/favicon.ico';
            })();
            """
            webView.evaluateJavaScript(js) { [weak self] result, _ in
                guard let s = result as? String else { return }
                DispatchQueue.main.async { self?.parent.faviconURL = URL(string: s) }
            }
        }

        /// Reads the certificate WebKit negotiated for the current https page.
        /// WebKit already refuses pages with bad certificates, so this never re-evaluates
        /// trust (that call can block the main thread on network revocation checks).
        private func tlsInfo(for webView: WKWebView) -> TLSInfo? {
            guard webView.url?.scheme?.lowercased() == "https",
                  let trust = webView.serverTrust else { return nil }

            let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []

            func summary(_ certificate: SecCertificate?) -> String? {
                guard let certificate else { return nil }
                return SecCertificateCopySubjectSummary(certificate) as String?
            }

            return TLSInfo(
                isValid: true,
                subject: summary(chain.first),
                issuer: summary(chain.dropFirst().first),
                failureReason: nil
            )
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            handleFailure(error, webView: webView)
        }

        func webView(_ webView: WKWebView,
                     didFail navigation: WKNavigation!,
                     withError error: Error) {
            handleFailure(error, webView: webView)
        }

        private func handleFailure(_ error: Error, webView: WKWebView) {
            let ns = error as NSError
            let failingURL = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
            if let loadError = LoadError.make(from: error, url: failingURL) {
                parent.store.loadError = loadError
                parent.store.isScrolled = false
            }
        }

        // MARK: Downloads (bridging from navigation)

        func webView(_ webView: WKWebView,
                     navigationAction: WKNavigationAction,
                     didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView,
                     navigationResponse: WKNavigationResponse,
                     didBecome download: WKDownload) {
            download.delegate = self
        }

        // MARK: WKDownloadDelegate

        func download(_ download: WKDownload,
                      decideDestinationUsing response: URLResponse,
                      suggestedFilename: String,
                      completionHandler: @escaping (URL?) -> Void) {
            let destination = Self.uniqueURL(directory: Self.downloadDirectory(), filename: suggestedFilename)
            let id = UUID()

            let observation = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
                let fraction: Double? = progress.isIndeterminate ? nil : progress.fractionCompleted
                DispatchQueue.main.async {
                    self?.parent.store.updateDownloadProgress(id: id, fraction: fraction)
                }
            }

            activeDownloads[ObjectIdentifier(download)] = ActiveDownload(
                id: id,
                destination: destination,
                observation: observation
            )
            parent.store.beginDownload(id: id, name: destination.lastPathComponent)
            completionHandler(destination)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let item = activeDownloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
            item.observation?.invalidate()
            parent.store.finishDownload(id: item.id, fileURL: item.destination)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            guard let item = activeDownloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
            item.observation?.invalidate()
            parent.store.failDownload(id: item.id, message: error.localizedDescription)
        }

        private static func downloadDirectory() -> URL {
            #if os(macOS)
            // With the "Downloads Folder" sandbox entitlement this is ~/Downloads,
            // otherwise it's the app container's Downloads folder.
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            #else
            // iOS: stage in a temp folder; the banner's Share button saves it to Files.
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Downloads", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
            #endif
        }

        /// "file.zip" -> "file (1).zip" if it already exists (WKDownload fails on existing files).
        private static func uniqueURL(directory: URL, filename: String) -> URL {
            var name = (filename as NSString).lastPathComponent
            if name.isEmpty { name = "download" }
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension

            var candidate = directory.appendingPathComponent(name)
            var counter = 1
            while FileManager.default.fileExists(atPath: candidate.path) {
                let newName = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
                candidate = directory.appendingPathComponent(newName)
                counter += 1
            }
            return candidate
        }

        // MARK: WKUIDelegate: new tabs

        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard let url = navigationAction.request.url,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }

            // Basic popup throttle so a page can't spam tabs
            let now = Date()
            guard now.timeIntervalSince(lastPopupDate) > 0.5 else { return nil }
            lastPopupDate = now

            parent.onOpenInNewTab(url)
            return nil // we open our own tab instead of a WKWebView popup
        }

        // MARK: WKUIDelegate: JavaScript dialogs

        private func dialogTitle(for frame: WKFrameInfo) -> String {
            if let host = frame.request.url?.host, !host.isEmpty { return "\(host) says" }
            return "This page says"
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping () -> Void) {
            let dialog = JSDialog(kind: .alert, title: dialogTitle(for: frame), message: message)
            parent.store.presentDialog(dialog) { _, _ in
                completionHandler()
            }
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (Bool) -> Void) {
            let dialog = JSDialog(kind: .confirm, title: dialogTitle(for: frame), message: message)
            parent.store.presentDialog(dialog) { confirmed, _ in
                completionHandler(confirmed)
            }
        }

        func webView(_ webView: WKWebView,
                     runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            let dialog = JSDialog(kind: .prompt(defaultText: defaultText ?? ""),
                                  title: dialogTitle(for: frame),
                                  message: prompt)
            parent.store.presentDialog(dialog) { confirmed, text in
                completionHandler(confirmed ? (text ?? "") : nil)
            }
        }

        // MARK: WKUIDelegate: link context menu (iOS / iPadOS)

        #if os(iOS)
        func webView(_ webView: WKWebView,
                     contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo,
                     completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            guard let url = elementInfo.linkURL,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
                completionHandler(nil)
                return
            }
            let configuration = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
                let openInNewTab = UIAction(
                    title: "Open in New Tab",
                    image: UIImage(systemName: "plus.square.on.square")
                ) { _ in
                    self?.parent.onOpenInNewTab(url)
                }
                var children: [UIMenuElement] = [openInNewTab]
                children.append(contentsOf: suggested)
                return UIMenu(children: children)
            }
            completionHandler(configuration)
        }
        #endif

        // MARK: WKUIDelegate: file upload (macOS only; iOS handles <input type=file> itself)

        #if os(macOS)
        func webView(_ webView: WKWebView,
                     runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.begin { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
        }
        #endif
    }
}

#if os(macOS)
/// WKWebView that relabels the "Open ... in New Window" context-menu items as tabs.
/// Choosing them still goes through createWebViewWith, which opens a tab.
final class JXWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        for item in menu.items {
            switch item.identifier?.rawValue {
            case "WKMenuItemIdentifierOpenLinkInNewWindow":
                item.title = "Open Link in New Tab"
            case "WKMenuItemIdentifierOpenImageInNewWindow":
                item.title = "Open Image in New Tab"
            default:
                break
            }
        }
    }
}
#endif
