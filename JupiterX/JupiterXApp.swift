//
//  JupiterXApp.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/2/26.
//

import SwiftUI

@main
struct JupiterXApp: App {
    var body: some Scene {
        WindowGroup {
            #if os(macOS)
            TabHandler()
                .frame(minWidth: 720, minHeight: 520)
            #else
            TabHandler()
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        .commands { BrowserCommands() }
        #endif

        #if os(macOS)
        // Private ("incognito") window: opened with ⇧⌘N or the toolbar button.
        WindowGroup("Private Window", id: "private") {
            TabHandler(isPrivate: true)
                .frame(minWidth: 720, minHeight: 520)
        }
        .defaultSize(width: 1000, height: 720)
        .restorationBehavior(.disabled)
        #endif
    }
}

// MARK: - Browser command notifications

extension Notification.Name {
    // Tabs
    static let browserNewTab = Notification.Name("browserNewTab")
    static let browserCloseTab = Notification.Name("browserCloseTab")
    static let browserReopenTab = Notification.Name("browserReopenTab")
    static let browserNextTab = Notification.Name("browserNextTab")
    static let browserPreviousTab = Notification.Name("browserPreviousTab")
    // Window
    static let browserOpenSettings = Notification.Name("browserOpenSettings")
    static let browserToggleSidebar = Notification.Name("browserToggleSidebar")
    static let browserShowHistory = Notification.Name("browserShowHistory")
    static let browserShowBookmarks = Notification.Name("browserShowBookmarks")
    static let browserClearData = Notification.Name("browserClearData")
    // Page
    static let browserReload = Notification.Name("browserReload")
    static let browserBack = Notification.Name("browserBack")
    static let browserForward = Notification.Name("browserForward")
    static let browserFocusAddress = Notification.Name("browserFocusAddress")
    static let browserNavigate = Notification.Name("browserNavigate") // userInfo: "url" (String), "session" (UUID)
    static let browserFindInPage = Notification.Name("browserFindInPage")
    static let browserFindNext = Notification.Name("browserFindNext")
    static let browserFindPrevious = Notification.Name("browserFindPrevious")
    static let browserZoomIn = Notification.Name("browserZoomIn")
    static let browserZoomOut = Notification.Name("browserZoomOut")
    static let browserZoomReset = Notification.Name("browserZoomReset")
    static let browserAddBookmark = Notification.Name("browserAddBookmark")
}

extension View {
    /// Runs `action` whenever the given command notification is posted.
    func onCommand(_ name: Notification.Name, perform action: @escaping () -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: name)) { _ in action() }
    }
}

#if os(macOS)
// MARK: - Mac menu bar commands and keyboard shortcuts

struct BrowserCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    private func send(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { send(.browserNewTab) }
                .keyboardShortcut("t", modifiers: .command)
            Button("New Private Window") { openWindow(id: "private") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Close Tab") { send(.browserCloseTab) }
                .keyboardShortcut("w", modifiers: .command)
            Button("Reopen Closed Tab") { send(.browserReopenTab) }
                .keyboardShortcut("t", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { send(.browserOpenSettings) }
                .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find in Page…") { send(.browserFindInPage) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Find Next") { send(.browserFindNext) }
                .keyboardShortcut("g", modifiers: .command)
            Button("Find Previous") { send(.browserFindPrevious) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }

        CommandGroup(after: .sidebar) {
            Divider()
            Button("Zoom In") { send(.browserZoomIn) }
                .keyboardShortcut("+", modifiers: .command)
            Button("Zoom Out") { send(.browserZoomOut) }
                .keyboardShortcut("-", modifiers: .command)
            Button("Actual Size") { send(.browserZoomReset) }
                .keyboardShortcut("0", modifiers: .command)
        }

        CommandMenu("Navigate") {
            Button("Back") { send(.browserBack) }
                .keyboardShortcut("[", modifiers: .command)
            Button("Forward") { send(.browserForward) }
                .keyboardShortcut("]", modifiers: .command)
            Button("Reload Page") { send(.browserReload) }
                .keyboardShortcut("r", modifiers: .command)
            Divider()
            Button("Open Location") { send(.browserFocusAddress) }
                .keyboardShortcut("l", modifiers: .command)
            Divider()
            Button("Next Tab") { send(.browserNextTab) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { send(.browserPreviousTab) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }

        CommandMenu("Bookmarks") {
            Button("Bookmark This Page") { send(.browserAddBookmark) }
                .keyboardShortcut("d", modifiers: .command)
            Button("Show Bookmarks") { send(.browserShowBookmarks) }
                .keyboardShortcut("b", modifiers: [.command, .option])
        }

        CommandMenu("History") {
            Button("Show History") { send(.browserShowHistory) }
                .keyboardShortcut("y", modifiers: .command)
            Divider()
            Button("Clear Browsing Data…") { send(.browserClearData) }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
        }
    }
}
#endif
