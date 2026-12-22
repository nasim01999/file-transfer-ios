import SwiftUI
import WebKit

let uploadHookJS = """
(function(){
 if(window.__ftHook)return; window.__ftHook=true;
 var of=window.fetch, active=0, started=false, done=0, timer=null;
 function post(o){try{window.webkit.messageHandlers.ft.postMessage(o)}catch(e){}}
 function finish(){ if(active>0)return; if(started){ started=false; var n=done; done=0; post({t:"end",n:n}); } }
 window.fetch=function(input,init){
  var u=(typeof input==="string")?input:((input&&input.url)||"");
  if(u.indexOf("/api/up")<0) return of.apply(this,arguments);
  active++; if(!started){started=true; post({t:"start"});} clearTimeout(timer);
  var isDone=u.indexOf("/api/up-done")>=0;
  var p=of.apply(this,arguments);
  var fin=function(ok){active--; if(isDone&&ok)done++; clearTimeout(timer); timer=setTimeout(finish,3000);};
  p.then(function(r){fin(r&&r.ok)},function(){fin(false)});
  return p;
 };
})();
"""

struct WebScreen: View {
    let device: Device
    let onClose: () -> Void
    let onSwitch: (Device) -> Void
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var status: StatusChecker
    @State private var failed = false
    @State private var loading = true
    @State private var reload = 0

    private var others: [Device] { store.devices.filter { $0.id != device.id } }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ZStack {
                    WebView(url: URL(string: device.url) ?? URL(string: "about:blank")!,
                            deviceName: device.name,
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
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onClose) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.backward")
                    Text("الأجهزة")
                }
                .foregroundColor(Theme.accent)
                .padding(.vertical, 8).padding(.horizontal, 6)
            }
            Spacer()
            HStack(spacing: 8) {
                StatusDot(up: failed ? false : status.state[device.id])
                Image(systemName: store.icon(for: device)).foregroundColor(store.color(for: device)).font(.system(size: 14))
                Text(device.name).font(.system(size: 16, weight: .bold)).foregroundColor(Theme.txt).lineLimit(1)
            }
            Spacer()
            if others.isEmpty {
                Color.clear.frame(width: 44, height: 36)
            } else {
                Menu {
                    ForEach(others) { o in
                        Button {
                            onSwitch(o)
                        } label: {
                            Text((status.state[o.id] == true ? "🟢 " : (status.state[o.id] == false ? "🔴 " : "⚪️ ")) + o.name)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .foregroundColor(Theme.accent)
                        .frame(width: 44, height: 36)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(Theme.card)
        .overlay(Rectangle().fill(store.color(for: device)).frame(height: 2), alignment: .bottom)
    }

    private var errorView: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 44)).foregroundColor(Theme.mut)
                Text("مش قادر يوصل لـ «\(device.name)»").font(.title3).bold().foregroundColor(Theme.txt)
                Text("اتأكد إن الكمبيوتر شغال والبرنامج مفتوح عليه، وإن الموبايل على نفس الشبكة.")
                    .foregroundColor(Theme.mut).multilineTextAlignment(.center)
                Button {
                    failed = false; loading = true; reload += 1
                } label: {
                    Text("إعادة المحاولة").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                        .background(Theme.accent).cornerRadius(14)
                        .foregroundColor(Theme.onAccent)
                }
                Button(action: onClose) {
                    Text("رجوع للأجهزة").frame(maxWidth: .infinity).padding(14)
                        .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                }
            }
            .padding(28)
        }
    }
}

struct WebView: UIViewRepresentable {
    let url: URL
    let deviceName: String
    let reload: Int
    let onClose: () -> Void
    let onFail: () -> Void
    let onLoaded: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.userContentController.add(context.coordinator, name: "ft")
        cfg.userContentController.addUserScript(WKUserScript(source: uploadHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.navigationDelegate = context.coordinator
        w.uiDelegate = context.coordinator
        w.isOpaque = false
        w.backgroundColor = Theme.bgUI
        w.scrollView.backgroundColor = Theme.bgUI
        w.overrideUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        context.coordinator.load(w, url)
        return w
    }

    static func dismantleUIView(_ w: WKWebView, coordinator: Coordinator) {
        w.configuration.userContentController.removeScriptMessageHandler(forName: "ft")
        UploadMonitor.shared.reset()
    }

    func updateUIView(_ w: WKWebView, context: Context) {
        context.coordinator.parent = self
        let style: UIUserInterfaceStyle = colorScheme == .dark ? .dark : .light
        if w.overrideUserInterfaceStyle != style { w.overrideUserInterfaceStyle = style }
        if context.coordinator.lastReload != reload {
            context.coordinator.lastReload = reload
            context.coordinator.load(w, url)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
        var parent: WebView
        var lastReload: Int
        private var dest: URL?

        init(_ p: WebView) {
            parent = p
            lastReload = p.reload
        }

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let d = message.body as? [String: Any], let t = d["t"] as? String else { return }
            if t == "start" {
                UploadMonitor.shared.begin()
            } else if t == "end" {
                UploadMonitor.shared.end(count: (d["n"] as? Int) ?? 0, device: parent.deviceName)
            }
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
