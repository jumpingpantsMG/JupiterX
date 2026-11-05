//
//  ClearBrowsingDataView.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 4/11/26.
//


//
//  ClearBrowsingDataView.swift
//  JupiterX
//

import SwiftUI
import WebKit

struct ClearBrowsingDataView: View {
    @Environment(\.dismiss) private var dismiss

    enum ClearRange: String, CaseIterable, Identifiable {
        case hour = "Last Hour"
        case today = "Today"
        case all = "All Time"

        var id: String { rawValue }

        var startDate: Date {
            switch self {
            case .hour: return Date().addingTimeInterval(-3600)
            case .today: return Calendar.current.startOfDay(for: Date())
            case .all: return .distantPast
            }
        }
    }

    @State private var range: ClearRange = .hour
    @State private var clearHistory = true
    @State private var clearSiteData = true
    @State private var clearCache = true
    @State private var isClearing = false

    private var nothingSelected: Bool {
        !clearHistory && !clearSiteData && !clearCache
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Time Range") {
                    Picker("Clear", selection: $range) {
                        ForEach(ClearRange.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section("Data") {
                    Toggle("Browsing history", isOn: $clearHistory)
                    Toggle("Cookies and website data", isOn: $clearSiteData)
                    Toggle("Cached images and files", isOn: $clearCache)
                }

                Section {
                    Text("Clearing cookies and website data signs you out of most websites. Bookmarks and settings are kept. Private windows never save any of this.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Clear Browsing Data")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Clear") { clear() }
                        .disabled(isClearing || nothingSelected)
                }
            }
        }
        .macSheetFrame()
    }

    private func clear() {
        isClearing = true
        let since = range.startDate

        Task {
            if clearHistory {
                BrowserDataStore.shared.clearHistory(since: since)
            }

            let cacheTypes: Set<String> = [
                WKWebsiteDataTypeDiskCache,
                WKWebsiteDataTypeMemoryCache,
                WKWebsiteDataTypeFetchCache
            ]
            var types = Set<String>()
            if clearCache { types.formUnion(cacheTypes) }
            if clearSiteData { types.formUnion(WKWebsiteDataStore.allWebsiteDataTypes().subtracting(cacheTypes)) }

            if !types.isEmpty {
                await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: since)
            }

            isClearing = false
            dismiss()
        }
    }
}

#Preview {
    ClearBrowsingDataView()
}