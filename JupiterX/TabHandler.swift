//
//  TabHandler.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/17/26.
//

import SwiftUI
import UniformTypeIdentifiers

struct BrowserTab: Identifiable, Hashable, Codable {
    let id: UUID
    var title: String
    var urlString: String = "StartPage://"
    var htmlTitle: String? = nil
    var faviconURL: URL? = nil
    var isPinned: Bool = false

    init(id: UUID = UUID(),
         title: String,
         urlString: String = "StartPage://",
         htmlTitle: String? = nil,
         isPinned: Bool = false) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.htmlTitle = htmlTitle
        self.isPinned = isPinned
    }

    // Custom decoding so sessions saved before pinned tabs existed still load.
    enum CodingKeys: String, CodingKey {
        case id, title, urlString, htmlTitle, faviconURL, isPinned
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "New Tab"
        urlString = try c.decodeIfPresent(String.self, forKey: .urlString) ?? "StartPage://"
        htmlTitle = try c.decodeIfPresent(String.self, forKey: .htmlTitle)
        faviconURL = try c.decodeIfPresent(URL.self, forKey: .faviconURL)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}

extension BrowserTab {
    /// The start page URL gets lowercased once it's resolved, so compare case-insensitively.
    var isStartPage: Bool { urlString.lowercased() == "startpage://" }

    var displayTitle: String {
        if let t = htmlTitle, !t.isEmpty { return t }
        return isStartPage ? "New Tab" : urlString
    }
}

// MARK: - Session persistence

/// The open tabs, saved to UserDefaults and restored on launch. Never used by private windows.
struct TabSession: Codable {
    var tabs: [BrowserTab]
    var selectedID: UUID?

    private static let key = "TabSession"

    /// Pinned tabs always come first, otherwise the order is kept.
    static func pinnedFirst(_ tabs: [BrowserTab]) -> [BrowserTab] {
        tabs.filter(\.isPinned) + tabs.filter { !$0.isPinned }
    }

    static func fresh() -> TabSession {
        let first = BrowserTab(title: "New Tab")
        return TabSession(tabs: [first], selectedID: first.id)
    }

