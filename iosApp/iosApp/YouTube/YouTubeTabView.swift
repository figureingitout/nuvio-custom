import SwiftUI
import UIKit
import WebKit

/// Owns the single web view behind the YouTube tab, so switching tabs keeps
/// the page, scroll position and sign-in.
@available(iOS 16.0, *)
@MainActor
final class YouTubeBrowser: NSObject, ObservableObject {
    static let shared = YouTubeBrowser()

    @Published private(set) var loadFailed = false

    private static let homeURL = URL(string: "https://m.youtube.com/")!
    private static let inAppDomains = ["youtube.com", "youtu.be", "google.com"]
    private var hasStarted = false

    private(set) lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        if let source = Self.resource("youtube-adblock", "js") {
            configuration.userContentController.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
            )
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black

        let refresh = UIRefreshControl()
        refresh.tintColor = .white
        refresh.addTarget(self, action: #selector(pulledToRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        return webView
    }()

    /// Loads the first page once the network blocking rules are in place.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        guard let rules = Self.resource("youtube-content-rules", "json") else {
            loadHome()
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "youtube-ads",
            encodedContentRuleList: rules
        ) { [weak self] list, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let list {
                    self.webView.configuration.userContentController.add(list)
                } else if let error {
                    print("[YouTubeBrowser] Content rules failed: \(error.localizedDescription)")
                }
                self.loadHome()
            }
        }
    }

    /// Tapping the selected tab again scrolls up, then returns to YouTube's home page.
    func handleReselect() {
        let scrollView = webView.scrollView
        let top = -scrollView.adjustedContentInset.top
        if scrollView.contentOffset.y > top + 1 {
            scrollView.setContentOffset(CGPoint(x: 0, y: top), animated: true)
        } else {
            loadHome()
        }
    }

    func pausePlayback() {
        guard hasStarted else { return }
        webView.pauseAllMediaPlayback(completionHandler: nil)
    }

    func retry() {
        loadFailed = false
        if webView.url == nil {
            loadHome()
        } else {
            webView.reload()
        }
    }

    private func loadHome() {
        loadFailed = false
        webView.load(URLRequest(url: Self.homeURL))
    }

    @objc private func pulledToRefresh() {
        retry()
    }

    private func finishLoading(failed: Bool) {
        webView.scrollView.refreshControl?.endRefreshing()
        loadFailed = failed
    }

    private func handleFailure(_ error: Error) {
        let code = (error as NSError).code
        // Cancelled loads happen whenever one navigation replaces another.
        let isInterruption = code == NSURLErrorCancelled || code == 102
        finishLoading(failed: !isInterruption)
    }

    private static func resource(_ name: String, _ fileExtension: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: fileExtension),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("Missing \(name).\(fileExtension)")
            return nil
        }
        return text
    }

    private static func staysInApp(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return inAppDomains.contains { host == $0 || host.hasSuffix("." + $0) }
    }
}

@available(iOS 16.0, *)
extension YouTubeBrowser: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let isWebPage = ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "")
        guard isWebPage else {
            // Stops the page handing videos over to the YouTube app.
            decisionHandler(.cancel)
            return
        }
        if navigationAction.navigationType == .linkActivated,
           navigationAction.targetFrame?.isMainFrame == true,
           !Self.staysInApp(url) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if Self.staysInApp(url) {
                webView.load(navigationAction.request)
            } else if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
            }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(failed: false)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleFailure(error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        handleFailure(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

@available(iOS 16.0, *)
private struct YouTubeWebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        YouTubeBrowser.shared.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@available(iOS 16.0, *)
struct YouTubeTabView: View {
    let isSelected: Bool
    @ObservedObject private var browser = YouTubeBrowser.shared

    var body: some View {
        YouTubeWebView()
            .background(Color.black.ignoresSafeArea())
            .overlay {
                if browser.loadFailed {
                    VStack(spacing: 16) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Couldn't load YouTube")
                            .font(.headline)
                        Button("Try Again", action: browser.retry)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                }
            }
            .onAppear {
                if isSelected { browser.start() }
            }
            .onChange(of: isSelected) { selected in
                if selected {
                    browser.start()
                } else {
                    browser.pausePlayback()
                }
            }
    }
}
