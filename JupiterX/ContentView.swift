//
//  ContentView.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/2/26.
//

import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#endif

struct ContentView: View {
    // Binding for the URL string passed from outside
    @Binding var urlString: String

    // Binding for the HTML title extracted from the loaded webpage
    @Binding var htmlTitle: String?

    // Binding for the page icon (favicon / logo) extracted from the loaded webpage
    @Binding var faviconURL: URL?

    let config: Config

    /// Only the visible tab in the key window reacts to menu commands / keyboard shortcuts.
    var isActive: Bool = true

    /// False while this tab is in the background, so WebKit can stop rendering it.
    var isVisible: Bool = true

    /// Called when a page wants to open a link in a new tab.
    var onOpenNewTab: (URL) -> Void = { _ in }

    @Environment(\.browsingSession) private var session

    @State private var url: URL?
    @State private var StartPageVisible = true
    @State private var isWebsiteSafeAndSecure = true
    @State private var UnsafnessLevel = 0
    @StateObject private var store = WebViewStore()
    @ObservedObject private var data = BrowserDataStore.shared
    @State private var isEditing = false
    @State private var isResolving = false
    @State private var promptText = ""
    @State private var showConnectionInfo = false
    @FocusState private var addressFocused: Bool

    // Find in page
    @State private var showFind = false
    @State private var findQuery = ""
    @FocusState private var findFocused: Bool

    // Address bar suggestions
    @State private var showSuggestions = false
    @State private var selectedSuggestion: Int?

    /// Left inset so the suggestion list lines up under the address pill.
    private let suggestionLeading: CGFloat = 118

