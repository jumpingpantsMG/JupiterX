//
//  TabHandler.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/17/26.
//

import SwiftUI

struct BrowserTab: Identifiable, Hashable, Codable {
    let id: UUID
    var title: String
    var urlString: String = "StartPage://"
    var htmlTitle: String? = nil
    var faviconURL: URL? = nil

    init(id: UUID = UUID(), title: String, urlString: String = "StartPage://", htmlTitle: String? = nil) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.htmlTitle = htmlTitle
    }
}

extension BrowserTab {
    var displayTitle: String {
        if let t = htmlTitle, !t.isEmpty { return t }
        return isStartPage ? "New Tab" : urlString
    }
}
extension BrowserTab {
    var isStartPage: Bool { urlString.lowercased() == "startpage://" }
}

// MARK: - Session persistence

/// The open tabs, saved to UserDefaults and restored on launch. Never used by private windows.
struct TabSession: Codable {
    var tabs: [BrowserTab]
    var selectedID: UUID?

    private static let key = "TabSession"

    static func fresh() -> TabSession {
        let first = BrowserTab(title: "New Tab")
        return TabSession(tabs: [first], selectedID: first.id)
    }

    static func load() -> TabSession {
        if let data = UserDefaults.standard.data(forKey: key),
           let session = try? JSONDecoder().decode(TabSession.self, from: data),
           !session.tabs.isEmpty {
            return session
        }
        return fresh()
    }

