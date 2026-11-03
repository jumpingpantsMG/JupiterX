//
//  ContentView.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/2/26.
//

import SwiftUI
import WebKit

struct ContentView: View {
    // Binding for the URL string passed from outside
    @Binding var urlString: String

    // Binding for the HTML title extracted from the loaded webpage
    @Binding var htmlTitle: String?

    // Binding for the page icon (favicon / logo) extracted from the loaded webpage
    @Binding var faviconURL: URL?

    let config: Config

    /// Only the visible tab reacts to menu commands / keyboard shortcuts.
    var isActive: Bool = true

    @State private var url: URL?
    @State private var isReachable = false
    @State private var isRefreshing = false
    @State private var StartPageVisible = true
    @State private var isWebsiteSafeAndSecure = true
    @State private var UnsafnessLevel = 0
    @StateObject private var store = WebViewStore()
    @State private var retries = 0
    @State private var isEditing = false
    @State private var isResolving = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            addressBar

            Divider()

            if isReachable && !StartPageVisible {
                BrowserWebView(
                    url: Binding<URL>(
                        get: { url ?? URL(string: "about:blank")! },
                        set: { url = $0 }
                    ),
                    urlString: $urlString,
                    store: store,
                    htmlTitle: $htmlTitle,
                    faviconURL: $faviconURL,
                    config: config
                )
                .ignoresSafeArea(edges: .bottom)
            } else if StartPageVisible {
                StartPage { selectedURL in
                    urlString = selectedURL
                    Task { await checkAvailability() }
                }
            } else {
                ContentUnavailableView("Enter a valid URL", systemImage: "link")
            }
        }
        .task {
            await checkAvailability()
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserReload)) { _ in
            guard isActive else { return }
            Task { await Refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserBack)) { _ in
            guard isActive else { return }
            store.webView?.goBack()
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserForward)) { _ in
            guard isActive else { return }
            store.webView?.goForward()
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserFocusAddress)) { _ in
            guard isActive else { return }
            addressFocused = true
        }
        .popup(isPresented: Binding<Bool>(
            get: { !isWebsiteSafeAndSecure },
            set: { newValue in isWebsiteSafeAndSecure = !newValue }
        )) {
            Popup(
                isPresented: Binding<Bool>(
                    get: { !isWebsiteSafeAndSecure },
                    set: { newValue in isWebsiteSafeAndSecure = !newValue }
                ),
                title: "Connection Safety",
                message: "This site \(UnsafnessLevel > 2 ? "is" : "may be") unsafe (level: \(UnsafnessLevel)).",
                systemImage: "exclamationmark.triangle",
                primaryButtonTitle: UnsafnessLevel > 2 ? "Ignore" : "OK",
                primaryButtonRole: .none,
                accentColor: UnsafnessLevel > 2 ? .red : .orange,
                placement: .center,
                primaryButtonAction: { },
                secondaryButtonTitle: "Dismiss",
                secondaryButtonRole: .cancel,
                secondaryButtonAction: { }
            )
        }
        .safeAreaInset(edge: .bottom, alignment: .trailing) {
            if store.isScrolled {
                Image(systemName: "arrow.up")
                    .font(.system(size: 36))
                    .frame(width: 60, height: 60)
#if !os(visionOS)
                    .glassEffect(.regular.interactive())
#endif
                    .padding()
                    .onTapGesture {
                        store.scrollToTop()
                    }
            }
        }
    }

    // MARK: - Address bar

    private var addressIcon: String {
        if StartPageVisible || !isReachable { return "magnifyingglass" }
        if urlString.hasPrefix("https://") { return "lock.fill" }
        if urlString.hasPrefix("http://") { return "lock.open" }
        return "magnifyingglass"
    }

    private var addressBar: some View {
        HStack(spacing: 6) {
            ToolbarIconButton(symbol: "chevron.left", help: "Back (⌘[)", enabled: store.canGoBack) {
                store.webView?.goBack()
            }
            ToolbarIconButton(symbol: "chevron.right", help: "Forward (⌘])", enabled: store.canGoForward) {
                store.webView?.goForward()
            }
            ToolbarIconButton(symbol: "arrow.clockwise", help: "Reload (⌘R)") {
                Task { await Refresh() }
            }

            HStack(spacing: 8) {
                Image(systemName: addressIcon)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                TextField("Search or enter website name", text: $urlString)
                    .textFieldStyle(.plain)
                    .focused($addressFocused)
                    .submitLabel(.go)
                    .autocorrectionDisabled()
                    .urlFieldBehavior()
                    .onSubmit {
                        Task {
                            isEditing = false
                            await checkAvailability()
                        }
                    }

                if !urlString.isEmpty {
                    Button {
                        urlString = ""
                        isEditing = true
                        addressFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        addressFocused ? Color.accentColor.opacity(0.7) : Color.primary.opacity(0.08),
                        lineWidth: addressFocused ? 2 : 1
                    )
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) {
            if store.progress < 1.0 {
                ProgressView(value: store.progress)
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }
        }
    }

    // MARK: - Logic

    @MainActor func Refresh() async {
        guard !isRefreshing else { return } // prevent double-tap
        isRefreshing = true
        defer { isRefreshing = false }

        if isReachable, !StartPageVisible, let webView = store.webView {
            webView.reload()
        } else {
            await checkAvailability()
        }
    }

    @MainActor func checkAvailability() async {
        // Prevent overlapping resolutions
        if isResolving { return }
        isResolving = true
        defer { isResolving = false }

        // Capture the latest user input and allow SwiftUI to commit pending binding updates
        var input = urlString
        await Task.yield()
        input = urlString
        print("[checkAvailability] input:", input)

        // Treat startpage command only when user explicitly typed/submitted it
        if input.lowercased() == "startpage://" && isEditing == true {
            StartPageVisible = true
            urlString = ""
            retries = 0
            return
        }

        // Resolve to a final URL (https/http/search)
        let resolvedURL = await URLDetector.URLorSearchAsync(input: input)
        let resolvedString = resolvedURL.absoluteString

        // Commit to state
        urlString = resolvedString
        url = resolvedURL
        StartPageVisible = (resolvedString.lowercased() == "startpage://")

        // If StartPage, stop here
        if StartPageVisible {
            retries = 0
            return
        }

        // Reachability + safety checks on the resolved URL
        isReachable = await Reachability.checkURL(resolvedString)
        (isWebsiteSafeAndSecure, UnsafnessLevel) = await ConnectionIsSafe.check(
            url: resolvedURL,
            advancedDataProtection: config.AdvancedDataProtection
        )

        if isReachable {
            StartPageVisible = false
            retries = 0
        } else {
            retries += 1
            if retries < 3 {
                Task { await checkAvailability() }
            } else {
                retries = 0
            }
        }
    }
}

// MARK: - Toolbar icon button with hover highlight

private struct ToolbarIconButton: View {
    let symbol: String
    let help: String
    var enabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(hovering && enabled ? 0.10 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }
}

#Preview {
    ContentView(
        urlString: .constant("StartPage://"),
        htmlTitle: .constant(nil),
        faviconURL: .constant(nil),
        config: Config()
    )
}

