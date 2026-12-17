//
//  PlatformCompat.swift
//  JupiterX
//
//  Small helpers so the same SwiftUI code builds on iOS and macOS.
//

import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if os(macOS)
typealias PlatformRepresentable = NSViewRepresentable
#else
typealias PlatformRepresentable = UIViewRepresentable
#endif

/// Copies plain text to the system pasteboard.
func copyToPasteboard(_ text: String) {
    #if os(macOS)
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    #else
    UIPasteboard.general.string = text
    #endif
}

extension View {
    /// iOS: inline navigation bar title. macOS: no-op.
    @ViewBuilder func inlineNavigationTitle() -> some View {
        #if os(macOS)
        self
        #else
        self.navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// iOS: URL keyboard + no auto-capitalization. macOS: no-op.
    @ViewBuilder func urlFieldBehavior() -> some View {
        #if os(macOS)
        self
        #else
        self.keyboardType(.URL).textInputAutocapitalization(.never)
        #endif
    }

    /// iOS: no auto-capitalization. macOS: no-op.
    @ViewBuilder func noAutocapitalization() -> some View {
        #if os(macOS)
        self
        #else
        self.textInputAutocapitalization(.never)
        #endif
    }

    /// macOS sheets have no intrinsic size, so give them one. iOS: no-op.
    @ViewBuilder func macSheetFrame() -> some View {
        #if os(macOS)
        self.frame(minWidth: 420, minHeight: 480)
        #else
        self
        #endif
    }
}

extension Color {
    static var chipActiveBackground: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color(.secondarySystemBackground)
        #endif
    }

    static var chipInactiveBackground: Color {
        #if os(macOS)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(.tertiarySystemBackground)
        #endif
    }
}