    static func save(tabs: [BrowserTab], selectedID: UUID?) {
        let session = TabSession(tabs: tabs, selectedID: selectedID)
        if let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

private struct ClosedTab {
    let tab: BrowserTab
    let index: Int
}

// MARK: - TabHandler

struct TabHandler: View {
    let isPrivate: Bool
    /// iOS: closes the private-browsing cover.
    let onClose: (() -> Void)?

    @State private var tabs: [BrowserTab]
    @State private var selectedTabID: BrowserTab.ID?
    /// Tabs whose web view has been created. Restored tabs only load when first selected.
    @State private var loadedTabIDs: Set<UUID>
    @State private var closedTabs: [ClosedTab] = []
    @State private var browsingSession: BrowsingSession
    @State private var config = Config.load()
    @State private var showSettings = false
    @State private var showClearData = false
    @State private var librarySection: LibrarySection = .bookmarks
    @State private var saveTask: Task<Void, Never>?
    #if os(macOS)
    @State private var columnVisibility: NavigationSplitViewVisibility = .detailOnly
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var isLibraryPresented = false
    @State private var showPrivateCover = false
    #endif

    init(isPrivate: Bool = false, onClose: (() -> Void)? = nil) {
        self.isPrivate = isPrivate
        self.onClose = onClose

        // Private windows start empty and never restore or save tabs.
        let tabSession = isPrivate ? TabSession.fresh() : TabSession.load()
        let selected = tabSession.tabs.first(where: { $0.id == tabSession.selectedID })?.id ?? tabSession.tabs[0].id
        _tabs = State(initialValue: tabSession.tabs)
        _selectedTabID = State<UUID?>(initialValue: selected)
        _loadedTabIDs = State(initialValue: [selected])
        _browsingSession = State(initialValue: BrowsingSession(isPrivate: isPrivate))
    }

    private var selectedTab: BrowserTab? {
        tabs.first(where: { $0.id == selectedTabID }) ?? tabs.first
    }

    /// With several windows open, menu commands only go to the key window.
    private var isWindowKey: Bool {
        #if os(macOS)
        return controlActiveState == .key
        #else
        return true
        #endif
    }

    private func whenKey(_ action: () -> Void) {
        if isWindowKey { action() }
    }

    var body: some View {
        rootContainer
            .environment(\.browsingSession, browsingSession)
            .preferredColorScheme(isPrivate ? ColorScheme.dark : nil)
            .tint(isPrivate ? Color.purple : nil)
            .sheet(isPresented: $showSettings) { ConfigView(config: $config) }
            .sheet(isPresented: $showClearData) { ClearBrowsingDataView() }
            .onAppear {
                if let id = selectedTab?.id { loadedTabIDs.insert(id) }
            }
            .onChange(of: selectedTabID) { _, newValue in
                if let newValue { loadedTabIDs.insert(newValue) }
                saveSession()
            }
            .onChange(of: tabs) { _, _ in saveSession() }
            .onCommand(.browserNewTab) { whenKey { addTab() } }
            .onCommand(.browserCloseTab) {
                whenKey { if let tab = selectedTab { close(tab) } }
            }
            .onCommand(.browserReopenTab) { whenKey { reopenClosedTab() } }
            .onCommand(.browserNextTab) { whenKey { cycleTab(1) } }
            .onCommand(.browserPreviousTab) { whenKey { cycleTab(-1) } }
            .onCommand(.browserOpenSettings) { whenKey { showSettings = true } }
            .onCommand(.browserClearData) { whenKey { showClearData = true } }
            .onCommand(.browserToggleSidebar) { whenKey { toggleLibrary() } }
            .onCommand(.browserShowHistory) { whenKey { showLibrary(.history) } }
            .onCommand(.browserShowBookmarks) { whenKey { showLibrary(.bookmarks) } }
    }

    // MARK: - Layout

    @ViewBuilder
    private var rootContainer: some View {
        #if os(macOS)
        NavigationSplitView(columnVisibility: $columnVisibility) {
            Group {
                if columnVisibility != .detailOnly {
                    Sidebar(
                        section: $librarySection,
                        onOpen: { url in navigateCurrentTab(to: url) },
                        onOpenInNewTab: { url in addTab(opening: url) }
                    )
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            browserArea
        }
        #else
        NavigationStack {
            browserArea
        }
        .fullScreenCover(isPresented: $showPrivateCover) {
            TabHandler(isPrivate: true, onClose: { showPrivateCover = false })
        }
        .sheet(isPresented: $isLibraryPresented) {
            NavigationStack {
                Sidebar(
                    section: $librarySection,
                    onOpen: { url in
                        isLibraryPresented = false
                        navigateCurrentTab(to: url)
                    },
                    onOpenInNewTab: { url in
                        isLibraryPresented = false
                        addTab(opening: url)
                    }
                )
                .navigationTitle("Library")
                .inlineNavigationTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { isLibraryPresented = false }
                    }
                }
            }
        }
        #endif
    }

    private var browserArea: some View {
        VStack(spacing: 0) {
            tabStrip

            Divider()

            // Keep loaded tabs alive and only show the selected one,
            // so switching tabs doesn't reload pages.
            ZStack {
                ForEach(tabs) { tab in
                    if loadedTabIDs.contains(tab.id) {
                        let isSelected = tab.id == selectedTab?.id
                        content(for: tab, isSelected: isSelected)
                            .opacity(isSelected ? 1 : 0)
                            .allowsHitTesting(isSelected)
                            .accessibilityHidden(!isSelected)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(currentTitle)
        .inlineNavigationTitle()
        .toolbar {
            #if os(iOS)
            ToolbarItemGroup(placement: .topBarLeading) {
                Button("Library", systemImage: "book") { showLibrary(.bookmarks) }
                if isPrivate {
                    Button("Done") { onClose?() }
                }
            }
            #endif
            ToolbarItemGroup(placement: .primaryAction) {
                #if os(macOS)
                if !isPrivate {
                    Button("New Private Window", systemImage: "eyeglasses") {
                        openWindow(id: "private")
                    }
                    .help("New Private Window (⇧⌘N)")
                }
                #else
                if !isPrivate {
                    Button("Private Window", systemImage: "eyeglasses") { showPrivateCover = true }
                }
                #endif
                Button("Settings", systemImage: "gearshape") { showSettings = true }
                    .help("Settings (⌘,)")
            }
        }
    }

    // MARK: - Tab strip

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if isPrivate {
                    PrivateBadge()
                }

                ForEach(tabs) { tab in
                    TabChip(
                        title: tab.displayTitle,
                        // Remote favicons are cached on disk, so private windows skip them.
                        faviconURL: (isPrivate || tab.isStartPage) ? nil : tab.faviconURL,
                        isActive: tab.id == selectedTab?.id,
                        onClose: { close(tab) }
                    )
                    .onTapGesture { selectedTabID = tab.id }
                }

                PlusButton { addTab() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
    }

    /// Navigation title logic:
    /// If the selected tab is on the start page or its title is "New Tab",
    /// return an empty string to avoid showing placeholder titles.
    /// Otherwise, prefer the htmlTitle if available, then fall back to the urlString.
    private var currentTitle: String {
        guard let tab = selectedTab else { return isPrivate ? "Private Browsing" : "" }
        if tab.isStartPage || tab.htmlTitle == "New Tab" {
            return isPrivate ? "Private Browsing" : ""
        }
        return tab.htmlTitle ?? tab.urlString
    }

    @ViewBuilder
    private func content(for tab: BrowserTab, isSelected: Bool) -> some View {
        if let idx = tabs.firstIndex(where: { $0.id == tab.id }) {
            ContentView(
                urlString: $tabs[idx].urlString,
                htmlTitle: $tabs[idx].htmlTitle,
                faviconURL: $tabs[idx].faviconURL,
                config: config,
                isActive: isSelected && isWindowKey,
                isVisible: isSelected,
                onOpenNewTab: { url in addTab(opening: url) }
            )
            .id(tab.id) // separate state per tab
        }
    }

    // MARK: - Tab actions

    private func addTab(opening url: URL? = nil) {
        var new = BrowserTab(title: "New Tab")
        if let url { new.urlString = url.absoluteString }
        tabs.append(new)
        selectedTabID = new.id
    }

    private func cycleTab(_ step: Int) {
        guard let current = selectedTab,
              let idx = tabs.firstIndex(where: { $0.id == current.id }) else { return }
        let next = (idx + step + tabs.count) % tabs.count
        selectedTabID = tabs[next].id
    }

    private func close(_ tab: BrowserTab) {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let closingIsSelected = (tab.id == selectedTabID)

        // Remember it for ⇧⌘T (blank tabs aren't worth reopening)
        if !tab.isStartPage {
            closedTabs.append(ClosedTab(tab: tab, index: idx))
            if closedTabs.count > 25 { closedTabs.removeFirst() }
        }

        tabs.remove(at: idx)
        loadedTabIDs.remove(tab.id)

        if tabs.isEmpty {
            let start = BrowserTab(title: "New Tab")
            tabs = [start]
            selectedTabID = start.id
        } else if closingIsSelected {
            let newIndex = max(0, idx - 1)
            selectedTabID = tabs[min(newIndex, tabs.count - 1)].id
        }
    }

    private func reopenClosedTab() {
        guard let closed = closedTabs.popLast() else { return }
        // Replace the lone blank tab that appears after closing the last one
        if tabs.count == 1, tabs[0].isStartPage {
            tabs.removeAll()
        }
        tabs.insert(closed.tab, at: min(closed.index, tabs.count))
        selectedTabID = closed.tab.id
    }

    /// Debounced so typing in the address bar doesn't write to disk on every keystroke.
    private func saveSession() {
        guard !isPrivate else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            TabSession.save(tabs: tabs, selectedID: selectedTabID)
        }
    }

    // MARK: - Library (bookmarks + history)

    private func navigateCurrentTab(to url: URL) {
        NotificationCenter.default.post(
            name: .browserNavigate,
            object: nil,
            userInfo: ["url": url.absoluteString, "session": browsingSession.id]
        )
    }

    private func showLibrary(_ section: LibrarySection) {
        librarySection = section
        #if os(macOS)
        columnVisibility = .all
        #else
        isLibraryPresented = true
        #endif
    }

    private func toggleLibrary() {
        #if os(macOS)
        columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
        #else
        isLibraryPresented = true
        #endif
    }
}

// MARK: - Private badge

private struct PrivateBadge: View {
    var body: some View {
        Label("Private", systemImage: "eyeglasses")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.purple.opacity(0.25)))
            .foregroundStyle(Color.purple)
    }
}

// MARK: - New tab button

private struct PlusButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.12 : 0.05))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("New Tab (⌘T)")
        .accessibilityLabel("New Tab")
    }
}

