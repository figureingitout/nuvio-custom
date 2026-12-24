import AVFoundation
import UIKit
import WebKit

/// Shows a media server's own web client over the app. Kotlin asks for it with
/// the notification posted in ServerWebClient.ios.kt.
@MainActor
final class ServerWebPresenter {
    static let shared = ServerWebPresenter()

    private var observer: NSObjectProtocol?

    private init() {}

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: Notification.Name("NuvioOpenServerWebPage"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let page = ServerWebPage(notification.userInfo) else { return }
            MainActor.assumeIsolated { self?.present(page) }
        }
    }

    private func present(_ page: ServerWebPage) {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard var top = window?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        // A second tap while the page is sliding in must not open it twice.
        guard !(top is ServerWebNavigationController) else { return }
        top.present(ServerWebNavigationController(page: page), animated: true)
    }
}

struct ServerWebPage {
    let url: URL
    let name: String
    /// Everything the sign-in script needs, or nil when the page asks for a password itself.
    let signIn: [String: String]?

    init?(_ userInfo: [AnyHashable: Any]?) {
        guard let info = userInfo as? [String: String],
              let url = info["url"].flatMap(URL.init(string:)) else { return nil }
        self.url = url
        name = info["name"] ?? ""
        signIn = info["token"] == nil ? nil : info
    }

    var signInScript: String? {
        guard let signIn,
              let file = Bundle.main.url(forResource: "server-web-signin", withExtension: "js"),
              let source = try? String(contentsOf: file, encoding: .utf8),
              let data = try? JSONSerialization.data(withJSONObject: signIn),
              let json = String(data: data, encoding: .utf8) else { return nil }
        // The comment at the top of the file names the placeholder too.
        guard let placeholder = source.range(of: "__NUVIO_SERVER__", options: .backwards) else { return nil }
        return source.replacingCharacters(in: placeholder, with: json)
    }

    func contains(_ other: URL) -> Bool {
        other.scheme?.lowercased() == url.scheme?.lowercased()
            && other.host?.lowercased() == url.host?.lowercased()
            && other.port == url.port
    }
}

private final class ServerWebNavigationController: UINavigationController {
    init(page: ServerWebPage) {
        super.init(nibName: nil, bundle: nil)
        setViewControllers([ServerWebViewController(page: page)], animated: false)
        modalPresentationStyle = .fullScreen
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
}

private final class ServerWebViewController: UIViewController {
    private let page: ServerWebPage
    private let spinner = UIActivityIndicatorView(style: .large)
    private lazy var errorView = makeErrorView()
    private lazy var webView = makeWebView()

    init(page: ServerWebPage) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        title = page.name
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            systemItem: .done,
            primaryAction: UIAction { [weak self] _ in self?.close() }
        )

        // Lets music carry on with the screen locked while this page is open.
        try? AVAudioSession.sharedInstance().setCategory(.playback)

        for subview in [webView, spinner, errorView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            errorView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            errorView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
        ])
        loadHome()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Leaving the page tells the server that playback has stopped.
        if navigationController?.isBeingDismissed == true {
            webView.load(URLRequest(url: URL(string: "about:blank")!))
        }
    }

    private func close() {
        webView.pauseAllMediaPlayback(completionHandler: nil)
        dismiss(animated: true)
    }

    private func loadHome() {
        errorView.isHidden = true
        webView.isHidden = false
        spinner.startAnimating()
        webView.load(URLRequest(url: page.url))
    }

    private func finishLoading(failed: Bool) {
        spinner.stopAnimating()
        errorView.isHidden = !failed
        webView.isHidden = failed
    }

    private func handleFailure(_ error: Error) {
        let code = (error as NSError).code
        // One page replacing another, or a refused download, isn't a failure to load.
        guard code != NSURLErrorCancelled, code != 102 else {
            spinner.stopAnimating()
            return
        }
        finishLoading(failed: true)
    }

    private func explainDownloads() {
        showMessage(
            title: "Download in Nuvio instead",
            message: "To save a movie or episode, open it in Nuvio, then press and hold the version you want.",
            completion: {}
        )
    }

    private func showMessage(title: String?, message: String, completion: @escaping () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completion() })
        show(alert, orElse: completion)
    }

    /// WebKit crashes the app if a page's dialog is never answered, so answer it when it can't be shown.
    private func show(_ alert: UIAlertController, orElse fallback: () -> Void) {
        guard view.window != nil, presentedViewController == nil else {
            fallback()
            return
        }
        present(alert, animated: true)
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        // Queued songs and episodes start without another tap.
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // Server web clients look for Safari before they pick what an iPhone can play.
        configuration.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"
        if let script = page.signInScript {
            configuration.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        return webView
    }

    private func makeErrorView() -> UIStackView {
        let label = UILabel()
        label.text = "Couldn't reach \(page.name)"
        label.font = .preferredFont(forTextStyle: .headline)
        label.textColor = .white
        label.textAlignment = .center
        label.numberOfLines = 0
        let button = UIButton(
            configuration: .borderedProminent(),
            primaryAction: UIAction(title: "Try Again") { [weak self] _ in self?.loadHome() }
        )
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 16
        stack.isHidden = true
        return stack
    }
}

extension ServerWebViewController: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.cancel)
            explainDownloads()
        } else if navigationAction.navigationType == .linkActivated,
                  navigationAction.targetFrame?.isMainFrame == true,
                  !page.contains(url) {
            decisionHandler(.cancel)
            openOutside(url)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?
            .lowercased() ?? ""
        if navigationResponse.isForMainFrame,
           disposition.hasPrefix("attachment") || !navigationResponse.canShowMIMEType {
            decisionHandler(.cancel)
            explainDownloads()
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if page.contains(url) {
                webView.load(navigationAction.request)
            } else {
                openOutside(url)
            }
        }
        return nil
    }

    private func openOutside(_ url: URL) {
        guard ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(url)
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

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        showMessage(title: nil, message: message, completion: completionHandler)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        show(alert) { completionHandler(false) }
    }
}
