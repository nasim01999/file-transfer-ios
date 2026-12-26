import SwiftUI
import UIKit
import WebKit
import UniformTypeIdentifiers

let uploadHookJS = """
(function(){
 if(window.__ftHook)return; window.__ftHook=true;
 var of=window.fetch, active=0, started=false, done=0, failed=0, timer=null;
 var TIMEOUT=600000;
 function post(o){try{window.webkit.messageHandlers.ft.postMessage(o)}catch(e){}}
 function finish(){ if(active>0)return; if(started){ started=false; var n=done, f=failed; done=0; failed=0; post({t:"end",n:n,f:f}); } }
 window.fetch=function(input,init){
  var u=(typeof input==="string")?input:((input&&input.url)||"");
  if(u.indexOf("/api/up")<0) return of.apply(this,arguments);
  if(!started){started=true; done=0; failed=0; post({t:"start"});}
  active++; clearTimeout(timer);
  var isDone=u.indexOf("/api/up-done")>=0;
  var settled=false, wd=null, ctrl=null, opts=init;
  try{
   if(window.AbortController){
    ctrl=new AbortController();
    opts=Object.assign({}, init||{});
    opts.signal=ctrl.signal;
   }
  }catch(e){}
  function fin(ok){
   if(settled)return; settled=true;
   if(wd)clearTimeout(wd);
   active--; if(isDone&&ok)done++; if(!ok)failed++;
   clearTimeout(timer); timer=setTimeout(finish,3000);
  }
  var p=of.call(this,input,opts);
  wd=setTimeout(function(){
   if(settled)return;
   if(ctrl){try{ctrl.abort()}catch(e){}}
   fin(false);
  },TIMEOUT);
  p.then(function(r){fin(!!(r&&r.ok))},function(){fin(false)});
  return p;
 };
})();
"""

struct WebScreen: View {
    let device: Device
    let onClose: () -> Void
    let onSwitch: (Device) -> Void
    let onEditLink: () -> Void
    let onDropFiles: ([IncomingFile]) -> Void
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var status: StatusChecker
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var monitor = UploadMonitor.shared
    @State private var failed = false
    @State private var loading = true
    @State private var reload = 0

    private var others: [Device] { store.devices.filter { $0.id != device.id } }

    // الهوست اللي اتقرن بيه الجهاز. الويب فيو مش بيفتح غيره
    private var allowedHost: String { URL(string: device.url)?.host ?? "" }

    private var startURL: URL {
        deviceURL(device) ?? URL(string: device.url) ?? URL(string: "about:blank")!
    }

    private var dotState: DeviceStatus? {
        if failed { return .unreachable }
        return status.state[device.id]
    }

    private struct FailureInfo {
        let count: Int
        let interrupted: Bool
    }

