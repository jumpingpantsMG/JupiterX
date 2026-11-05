//
//  BrowserData.swift
//  JupiterX
//
//  History + bookmarks, persisted as JSON in Application Support/JupiterX.
//

import Foundation
import Combine
#if os(macOS)
import AppKit
#endif

// MARK: - Models

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: String
    var title: String
    var lastVisited: Date
    var visitCount: Int
}

struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var url: String
    var title: String
    var dateAdded: Date
}

/// One row in the address bar dropdown.
struct Suggestion: Identifiable, Equatable {
    enum Kind: String {
        case search     // "Search for ..."
        case navigate   // "Go to ..."
        case bookmark
        case history
    }

    let kind: Kind
    let title: String
    let subtitle: String
    let value: String

    var id: String { kind.rawValue + "|" + value }
}

// MARK: - Store

final class BrowserDataStore: ObservableObject {
    static let shared = BrowserDataStore()

    /// Newest first.
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var bookmarks: [Bookmark] = []

    private let maxHistory = 5000
    private var saveTask: Task<Void, Never>?

    private init() {
        load()
        #if os(macOS)
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        #endif
    }

    // MARK: URL helpers

    /// URL string without the #fragment, so page.html#a and page.html#b are one entry.
    static func canonical(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.fragment = nil
        return components.string ?? url.absoluteString
    }

    /// "https://www.apple.com/mac/" -> "apple.com/mac"
    static func displayString(for urlString: String) -> String {
        var s = urlString
        for prefix in ["https://", "http://"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if s.hasPrefix("www.") { s = String(s.dropFirst(4)) }
        if s.hasSuffix("/") { s = String(s.dropLast()) }
        return s
    }

    // MARK: History

    func recordVisit(url: URL, title: String?) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }

        let key = Self.canonical(url)
        let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if let index = history.firstIndex(where: { $0.url == key }) {
            var entry = history.remove(at: index)
            entry.lastVisited = Date()
            entry.visitCount += 1
            if !cleanTitle.isEmpty { entry.title = cleanTitle }
            history.insert(entry, at: 0)
        } else {
            let entry = HistoryEntry(
                url: key,
                title: cleanTitle.isEmpty ? (url.host ?? key) : cleanTitle,
                lastVisited: Date(),
                visitCount: 1
            )
            history.insert(entry, at: 0)
            if history.count > maxHistory {
                history.removeLast(history.count - maxHistory)
            }
        }
        scheduleSave()
    }

    func removeHistory(id: UUID) {
        history.removeAll { $0.id == id }
        scheduleSave()
    }

    func clearHistory() {
        history.removeAll()
        scheduleSave()
    }
    
    func clearHistory(since date: Date) {
        history.removeAll { $0.lastVisited >= date }
        scheduleSave()
    }

    // MARK: Bookmarks

    func isBookmarked(_ url: URL) -> Bool {
        let key = Self.canonical(url)
        return bookmarks.contains { $0.url == key }
    }

    func toggleBookmark(url: URL, title: String?) {
        let key = Self.canonical(url)
        if let index = bookmarks.firstIndex(where: { $0.url == key }) {
            bookmarks.remove(at: index)
        } else {
            let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            bookmarks.insert(
                Bookmark(url: key,
                         title: cleanTitle.isEmpty ? (url.host ?? key) : cleanTitle,
                         dateAdded: Date()),
                at: 0
            )
        }
        scheduleSave()
    }

    func removeBookmark(id: UUID) {
        bookmarks.removeAll { $0.id == id }
        scheduleSave()
    }

    // MARK: Suggestions

    /// Bookmarks first (up to 3), then history ranked by frequency, recency and prefix match.
    func suggestions(for query: String, limit: Int = 6) -> [Suggestion] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var results: [Suggestion] = []
        var seen = Set<String>()

        for bookmark in bookmarks {
            guard bookmark.title.lowercased().contains(q) || bookmark.url.lowercased().contains(q) else { continue }
            if seen.insert(bookmark.url).inserted {
                results.append(Suggestion(kind: .bookmark,
                                          title: bookmark.title,
                                          subtitle: Self.displayString(for: bookmark.url),
                                          value: bookmark.url))
            }
            if results.count >= 3 { break }
        }

        let matching = history.filter {
            $0.title.lowercased().contains(q) || $0.url.lowercased().contains(q)
        }
        let ranked = matching.sorted { score($0, q) > score($1, q) }

        for entry in ranked {
            if results.count >= limit { break }
            if seen.insert(entry.url).inserted {
                results.append(Suggestion(kind: .history,
                                          title: entry.title,
                                          subtitle: Self.displayString(for: entry.url),
                                          value: entry.url))
            }
        }
        return results
    }

    private func score(_ entry: HistoryEntry, _ q: String) -> Double {
        var s = Double(min(entry.visitCount, 20))
        let days = -entry.lastVisited.timeIntervalSinceNow / 86_400
        s += max(0, 10 - days)
        if Self.displayString(for: entry.url.lowercased()).hasPrefix(q) { s += 30 }
        return s
    }

    // MARK: Persistence

    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent("JupiterX", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private var historyFile: URL { Self.directory.appendingPathComponent("history.json") }
    private var bookmarksFile: URL { Self.directory.appendingPathComponent("bookmarks.json") }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: historyFile),
           let decoded = try? decoder.decode([HistoryEntry].self, from: data) {
            history = decoded
        }
        if let data = try? Data(contentsOf: bookmarksFile),
           let decoded = try? decoder.decode([Bookmark].self, from: data) {
            bookmarks = decoded
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(history) {
            try? data.write(to: historyFile, options: .atomic)
        }
        if let data = try? encoder.encode(bookmarks) {
            try? data.write(to: bookmarksFile, options: .atomic)
        }
    }
}