    static func load() -> TabSession {
        if let data = UserDefaults.standard.data(forKey: key),
           var session = try? JSONDecoder().decode(TabSession.self, from: data),
           !session.tabs.isEmpty {
            session.tabs = pinnedFirst(session.tabs)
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

// MARK: - Drag to reorder

/// Reorders tabs live while one is dragged over another. Dragging across the pinned
/// divider pins or unpins the tab.
private struct TabDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var tabs: [BrowserTab]
    @Binding var draggedID: UUID?

    func validateDrop(info: DropInfo) -> Bool {
        draggedID != nil
    }

    func dropEntered(info: DropInfo) {
        guard let draggedID, draggedID != targetID,
              let from = tabs.firstIndex(where: { $0.id == draggedID }),
              let to = tabs.firstIndex(where: { $0.id == targetID }) else { return }

        withAnimation(.snappy(duration: 0.2)) {
            tabs[from].isPinned = tabs[to].isPinned
            tabs.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        tabs = TabSession.pinnedFirst(tabs)
        draggedID = nil
        return true
    }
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
    @State private var draggedTabID: UUID?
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
            Sidebar(
                section: $librarySection,
                onOpen: { url in navigateCurrentTab(to: url) },
                onOpenInNewTab: { url in addTab(opening: url) }
            )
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
                if let url = shareURL {
                    ShareLink(item: url, subject: Text(selectedTab?.displayTitle ?? ""))
                        .help("Share this page")
                }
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

    private var lastPinnedID: UUID? {
        tabs.last(where: \.isPinned)?.id
    }

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if isPrivate {
                    PrivateBadge()
                }

                ForEach(tabs) { tab in
                    tabChip(for: tab)

                    // Divider between pinned and regular tabs
                    if tab.id == lastPinnedID, tabs.contains(where: { !$0.isPinned }) {
                        Divider().frame(height: 18)
                    }
                }

                PlusButton { addTab() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.ultraThinMaterial)
    }

    private func tabChip(for tab: BrowserTab) -> some View {
        TabChip(
            title: tab.displayTitle,
            // Remote favicons are cached on disk, so private windows skip them.
            faviconURL: (isPrivate || tab.isStartPage) ? nil : tab.faviconURL,
            isActive: tab.id == selectedTab?.id,
            isPinned: tab.isPinned,
            onClose: { close(tab) }
        )
        .onTapGesture { selectedTabID = tab.id }
        .onDrag {
            draggedTabID = tab.id
            return dragProvider(for: tab)
        }
        .onDrop(
            of: [.url, .plainText],
            delegate: TabDropDelegate(targetID: tab.id, tabs: $tabs, draggedID: $draggedTabID)
        )
        .contextMenu { tabMenu(for: tab) }
    }

    /// Dragging a tab out of the window drops its URL (or its title for a blank tab).
    private func dragProvider(for tab: BrowserTab) -> NSItemProvider {
        if !tab.isStartPage, let url = URL(string: tab.urlString) {
            return NSItemProvider(object: url as NSURL)
        }
        return NSItemProvider(object: tab.displayTitle as NSString)
    }

    @ViewBuilder
    private func tabMenu(for tab: BrowserTab) -> some View {
        Button(tab.isPinned ? "Unpin Tab" : "Pin Tab",
               systemImage: tab.isPinned ? "pin.slash" : "pin") {
            togglePin(tab)
        }
        Button("Duplicate Tab", systemImage: "plus.square.on.square") {
            duplicate(tab)
        }

        if !tab.isStartPage, let url = URL(string: tab.urlString) {
            Divider()
            Button("Copy Link", systemImage: "link") {
                copyToPasteboard(tab.urlString)
            }
            ShareLink(item: url)
        }

        Divider()
        Button("Close Tab", systemImage: "xmark") { close(tab) }
        Button("Close Other Tabs") { closeOthers(except: tab) }
            .disabled(!tabs.contains { $0.id != tab.id && !$0.isPinned })
        Button("Close Tabs to the Right") { closeToTheRight(of: tab) }
            .disabled(!hasUnpinnedTabsToTheRight(of: tab))
    }

    private var shareURL: URL? {
        guard let tab = selectedTab, !tab.isStartPage,
              let url = URL(string: tab.urlString),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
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

    private func togglePin(_ tab: BrowserTab) {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        withAnimation(.snappy(duration: 0.2)) {
            var moved = tabs.remove(at: idx)
            moved.isPinned.toggle()
            // Pinning goes to the end of the pinned group; unpinning to the start of the rest.
            tabs.insert(moved, at: tabs.filter(\.isPinned).count)
        }
    }

    private func duplicate(_ tab: BrowserTab) {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        var copy = BrowserTab(title: tab.title, urlString: tab.urlString, htmlTitle: tab.htmlTitle)
        copy.faviconURL = tab.faviconURL
        let insertAt = tab.isPinned ? tabs.filter(\.isPinned).count : idx + 1
        tabs.insert(copy, at: insertAt)
        selectedTabID = copy.id
    }

    private func closeOthers(except tab: BrowserTab) {
        // Pinned tabs stay put.
        for other in tabs where other.id != tab.id && !other.isPinned {
            close(other)
        }
        selectedTabID = tab.id
    }

    private func hasUnpinnedTabsToTheRight(of tab: BrowserTab) -> Bool {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return false }
        return tabs[(idx + 1)...].contains { !$0.isPinned }
    }

    private func closeToTheRight(of tab: BrowserTab) {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        for other in Array(tabs[(idx + 1)...]) where !other.isPinned {
            close(other)
        }
        selectedTabID = tab.id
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
        tabs = TabSession.pinnedFirst(tabs)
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
    let isPinned: Bool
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

    private var favicon: some View {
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
    }

    var body: some View {
        HStack(spacing: 6) {
            favicon

            // Pinned tabs show only the icon; close them from the context menu or with ⌘W.
            if !isPinned {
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
        }
        .padding(.horizontal, isPinned ? 8 : 10)
        .padding(.vertical, 6)
        .macTabWidth(isPinned: isPinned)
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
        .help(title)
    }
}

private extension View {
    /// On macOS, give regular tabs a consistent width range like a native tab bar.
    /// Pinned tabs keep their compact, icon-only size.
    @ViewBuilder func macTabWidth(isPinned: Bool) -> some View {
        #if os(macOS)
        if isPinned {
            self
        } else {
            self.frame(minWidth: 120, idealWidth: 180, maxWidth: 200)
        }
        #else
        self
        #endif
    }
}

#Preview {
    TabHandler()
}