// MARK: - Tab chip

private struct TabChip: View {
    let title: String
    let faviconURL: URL?
    let isActive: Bool
    let onClose: () -> Void

    @State private var hovering = false

    private var showsClose: Bool {
        #if os(macOS)
        return isActive || hovering
        #else
        return true
        #endif
    }

    private var background: Color {
        if isActive { return .chipActiveBackground }
        #if os(macOS)
        return hovering ? Color.primary.opacity(0.07) : Color.clear
        #else
        return .chipInactiveBackground
        #endif
    }

    private var borderColor: Color {
        #if os(macOS)
        return isActive ? Color.primary.opacity(0.15) : Color.clear
        #else
        return isActive ? Color.accentColor.opacity(0.6) : Color.clear
        #endif
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let faviconURL {
                    AsyncImage(url: faviconURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFit()
                        } else {
                            Image(systemName: "globe").foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Image(systemName: "globe").foregroundStyle(.secondary)
                }
            }
            .frame(width: 14, height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 3))

            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .padding(4)
                    .background(Circle().fill(Color.primary.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .opacity(showsClose ? 1 : 0)
            .allowsHitTesting(showsClose)
            .accessibilityLabel("Close Tab")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .macTabWidth()
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

private extension View {
    /// On macOS, give tabs a consistent width range like a native tab bar.
    @ViewBuilder func macTabWidth() -> some View {
        #if os(macOS)
        self.frame(minWidth: 120, idealWidth: 180, maxWidth: 200)
        #else
        self
        #endif
    }
}

#Preview {
    TabHandler()
}
