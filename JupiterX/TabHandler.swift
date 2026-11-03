//
//  TabHandler.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/17/26.
//

import SwiftUI

struct BrowserTab: Identifiable, Hashable {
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
        return urlString == "StartPage://" ? "New Tab" : urlString
    }
}

struct TabHandler: View {
    @State private var tabs: [BrowserTab] = [BrowserTab(title: "New Tab")]
    @State private var selectedTabID: BrowserTab.ID?
    @State private var config = Config.load()
    @State private var showSettings = false

    private var selectedTab: BrowserTab? {
        tabs.first(where: { $0.id == selectedTabID }) ?? tabs.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                tabStrip

                Divider()

                // Keep every tab alive and only show the selected one,
                // so switching tabs doesn't reload pages.
                ZStack {
                    ForEach(tabs) { tab in
                        let isSelected = tab.id == selectedTab?.id
                        content(for: tab, isSelected: isSelected)
                            .opacity(isSelected ? 1 : 0)
                            .allowsHitTesting(isSelected)
                            .accessibilityHidden(!isSelected)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle(currentTitle)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                        .help("Settings (⌘,)")
                }
            }
            .sheet(isPresented: $showSettings) { ConfigView(config: $config) }
            .onAppear {
                if selectedTabID == nil {
                    selectedTabID = tabs.first?.id
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .browserNewTab)) { _ in addTab() }
            .onReceive(NotificationCenter.default.publisher(for: .browserCloseTab)) { _ in
                if let tab = selectedTab { close(tab) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .browserNextTab)) { _ in cycleTab(1) }
            .onReceive(NotificationCenter.default.publisher(for: .browserPreviousTab)) { _ in cycleTab(-1) }
            .onReceive(NotificationCenter.default.publisher(for: .browserOpenSettings)) { _ in
                showSettings = true
            }
        }
    }

    // MARK: - Tab strip

    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tabs) { tab in
                    TabChip(
                        title: tab.displayTitle,
                        faviconURL: tab.urlString == "StartPage://" ? nil : tab.faviconURL,
                        isActive: tab.id == selectedTab?.id,
                        onClose: { close(tab) }
                    )
                    .onTapGesture { selectedTabID = tab.id }
                }

                PlusButton(action: addTab)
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
        guard let tab = selectedTab else { return "" }
        if tab.urlString == "StartPage://" || tab.htmlTitle == "New Tab" {
            return ""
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
                isActive: isSelected
            )
            .id(tab.id) // separate state per tab
        }
    }

    private func addTab() {
        let new = BrowserTab(title: "New Tab")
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
        guard let idx = tabs.firstIndex(of: tab) else { return }
        let closingIsSelected = (tab.id == selectedTabID)
        tabs.remove(at: idx)

        if tabs.isEmpty {
            let start = BrowserTab(title: "New Tab")
            tabs = [start]
            selectedTabID = start.id
        } else if closingIsSelected {
            let newIndex = max(0, idx - 1)
            selectedTabID = tabs[min(newIndex, tabs.count - 1)].id
        }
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