    private var uploadFailure: FailureInfo? {
        switch monitor.state {
        case .failed(let n): return FailureInfo(count: n, interrupted: false)
        case .interrupted: return FailureInfo(count: 0, interrupted: true)
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                ZStack(alignment: .bottom) {
                    WebView(url: startURL,
                            allowedHost: allowedHost,
                            deviceName: device.name,
                            reload: reload,
                            onClose: onClose,
                            onDropFiles: onDropFiles,
                            onFail: { failed = true; loading = false },
                            onLoaded: { failed = false; loading = false })
                    if loading && !failed {
                        ProgressView().tint(Theme.accent).scaleEffect(1.4).allowsHitTesting(false)
                    }
                    if failed { errorView }
                    if monitor.isRunning && !failed { uploadBanner }
                }
            }
            if !failed, let f = uploadFailure { failureCard(f) }
        }
        .onChange(of: scenePhase) { p in
            switch p {
            case .active: monitor.appReturnedToForeground()
            case .background: monitor.appMovedToBackground()
            default: break
            }
        }
        .onAppear { ArrivalWatcher.shared.openScreen = device.id }
        .onDisappear {
            if ArrivalWatcher.shared.openScreen == device.id { ArrivalWatcher.shared.openScreen = nil }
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
                StatusDot(state: dotState)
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
                            Text(statusText(o) + o.name)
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

    private func statusText(_ d: Device) -> String {
        switch status.state[d.id] {
        case .online?: return "🟢 "
        case .unreachable?, .tokenChanged?, .noLocalNetwork?: return "🔴 "
        default: return "⚪️ "
        }
    }

    // شريط وقت الرفع: التطبيق لازم يفضل مفتوح
    private var uploadBanner: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Theme.onAccent)
            Text("الرفع شغال — سيب التطبيق مفتوح لحد ما يخلص")
                .font(.footnote).bold().foregroundColor(Theme.onAccent)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Theme.accent).cornerRadius(14)
        .padding(.horizontal, 16).padding(.bottom, 18)
        .allowsHitTesting(false)
    }

    private func failureCard(_ f: FailureInfo) -> some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 34)).foregroundColor(Color(red: 0.9, green: 0.4, blue: 0.36))
                Text(f.interrupted ? "الرفع اتقطع" : "الرفع مكملش")
                    .font(.headline).bold().foregroundColor(Theme.txt)
                Text(f.interrupted
                     ? "التطبيق قفل والرفع كان لسه شغال. الملفات اللي خلصت موجودة على الكمبيوتر، والباقي لأ."
                     : "\(f.count) ملف مش اتبعت. الملفات اللي خلصت موجودة على الكمبيوتر، والباقي جرّب تبعته تاني.")
                    .font(.footnote).foregroundColor(Theme.mut).multilineTextAlignment(.center)
                Button { retry() } label: {
                    Text("جرّب تاني").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                        .background(Theme.accent).cornerRadius(14).foregroundColor(Theme.onAccent)
                }
                Button { monitor.clear() } label: {
                    Text("بعدين").frame(maxWidth: .infinity).padding(14)
                        .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                }
            }
            .padding(22)
            .background(Theme.card)
            .cornerRadius(20)
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line, lineWidth: 1))
            .padding(28)
        }
    }

    private func retry() {
        monitor.clear()
        failed = false
        loading = true
        reload += 1
        status.refresh([device])
    }

    private var errorView: some View {
        let st = status.state[device.id]
        return ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: st == .noLocalNetwork ? "lock.slash" : "wifi.exclamationmark")
                    .font(.system(size: 44)).foregroundColor(Theme.mut)
                Text(errorTitle(st)).font(.title3).bold().foregroundColor(Theme.txt)
                    .multilineTextAlignment(.center)
                Text(errorDetail(st)).foregroundColor(Theme.mut).multilineTextAlignment(.center)
                Button { retry() } label: {
                    Text("إعادة المحاولة").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                        .background(Theme.accent).cornerRadius(14)
                        .foregroundColor(Theme.onAccent)
                }
                Button(action: onEditLink) {
                    Text("تعديل الرابط").frame(maxWidth: .infinity).padding(14)
                        .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                }
                Button(action: onClose) {
                    Text("رجوع للأجهزة").frame(maxWidth: .infinity).padding(14)
                        .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                }
            }
            .padding(28)
        }
    }

    private func errorTitle(_ st: DeviceStatus?) -> String {
        switch st {
        case .tokenChanged?: return "الرابط أو التوكن اتغير"
        case .noLocalNetwork?: return "مش مسموح يوصل للشبكة المحلية"
        default: return "مش قادر يوصل لـ «\(device.name)»"
        }
    }

    private func errorDetail(_ st: DeviceStatus?) -> String {
        switch st {
        case .tokenChanged?:
            return "الكمبيوتر بقى بيرفض الرابط القديم. من البرنامج على الكمبيوتر اطلع الكيو آر الجديد، أو دوس «تعديل الرابط» وحطّ الرابط الجديد."
        case .noLocalNetwork?:
            return "الإعدادات ← نقل ملفات ← الشبكة المحلية، وشغّل الإذن. بعدها دوس «إعادة المحاولة»."
        default:
            return "اتأكد إن الكمبيوتر شغال والبرنامج مفتوح عليه، وإن الموبايل على نفس الشبكة."
        }
    }
}

struct WebView: UIViewRepresentable {
    let url: URL
    let allowedHost: String
    let deviceName: String
    let reload: Int
    let onClose: () -> Void
    let onDropFiles: ([IncomingFile]) -> Void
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
        // السحب والإفلات جوه الصفحة نفسها (الويب فيو بياكل أي دروب فوقه)
        w.addInteraction(UIDropInteraction(delegate: context.coordinator))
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

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler, UIDropInteractionDelegate {
        var parent: WebView
        var lastReload: Int
        private var dests: [ObjectIdentifier: URL] = [:]

        init(_ p: WebView) {
            parent = p
            lastReload = p.reload
        }

        private var host: String { parent.allowedHost.lowercased() }

        // MARK: - السحب والإفلات على الصفحة

        func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
            session.hasItemsConforming(toTypeIdentifiers: [UTType.fileURL.identifier, UTType.image.identifier, UTType.data.identifier])
        }