    var body: some View {
        VStack(spacing: 0) {
            addressBar

            Divider()

            if showFind {
                findBar
                Divider()
            }

            contentArea
                .overlay(alignment: .top) { downloadBanners }
                .overlay(alignment: .top) { suggestionsOverlay }
        }
        .task {
            await checkAvailability()
        }
        // Navigation commands
        .onCommand(.browserReload) {
            guard isActive else { return }
            Task { await Refresh() }
        }
        .onCommand(.browserBack) {
            guard isActive else { return }
            store.webView?.goBack()
        }
        .onCommand(.browserForward) {
            guard isActive else { return }
            store.webView?.goForward()
        }
        .onCommand(.browserFocusAddress) {
            guard isActive else { return }
            addressFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .browserNavigate)) { note in
            guard isActive,
                  (note.userInfo?["session"] as? UUID) == session.id,
                  let target = note.userInfo?["url"] as? String else { return }
            navigate(to: target)
        }
        // Find, zoom, bookmarks
        .onCommand(.browserFindInPage) {
            guard isActive else { return }
            openFind()
        }
        .onCommand(.browserFindNext) {
            guard isActive, showFind else { return }
            store.find(findQuery)
        }
        .onCommand(.browserFindPrevious) {
            guard isActive, showFind else { return }
            store.find(findQuery, backwards: true)
        }
        .onCommand(.browserZoomIn) {
            guard isActive else { return }
            store.zoomIn()
        }
        .onCommand(.browserZoomOut) {
            guard isActive else { return }
            store.zoomOut()
        }
        .onCommand(.browserZoomReset) {
            guard isActive else { return }
            store.resetZoom()
        }
        .onCommand(.browserAddBookmark) {
            guard isActive else { return }
            toggleBookmark()
        }
        // Address bar suggestions
        .onChange(of: urlString) { _, newValue in
            guard addressFocused else { return }
            showSuggestions = !newValue.trimmingCharacters(in: .whitespaces).isEmpty
            selectedSuggestion = nil
        }
        .onChange(of: addressFocused) { _, focused in
            guard !focused else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(250))
                if !addressFocused { showSuggestions = false }
            }
        }
        // JavaScript alert / confirm / prompt
        .alert(
            store.jsDialog?.title ?? "",
            isPresented: Binding<Bool>(
                get: { store.jsDialog != nil },
                set: { newValue in
                    if !newValue { store.resolveDialog(confirmed: false) }
                }
            ),
            presenting: store.jsDialog
        ) { dialog in
            if case .prompt = dialog.kind {
                TextField("", text: $promptText)
            }
            if case .alert = dialog.kind {
                Button("OK") { store.resolveDialog(confirmed: true) }
            } else {
                Button("Cancel", role: .cancel) { store.resolveDialog(confirmed: false) }
                Button("OK") { store.resolveDialog(confirmed: true, text: promptText) }
            }
        } message: { dialog in
            Text(dialog.message)
        }
        .onChange(of: store.jsDialog?.id) { _, _ in
            if case .prompt(let defaultText)? = store.jsDialog?.kind {
                promptText = defaultText
            }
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

    // MARK: - Content

    @ViewBuilder
    private var contentArea: some View {
        if StartPageVisible {
            StartPage { selectedURL in
                navigate(to: selectedURL)
            }
        } else if url != nil {
            BrowserWebView(
                url: Binding<URL>(
                    get: { url ?? URL(string: "about:blank")! },
                    set: { url = $0 }
                ),
                urlString: $urlString,
                store: store,
                htmlTitle: $htmlTitle,
                faviconURL: $faviconURL,
                config: config,
                session: session,
                isVisible: isVisible,
                onOpenInNewTab: onOpenNewTab
            )
            .ignoresSafeArea(edges: .bottom)
            .overlay {
                if let error = store.loadError {
                    errorView(error)
                }
            }
        } else {
            ContentUnavailableView("Enter a valid URL", systemImage: "link")
        }
    }

    private func errorView(_ error: LoadError) -> some View {
        ContentUnavailableView {
            Label(error.title, systemImage: error.symbol)
        } description: {
            Text(error.message)
        } actions: {
            if error.canRetry {
                Button("Try Again") { store.retry() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    @ViewBuilder
    private var downloadBanners: some View {
        if !store.downloads.isEmpty {
            VStack(spacing: 8) {
                ForEach(store.downloads) { item in
                    DownloadBanner(item: item) {
                        store.dismissDownload(id: item.id)
                    }
                }
            }
            .padding(10)
        }
    }

    // MARK: - Address bar

    private var addressIcon: String {
        if StartPageVisible { return "magnifyingglass" }
        if store.loadError != nil { return "exclamationmark.triangle.fill" }
        if store.tlsInfo?.isValid == false { return "exclamationmark.triangle.fill" }
        if urlString.hasPrefix("https://") { return "lock.fill" }
        if urlString.hasPrefix("http://") { return "lock.open" }
        return "magnifyingglass"
    }

    private var addressIconColor: Color {
        store.tlsInfo?.isValid == false ? Color.red : Color.secondary
    }

    private var isCurrentPageBookmarked: Bool {
        guard let url else { return false }
        return data.isBookmarked(url)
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
                Button {
                    showConnectionInfo.toggle()
                } label: {
                    Image(systemName: addressIcon)
                        .font(.system(size: 12))
                        .foregroundStyle(addressIconColor)
                }
                .buttonStyle(.plain)
                .disabled(StartPageVisible || url == nil)
                .help("Connection details")
                .popover(isPresented: $showConnectionInfo, arrowEdge: .bottom) {
                    ConnectionInfoView(
                        host: url?.host ?? "",
                        isHTTPS: url?.scheme?.lowercased() == "https",
                        info: store.tlsInfo,
                        isPrivate: session.isPrivate
                    )
                }

                TextField("Search or enter website name", text: $urlString)
                    .textFieldStyle(.plain)
                    .focused($addressFocused)
                    .submitLabel(.go)
                    .autocorrectionDisabled()
                    .urlFieldBehavior()
                    .onSubmit {
                        let items = suggestionItems
                        if let index = selectedSuggestion, items.indices.contains(index) {
                            navigate(to: items[index].value)
                        } else {
                            navigate(to: urlString)
                        }
                    }
                    .onKeyPress(.downArrow) { moveSelection(1) }
                    .onKeyPress(.upArrow) { moveSelection(-1) }
                    .onKeyPress(.escape) {
                        showSuggestions = false
                        selectedSuggestion = nil
                        return .handled
                    }

                if abs(store.zoom - 1.0) > 0.001 {
                    Button {
                        store.resetZoom()
                    } label: {
                        Text("\(Int((store.zoom * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Reset zoom (⌘0)")
                }

                if !StartPageVisible, url != nil {
                    Button {
                        toggleBookmark()
                    } label: {
                        Image(systemName: isCurrentPageBookmarked ? "star.fill" : "star")
                            .foregroundStyle(isCurrentPageBookmarked ? Color.yellow : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isCurrentPageBookmarked ? "Remove Bookmark (⌘D)" : "Bookmark This Page (⌘D)")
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

            #if os(iOS)
            pageMenu
            #endif
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) {
            if store.progress < 1.0 && store.loadError == nil {
                ProgressView(value: store.progress)
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            }
        }
    }

    #if os(iOS)
    /// iOS has no menu bar, so page actions live in an ellipsis menu.
    private var pageMenu: some View {
        Menu {
            Button(store.requestDesktopSite ? "Request Mobile Site" : "Request Desktop Site",
                   systemImage: "desktopcomputer") {
                store.toggleDesktopSite()
            }
            Button("Find in Page", systemImage: "magnifyingglass") { openFind() }
            Divider()
            Button("Zoom In", systemImage: "plus.magnifyingglass") { store.zoomIn() }
            Button("Zoom Out", systemImage: "minus.magnifyingglass") { store.zoomOut() }
            Button("Actual Size", systemImage: "1.magnifyingglass") { store.resetZoom() }
            Divider()
            Button(isCurrentPageBookmarked ? "Remove Bookmark" : "Add Bookmark",
                   systemImage: isCurrentPageBookmarked ? "star.slash" : "star") {
                toggleBookmark()
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16, weight: .medium))
                .frame(width: 30, height: 30)
        }
        .disabled(StartPageVisible)
    }
    #endif

    // MARK: - Find bar

    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)

            TextField("Find in page", text: $findQuery)
                .textFieldStyle(.plain)
                .focused($findFocused)
                .autocorrectionDisabled()
                .noAutocapitalization()
                .onSubmit { store.find(findQuery) }
                .onChange(of: findQuery) { _, newValue in
                    store.find(newValue)
                }
                .onKeyPress(.escape) {
                    closeFind()
                    return .handled
                }

            if store.findNotFound && !findQuery.isEmpty {
                Text("Not found")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            ToolbarIconButton(symbol: "chevron.up", help: "Previous (⇧⌘G)") {
                store.find(findQuery, backwards: true)
            }
            ToolbarIconButton(symbol: "chevron.down", help: "Next (⌘G)") {
                store.find(findQuery)
            }

            Button("Done") { closeFind() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func openFind() {
        guard !StartPageVisible else { return }
        showFind = true
        findFocused = true
    }

    private func closeFind() {
        showFind = false
        findFocused = false
        store.clearFind()
    }

    // MARK: - Suggestions

    private var suggestionItems: [Suggestion] {
        guard showSuggestions else { return [] }
        let typed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return [] }

        let looksLikeURL = typed.contains(".") && !typed.contains(" ")
        let first = Suggestion(
            kind: looksLikeURL ? .navigate : .search,
            title: looksLikeURL ? "Go to “\(typed)”" : "Search for “\(typed)”",
            subtitle: "",
            value: typed
        )
        return [first] + data.suggestions(for: typed, limit: 6).filter { $0.value != typed }
    }

    private func moveSelection(_ step: Int) -> KeyPress.Result {
        let items = suggestionItems
        guard !items.isEmpty else { return .ignored }
        let current = selectedSuggestion ?? (step > 0 ? -1 : items.count)
        selectedSuggestion = min(max(current + step, 0), items.count - 1)
        return .handled
    }

    @ViewBuilder
    private var suggestionsOverlay: some View {
        let items = suggestionItems
        if !items.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    SuggestionRow(item: item, isSelected: selectedSuggestion == index) {
                        navigate(to: item.value)
                    }
                    if index < items.count - 1 {
                        Divider().padding(.leading, 40)
                    }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            .padding(.top, 4)
            .padding(.leading, suggestionLeading)
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Logic

    private func toggleBookmark() {
        guard !StartPageVisible, let url else { return }
        data.toggleBookmark(url: url, title: htmlTitle)
    }

    /// Navigate this tab to a typed string, a suggestion, or a URL from the sidebar.
    private func navigate(to value: String) {
        showSuggestions = false
        selectedSuggestion = nil
        addressFocused = false
        isEditing = false
        urlString = value
        Task { await checkAvailability() }
    }

    @MainActor func Refresh() async {
        if store.loadError != nil {
            store.retry()
        } else if !StartPageVisible, let webView = store.webView {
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
            return
        }

        // Resolve to a final URL (https/http/search)
        let resolvedURL = await URLDetector.URLorSearchAsync(input: input)
        let resolvedString = resolvedURL.absoluteString
        let previousURL = url

        // Commit to state. The web view starts loading right away; if the load
        // fails, WebKit reports it and we show the error page.
        urlString = resolvedString
        url = resolvedURL
        StartPageVisible = (resolvedString.lowercased() == "startpage://")
        if StartPageVisible { return }

        // Pressing Return on the same URL after a failure retries it
        if previousURL == resolvedURL, store.loadError != nil {
            store.retry()
        }

        // Safety check runs alongside the page load. Levels 3, 4 and 5 (blocked site,
        // HTTP status, network failure) already get the error page, so they don't also
        // trigger the popup.
        let result = await ConnectionIsSafe.check(
            url: resolvedURL,
            advancedDataProtection: config.AdvancedDataProtection
        )
        UnsafnessLevel = result.unsafenessLevel
        isWebsiteSafeAndSecure = result.isSafe || [3, 4, 5].contains(result.unsafenessLevel)
    }
}

// MARK: - Connection info popover

private struct ConnectionInfoView: View {
    let host: String
    let isHTTPS: Bool
    let info: TLSInfo?
    let isPrivate: Bool

    private var isSecure: Bool { isHTTPS && info?.isValid != false }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: isSecure ? "lock.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isSecure ? Color.green : Color.red)
                Text(title)
                    .font(.headline)
            }

            Text(host)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Divider()

            if let info {
                row("Issued to", info.subject)
                row("Issued by", info.issuer)
                if let reason = info.failureReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            } else if !isHTTPS {
                Text("This page isn't encrypted. Anything you send could be seen by others on the network.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Certificate details aren't available yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if isPrivate {
                Divider()
                Label("Private window: cookies and history from this site aren't saved.", systemImage: "eyeglasses")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 300, alignment: .leading)
    }

    private var title: String {
        if !isHTTPS { return "Connection Not Secure" }
        return info?.isValid == false ? "Certificate Not Trusted" : "Connection Is Secure"
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .leading)
                Text(value)
                    .font(.callout)
                    .lineLimit(2)
            }
        }
    }
}

// MARK: - Suggestion row

private struct SuggestionRow: View {
    let item: Suggestion
    let isSelected: Bool
    let action: () -> Void

    @State private var hovering = false

    private var icon: String {
        switch item.kind {
        case .search: return "magnifyingglass"
        case .navigate: return "globe"
        case .bookmark: return "star.fill"
        case .history: return "clock"
        }
    }

    private var iconColor: Color {
        item.kind == .bookmark ? Color.yellow : Color.secondary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(iconColor)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor.opacity(0.22) : (hovering ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Download banner

private struct DownloadBanner: View {
    let item: DownloadStatus
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            icon

            VStack(alignment: .leading, spacing: 4) {
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                statusLine
            }

            Spacer(minLength: 8)

            actions

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }

    @ViewBuilder
    private var icon: some View {
        switch item.phase {
        case .downloading:
            Image(systemName: "arrow.down.circle")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
        case .finished:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch item.phase {
        case .downloading(let fraction):
            if let fraction {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
            } else {
                Text("Downloading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .finished:
            Text("Download complete")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if case .finished = item.phase, let fileURL = item.fileURL {
            #if os(macOS)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Open") {
                NSWorkspace.shared.open(fileURL)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            #else
            ShareLink(item: fileURL)
            #endif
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
