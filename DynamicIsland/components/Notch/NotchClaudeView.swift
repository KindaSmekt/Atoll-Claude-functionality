/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */


import AppKit
import SwiftUI
import WebKit

/// Keeps one web view for claude.ai alive for the app's lifetime, so a
/// conversation, a reply being written and the sign-in all survive the notch
/// closing and the tab being left. Cookies live in the default (persistent)
/// website data store, so the sign-in also survives a relaunch.
@MainActor
final class ClaudeWebViewStore: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = ClaudeWebViewStore()

    static let homeURL = URL(string: "https://claude.ai/")!

    /// Hosts the tab keeps inside itself. Anything else a link points at opens
    /// in the default browser. Sign-in pages reached by redirect, not by a
    /// clicked link, are allowed so logging in can finish.
    private static let internalHostSuffixes = ["claude.ai", "anthropic.com"]

    let webView: WKWebView

    private override init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.setValue(false, forKey: "drawsBackground")
        // Present as Safari so the site serves its normal page.
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        webView.load(URLRequest(url: Self.homeURL))
    }

    /// Puts the keyboard in the page, a beat after the notch has opened.
    func focus() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, let window = self.webView.window else { return }
            window.makeKey()
            window.makeFirstResponder(self.webView)
        }
    }

    func reload() {
        if webView.url == nil {
            webView.load(URLRequest(url: Self.homeURL))
        } else {
            webView.reload()
        }
    }

    private static func isInternal(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return true }
        return internalHostSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "mailto" || scheme == "tel" {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame ?? true,
           !Self.isInternal(url) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: WKUIDelegate

    /// Links meant for a new window: claude.ai's own stay here, others go to the browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if Self.isInternal(url) {
                webView.load(URLRequest(url: url))
            } else {
                NSWorkspace.shared.open(url)
            }
        }
        return nil
    }
}

/// Hosts the shared web view. A plain container is made each time the tab
/// appears and the one web view is moved into it.
private struct ClaudeWebViewContainer: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {
        if ClaudeWebViewStore.shared.webView.superview !== container {
            attach(to: container)
        }
    }

    private func attach(to container: NSView) {
        let webView = ClaudeWebViewStore.shared.webView
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }
}

struct NotchClaudeView: View {
    var body: some View {
        ClaudeWebViewContainer()
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button {
                    ClaudeWebViewStore.shared.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(5)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .help("Reload")
                .padding(6)
                .opacity(0.6)
            }
            .padding(.bottom, 8)
            .onAppear {
                ClaudeWebViewStore.shared.focus()
            }
    }
}

/// The second half of the selected Claude tab: the Claude desktop app's own
/// icon, read from the installed app, which opens the app. Hidden when the
/// app is not installed.
struct ClaudeAppLaunchButton: View {
    var onLaunch: () -> Void

    /// Bundle identifier of the Claude desktop app; the path is a fallback.
    private static let bundleIdentifier = "com.anthropic.claudefordesktop"
    private static let fallbackPath = "/Applications/Claude.app"

    private static var appURL: URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return url
        }
        return FileManager.default.fileExists(atPath: fallbackPath) ? URL(fileURLWithPath: fallbackPath) : nil
    }

    var body: some View {
        if let appURL = Self.appURL {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color.gray.opacity(0.5))
                    .frame(width: 1, height: 14)
                Button {
                    NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                    onLaunch()
                } label: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                        .resizable()
                        .frame(width: 18, height: 18)
                        // A larger hit area than the icon, easy to widen later.
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the Claude app")
            }
        }
    }
}
