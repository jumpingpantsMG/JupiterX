//
//  StartPage.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/4/26.
//

import SwiftUI

struct StartPage: View {
    var onSelectURL: (String) -> Void

    @Environment(\.browsingSession) private var session

    private let quickLinks: [QuickLink]

    init(onSelectURL: @escaping (String) -> Void) {
        self.onSelectURL = onSelectURL
        let engineLower = ConfigView.currentEngine(lowercase: true)
        let engineTitle = ConfigView.currentEngine(lowercase: false)
        let engineDomain = (engineLower == "ecosia") ? "org" : "com"
        self.quickLinks = [
            .init(
                title: engineTitle,
                icon: "globe",
                url: "https://\(engineLower).\(engineDomain)"
            ),
            .init(title: "YouTube", icon: "play.rectangle", url: "https://youtube.com"),
            .init(title: "GitHub", icon: "chevron.left.slash.chevron.right", url: "https://github.com"),
            .init(title: "Apple", icon: "applelogo", url: "https://apple.com")
        ]
    }

    private var rows: [[QuickLink]] {
        #if os(macOS)
        let perRow = 4
        #else
        let perRow = 2
        #endif
        return stride(from: 0, to: quickLinks.count, by: perRow).map {
            Array(quickLinks[$0..<min($0 + perRow, quickLinks.count)])
        }
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.14), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 18) {
                Spacer()

                Image(systemName: session.isPrivate ? "eyeglasses" : "globe.americas.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                Text(session.isPrivate ? "Private Browsing" : "JupiterX")
                    .font(.system(size: 44, weight: .bold, design: .rounded))

                if session.isPrivate {
                    Text("This window won't save your history, cookies or site data. Closing it erases everything.")
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 420)
                } else {
                    Text("Start browsing")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Grid(horizontalSpacing: 16, verticalSpacing: 16) {
                    ForEach(rows.indices, id: \.self) { r in
                        GridRow {
                            ForEach(rows[r]) { link in
                                QuickLinkButton(link: link) { onSelectURL(link.url) }
                            }
                        }
                    }
                }
                .frame(maxWidth: 640)
                .padding(.horizontal)
                .padding(.top, 8)

                Spacer()
            }
            .padding()
        }
    }
}

private struct QuickLinkButton: View {
    let link: QuickLink
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: link.icon)
                    .font(.system(size: 28))
                    .foregroundStyle(Color.accentColor)

                Text(link.title)
                    .font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        hovering ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
            )
            .scaleEffect(hovering ? 1.03 : 1)
            .shadow(color: .black.opacity(hovering ? 0.15 : 0.05), radius: hovering ? 10 : 4, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(link.url)
    }
}

struct QuickLink: Identifiable {
    let title: String
    let icon: String
    let url: String
    var id: String { url }
}

#Preview {
    StartPage { _ in }
}
