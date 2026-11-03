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
    }
}

// MARK: - Browser command notifications

extension Notification.Name {
    static let browserNewTab = Notification.Name("browserNewTab")
    static let browserCloseTab = Notification.Name("browserCloseTab")
    static let browserNextTab = Notification.Name("browserNextTab")
    static let browserPreviousTab = Notification.Name("browserPreviousTab")
    static let browserOpenSettings = Notification.Name("browserOpenSettings")
    static let browserReload = Notification.Name("browserReload")
    static let browserBack = Notification.Name("browserBack")
    static let browserForward = Notification.Name("browserForward")
    static let browserFocusAddress = Notification.Name("browserFocusAddress")
}

#if os(macOS)
// MARK: - Mac menu bar commands and keyboard shortcuts

struct BrowserCommands: Commands {
    private func send(_ name: Notification.Name) {
        NotificationCenter.default.post(name: name, object: nil)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") { send(.browserNewTab) }
                .keyboardShortcut("t", modifiers: .command)
            Button("Close Tab") { send(.browserCloseTab) }
                .keyboardShortcut("w", modifiers: .command)
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { send(.browserOpenSettings) }
                .keyboardShortcut(",", modifiers: .command)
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
    }
}
#endif
