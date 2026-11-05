//
//  Sidebar.swift
//  JupiterX
//
//  Bookmarks + History. A sidebar on macOS, a sheet on iOS.
//

import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum LibrarySection: String, CaseIterable, Identifiable {
    case bookmarks = "Bookmarks"
    case history = "History"

    var id: String { rawValue }
}

private func copyToClipboard(_ text: String) {
    #if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #else
    UIPasteboard.general.string = text
    #endif
}

private struct HistoryGroup: Identifiable {
    let day: Date
    let entries: [HistoryEntry]
    var id: Date { day }
}

struct Sidebar: View {
    @Binding var section: LibrarySection
    var onOpen: (URL) -> Void
    var onOpenInNewTab: (URL) -> Void

    @ObservedObject private var data = BrowserDataStore.shared
    @State private var query = ""
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Library", selection: $section) {
                ForEach(LibrarySection.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.horizontal, .top], 10)

            searchField

            switch section {
            case .bookmarks:
                bookmarksList
            case .history:
                historyList
                if !data.history.isEmpty {
                    Button("Clear History…", role: .destructive) { confirmClear = true }
                        .buttonStyle(.borderless)
                        .padding(8)
                }
            }
        }
        .confirmationDialog("Clear all browsing history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { data.clearHistory() }
        }
    }

    // MARK: Search field

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Filter", text: $query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .noAutocapitalization()
            if !query.isEmpty {
                Button {
                    query = ""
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
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.07))
        )
        .padding(10)
    }

    // MARK: Bookmarks

    private var filteredBookmarks: [Bookmark] {
        let q = query.lowercased()
        guard !q.isEmpty else { return data.bookmarks }
        return data.bookmarks.filter {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
    }

    @ViewBuilder
    private var bookmarksList: some View {
        if filteredBookmarks.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "No Bookmarks" : "No Results",
                systemImage: "star",
                description: Text(query.isEmpty
                                  ? "Click the star in the address bar to bookmark a page."
                                  : "Nothing matches “\(query)”.")
            )
        } else {
            List {
                ForEach(filteredBookmarks) { bookmark in
                    LibraryRow(
                        title: bookmark.title,
                        urlString: bookmark.url,
                        symbol: "star.fill",
                        detail: nil,
                        open: { openURL(bookmark.url, newTab: false) },
                        openInNewTab: { openURL(bookmark.url, newTab: true) },
                        delete: { data.removeBookmark(id: bookmark.id) }
                    )
                }
            }
            .libraryListStyle()
        }
    }

    // MARK: History

    private var historyGroups: [HistoryGroup] {
        let q = query.lowercased()
        let all = q.isEmpty ? data.history : data.history.filter {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
        let entries = Array(all.prefix(300))
        let grouped = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.lastVisited) }
        return grouped.keys.sorted(by: >).map { HistoryGroup(day: $0, entries: grouped[$0] ?? []) }
    }

    private func headerTitle(for day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .complete, time: .omitted)
    }

    @ViewBuilder
    private var historyList: some View {
        let groups = historyGroups
        if groups.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "No History" : "No Results",
                systemImage: "clock",
                description: Text(query.isEmpty
                                  ? "Pages you visit will show up here."
                                  : "Nothing matches “\(query)”.")
            )
        } else {
            List {
                ForEach(groups) { group in
                    Section(headerTitle(for: group.day)) {
                        ForEach(group.entries) { entry in
                            LibraryRow(
                                title: entry.title,
                                urlString: entry.url,
                                symbol: "clock",
                                detail: entry.lastVisited.formatted(date: .omitted, time: .shortened),
                                open: { openURL(entry.url, newTab: false) },
                                openInNewTab: { openURL(entry.url, newTab: true) },
                                delete: { data.removeHistory(id: entry.id) }
                            )
                        }
                    }
                }
            }
            .libraryListStyle()
        }
    }

    // MARK: Actions

    private func openURL(_ string: String, newTab: Bool) {
        guard let url = URL(string: string) else { return }
        if newTab {
            onOpenInNewTab(url)
        } else {
            onOpen(url)
        }
    }
}

// MARK: - Row

private struct LibraryRow: View {
    let title: String
    let urlString: String
    let symbol: String
    let detail: String?
    let open: () -> Void
    let openInNewTab: () -> Void
    let delete: () -> Void

    @State private var hovering = false

    private var displayURL: String { BrowserDataStore.displayString(for: urlString) }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .foregroundStyle(symbol == "star.fill" ? Color.yellow : Color.secondary)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title.isEmpty ? displayURL : title)
                        .lineLimit(1)
                    Text(displayURL)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(hovering ? Color.primary.opacity(0.06) : Color.clear)
        .onHover { hovering = $0 }
        .help(urlString)
        .contextMenu {
            Button("Open", action: open)
            Button("Open in New Tab", action: openInNewTab)
            Button("Copy Link") { copyToClipboard(urlString) }
            Divider()
            Button("Delete", role: .destructive, action: delete)
        }
        .swipeActions {
            Button(role: .destructive, action: delete) {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

private extension View {
    @ViewBuilder func libraryListStyle() -> some View {
        #if os(macOS)
        self.listStyle(.sidebar)
        #else
        self.listStyle(.insetGrouped)
        #endif
    }
}

#Preview {
    Sidebar(section: .constant(.bookmarks), onOpen: { _ in }, onOpenInNewTab: { _ in })
        .frame(width: 280, height: 500)
}
