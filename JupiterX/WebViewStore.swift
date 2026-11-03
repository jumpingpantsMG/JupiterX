//
//  WebViewStore.swift
//  JupiterX
//
//  Created by Jaiden Kumar on 1/5/26.
//

import Foundation
import Combine
import WebKit

final class WebViewStore: ObservableObject {
    weak var webView: WKWebView? {
        didSet {
            observeWebView()
        }
    }

    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var progress: Double = 1.0
    /// True when the page is scrolled down. Set by a script message from the page,
    /// so it works on both iOS and macOS (macOS WKWebView has no scrollView).
    @Published var isScrolled: Bool = false

    private var observations: [NSKeyValueObservation] = []

    private func observeWebView() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        guard let webView else { return }

        observations.append(
            webView.observe(\WKWebView.estimatedProgress, options: [.new]) { [weak self] webView, _ in
                DispatchQueue.main.async { self?.progress = webView.estimatedProgress }
            }
        )
        observations.append(
            webView.observe(\WKWebView.canGoBack, options: [.new]) { [weak self] webView, _ in
                DispatchQueue.main.async { self?.canGoBack = webView.canGoBack }
            }
        )
        observations.append(
            webView.observe(\WKWebView.canGoForward, options: [.new]) { [weak self] webView, _ in
                DispatchQueue.main.async { self?.canGoForward = webView.canGoForward }
            }
        )
    }

    deinit {
        observations.forEach { $0.invalidate() }
    }
}
