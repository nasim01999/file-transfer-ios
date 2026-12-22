import SwiftUI
import WebKit

struct WebScreen: View {
    let device: Device
    let onClose: () -> Void
    @State private var failed = false
    @State private var loading = true
    @State private var reload = 0

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            WebView(url: URL(string: device.url) ?? URL(string: "about:blank")!,
                    reload: reload,
                    onClose: onClose,
                    onFail: { failed = true; loading = false },
                    onLoaded: { failed = false; loading = false })
            if loading && !failed {
                ProgressView().tint(Theme.accent).scaleEffect(1.4).allowsHitTesting(false)
            }
            if failed { errorView }
        }
    }

    private var errorView: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 44)).foregroundColor(Theme.mut)
                Text("مش قادر يوصل لـ «\(device.name)»").font(.title3).bold().foregroundColor(.white)
                Text("اتأكد إن الكمبيوتر شغال والبرنامج مفتوح عليه، وإن الموبايل على نفس الشبكة.")
                    .foregroundColor(Theme.mut).multilineTextAlignment(.center)
                Button {
                    failed = false; loading = true; reload += 1
                } label: {
                    Text("إعادة المحاولة").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                        .background(Theme.accent).cornerRadius(14)
                        .foregroundColor(Color(red: 0.03, green: 0.07, blue: 0.05))
                }
                Button(action: onClose) {
                    Text("رجوع للأجهزة").frame(maxWidth: .infinity).padding(14)
                        .background(Color.white.opacity(0.08)).cornerRadius(14).foregroundColor(.white)
                }
            }
            .padding(28)
        }
    }
}

struct WebView: UIViewRepresentable {
    let url: URL
    let reload: Int
    let onClose: () -> Void
    let onFail: () -> Void
    let onLoaded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = context.coordinator
        w.uiDelegate = context.coordinator
        w.isOpaque = false
        w.backgroundColor = UIColor(Theme.bg)
        w.scrollView.backgroundColor = UIColor(Theme.bg)
        context.coordinator.load(w, url)
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastReload != reload {
            context.coordinator.lastReload = reload
            context.coordinator.load(w, url)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var parent: WebView
        var lastReload: Int
        private var dest: URL?

        init(_ p: WebView) {
            parent = p
            lastReload = p.reload
        }

        func load(_ w: WKWebView, _ url: URL) {
            w.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
        }

        // زرار «الأجهزة» جوه صفحة الموبايل بيرجّع لقايمة التطبيق
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = navigationAction.request.url, u.path == "/hub",
               navigationAction.targetFrame?.isMainFrame ?? true {
                decisionHandler(.cancel)
                parent.onClose()
                return
            }
            if navigationAction.shouldPerformDownload {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let http = navigationResponse.response as? HTTPURLResponse,
               let cd = http.value(forHTTPHeaderField: "Content-Disposition"),
               cd.lowercased().contains("attachment") {
                decisionHandler(.download)
            } else if !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }
        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let d = dir.appendingPathComponent(suggestedFilename)
            dest = d
            completionHandler(d)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let d = dest else { return }
            let vc = UIActivityViewController(activityItems: [d], applicationActivities: nil)
            topViewController()?.present(vc, animated: true)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoaded()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            handle(error)
        }
        private func handle(_ error: Error) {
            let e = error as NSError
            if e.code == NSURLErrorCancelled { return }
            if e.domain == "WebKitErrorDomain" && e.code == 102 { return }
            parent.onFail()
        }

        // target=_blank و window.open
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        // alert / confirm / prompt بتاعة الصفحة
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "تمام", style: .default) { _ in completionHandler() })
            topViewController()?.present(a, animated: true)
        }
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in completionHandler(false) })
            a.addAction(UIAlertAction(title: "تمام", style: .default) { _ in completionHandler(true) })
            topViewController()?.present(a, animated: true)
        }
        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                     defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping (String?) -> Void) {
            let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            a.addTextField { $0.text = defaultText }
            a.addAction(UIAlertAction(title: "إلغاء", style: .cancel) { _ in completionHandler(nil) })
            a.addAction(UIAlertAction(title: "تمام", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
            topViewController()?.present(a, animated: true)
        }

        @available(iOS 15.0, *)
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.grant)
        }
    }
}