        func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
            UIDropProposal(operation: .copy)
        }

        func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
            let providers = session.items.map { $0.itemProvider }
            collectDropFiles(providers) { [weak self] files in
                guard let self = self else { return }
                DispatchQueue.main.async { self.parent.onDropFiles(files) }
            }
        }

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let d = message.body as? [String: Any], let t = d["t"] as? String else { return }
            if t == "start" {
                UploadMonitor.shared.begin()
            } else if t == "end" {
                let n = (d["n"] as? Int) ?? 0
                let f = (d["f"] as? Int) ?? 0
                UploadMonitor.shared.end(count: n, failed: f, device: parent.deviceName)
            }
        }

        func load(_ w: WKWebView, _ url: URL) {
            w.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
        }

        // بس الجهاز اللي اتقرن. أي موقع تاني بيتقفل أو يتفتح في سفاري
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let u = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let main = navigationAction.targetFrame?.isMainFrame ?? true

            // ملف بيتسحب أو بيتفتح على التطبيق: بنرفعه، مش بنعرضه
            if u.isFileURL {
                decisionHandler(.cancel)
                IncomingRouter.dispatch(u)
                return
            }

            // زرار «الأجهزة» جوه صفحة الموبايل بيرجّع لقايمة التطبيق
            if main, u.path == "/hub" {
                decisionHandler(.cancel)
                parent.onClose()
                return
            }

            guard let h = u.host else {
                let s = u.scheme?.lowercased() ?? ""
                decisionHandler((s == "about" || s == "data" || s == "blob") ? .allow : .cancel)
                return
            }

            if h.lowercased() == host, !host.isEmpty {
                decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
                return
            }

            decisionHandler(.cancel)
            if main, navigationAction.navigationType == .linkActivated,
               let s = u.scheme?.lowercased(), s == "http" || s == "https" {
                UIApplication.shared.open(u)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let rh = navigationResponse.response.url?.host, rh.lowercased() != host {
                decisionHandler(.cancel)
                return
            }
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
            if let rh = response.url?.host, rh.lowercased() != host {
                completionHandler(nil)
                return
            }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            // اسم الملف بس، من غير أي مسار جواه
            var name = (suggestedFilename as NSString).lastPathComponent
            if name.isEmpty || name == "." || name == ".." { name = "file" }
            let d = dir.appendingPathComponent(name)
            dests[ObjectIdentifier(download)] = d
            completionHandler(d)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let d = dests.removeValue(forKey: ObjectIdentifier(download)) else { return }
            let vc = UIActivityViewController(activityItems: [d], applicationActivities: nil)
            topViewController()?.present(vc, animated: true)
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            dests.removeValue(forKey: ObjectIdentifier(download))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoaded()
            // معرّف الموبايل اللي الصفحة بتخزنه: بنحتاجه عشان الإشعارات
            // تعرف مين بتبعت لمين وهي في الخلفية
            webView.evaluateJavaScript("(function(){try{return localStorage.getItem('ft_id')||''}catch(e){return ''}})()") { v, _ in
                guard let s = v as? String, !s.isEmpty else { return }
                UserDefaults.standard.set(s, forKey: ArrivalWatcher.deviceIdKey)
                ArrivalWatcher.shared.poke()
            }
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
            guard let u = navigationAction.request.url else { return nil }
            if let h = u.host, h.lowercased() == host, !host.isEmpty {
                webView.load(navigationAction.request)
            } else if let s = u.scheme?.lowercased(), s == "http" || s == "https" {
                UIApplication.shared.open(u)
            }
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

        // الكاميرا والمايك لصفحة الجهاز اللي اتقرن بس
        @available(iOS 15.0, *)
        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            let ok = !host.isEmpty
                && origin.host.lowercased() == host
                && origin.protocol.lowercased() == "http"
            decisionHandler(ok ? .grant : .deny)
        }
    }
}