// MARK: - BrowserWebView (iOS + macOS)

/// Wrapper around WKWebView for both UIKit and AppKit. The Coordinator is the
/// navigation delegate (title, icon, address bar sync) and receives scroll
/// messages from the page.
struct BrowserWebView: PlatformRepresentable {
    @Binding var url: URL
    @Binding var urlString: String
    @ObservedObject var store: WebViewStore
    @Binding var htmlTitle: String?
    @Binding var faviconURL: URL?
    let config: Config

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

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = userContent

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        store.webView = webView
        context.coordinator.lastLoaded = url
        webView.load(URLRequest(url: url))
        return webView
    }

    private func updateWebView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        webView.allowsBackForwardNavigationGestures = config.navActions
        webView.allowsLinkPreview = config.linkPreviews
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

    class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: BrowserWebView
        var lastLoaded: URL?
        init(_ parent: BrowserWebView) { self.parent = parent }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            if message.name == "scroll", let scrolled = message.body as? Bool {
                parent.store.isScrolled = scrolled
            }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            parent.store.isScrolled = false
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let current = webView.url {
                lastLoaded = current
                parent.url = current
                parent.urlString = current.absoluteString
            }
            parent.htmlTitle = webView.title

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
    }
}

// Scroll the page to the top (JS works on iOS and macOS)
extension WebViewStore {
    func scrollToTop() {
        webView?.evaluateJavaScript("window.scrollTo({ top: 0, behavior: 'smooth' });")
    }
}
