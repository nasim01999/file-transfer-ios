import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - الملف اللي جاي من الشير شيت

struct IncomingFile: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let name: String
    let size: Int64

    static func == (a: IncomingFile, b: IncomingFile) -> Bool { a.id == b.id }
}

func sizeText(_ n: Int64) -> String {
    if n >= 1024 * 1024 * 1024 {
        return String(format: "%.1f جيجا", Double(n) / 1073741824.0)
    }
    if n >= 1024 * 1024 {
        return String(format: "%.1f ميجا", Double(n) / 1048576.0)
    }
    if n >= 1024 {
        return String(format: "%.0f كيلو", Double(n) / 1024.0)
    }
    return "\(n) بايت"
}

// بناخد نسخة من الملف جوه التطبيق: كده نقدر نعيد المحاولة حتى لو التطبيق
// اللي بعته اتقفل، ومش محتاجين صلاحية الوصول للملف الأصلي بعد كده
enum IncomingInbox {
    static func take(_ url: URL) -> IncomingFile? {
        guard url.isFileURL else { return nil }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("incoming", isDirectory: true)
        // تنظيف: أي نسخة قديمة بقالها أكتر من يوم بتتشال
        if let old = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) {
            for u in old {
                let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let d = d, Date().timeIntervalSince(d) > 86400 { try? fm.removeItem(at: u) }
            }
        }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        var name = url.lastPathComponent
        if name.isEmpty || name == "." || name == ".." { name = "ملف" }
        let dest = folder.appendingPathComponent(name)

        // الملف ممكن يكون بره صندوق التطبيق: بنطلب الصلاحية وبعدين ننسخه
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        // الملف ده جاي من تطبيق تاني أو من الملفات: مش كل الطرق بتشتغل مع كل مصدر،
        // فبنجرب النسخ، وبعده نقرا البايتات ونكتبها بنفسنا.
        // مش بنعمل نقل أبدًا: مش عايزين ناكل ملف من صندوق تطبيق تاني.
        if !copyInto(url, dest) {
            if let data = try? Data(contentsOf: url) {
                try? data.write(to: dest, options: .atomic)
            }
        }
        guard fm.fileExists(atPath: dest.path) else { return nil }

        let attrs = try? fm.attributesOfItem(atPath: dest.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return IncomingFile(url: dest, name: name, size: size)
    }

    private static func copyInto(_ src: URL, _ dest: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try? fm.removeItem(at: dest) }
        do {
            try fm.copyItem(at: src, to: dest)
            return true
        } catch {}
        // نسخة منسّقة: بتشتغل مع ملفات iCloud ومزوّدي الملفات لما النسخ العادي يفشل
        var coordError: NSError?
        var ok = false
        NSFileCoordinator().coordinate(readingItemAt: src, options: [], error: &coordError) { readURL in
            do {
                try fm.copyItem(at: readURL, to: dest)
                ok = true
            } catch {}
        }
        return ok
    }
}

// MARK: - وصول الملف للتطبيق

// بنحوّل اللي بيتسحب أو بيتشارك (ملفات أو بيانات من تطبيق تاني) لملفات جوه التطبيق.
// السحب والإفلات بيوصل من شاشتين: قايمة الأجهزة وصفحة الجهاز، فالمساعدة هنا.
func collectDropFiles(_ providers: [NSItemProvider], _ done: @escaping ([IncomingFile]) -> Void) {
    guard !providers.isEmpty else {
        done([])
        return
    }
    let group = DispatchGroup()
    let lock = NSLock()
    var taken: [IncomingFile] = []

    for p in providers {
        group.enter()
        // بناخد نسخة جوه التطبيق على طول: رابط السحب بيبقى صالح لحظتها بس
        let finish: (URL?) -> Void = { url in
            if let url = url, let f = IncomingInbox.take(url) {
                lock.lock()
                taken.append(f)
                lock.unlock()
            }
            group.leave()
        }
        takeFromProvider(p, finish)
    }

    group.notify(queue: .main) { done(taken) }
}

// الأول بنطلب من التطبيق التاني نسخة كاملة من الملف (بتشتغل مع أي تطبيق)،
// ولو مش متاحة بناخد رابط الملف نفسه، ولو ده فشل بناخد البايتات ونكتبها بنفسنا.
// المهم: بننسخ، مش بنفتح.
private func takeFromProvider(_ p: NSItemProvider, _ finish: @escaping (URL?) -> Void) {
    var done = false
    let once: (URL?) -> Void = { url in
        if done { return }
        done = true
        finish(url)
    }
    p.loadFileRepresentation(forTypeIdentifier: UTType.item.identifier) { url, _ in
        if let url = url {
            once(url)
            return
        }
        guard p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            takeRawData(p, once)
            return
        }
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            if let data = item as? Data, let u = URL(dataRepresentation: data, relativeTo: nil) {
                once(u)
            } else if let u = item as? URL {
                once(u)
            } else if let s = item as? String, let u = URL(string: s) {
                once(u)
            } else {
                takeRawData(p, once)
            }
        }
    }
}

// آخر حل: مفيش ملف ولا رابط، بس فيه بيانات (صور مثلًا) — بنكتبها في ملف مؤقت
private func takeRawData(_ p: NSItemProvider, _ once: @escaping (URL?) -> Void) {
    p.loadItem(forTypeIdentifier: UTType.data.identifier, options: nil) { item, _ in
        guard let data = item as? Data, !data.isEmpty else {
            once(nil)
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var name = p.suggestedName ?? "file"
        if name.isEmpty || name == "." || name == ".." { name = "file" }
        let dest = dir.appendingPathComponent(name)
        do {
            try data.write(to: dest, options: .atomic)
            once(dest)
        } catch {
            once(nil)
        }
    }
}

// iOS بتسلّم الملف في مكانين (onOpenURL والـAppDelegate)، فبنمرّره من مكان واحد
// وبنمنع التكرار، وبنحتفظ باللي جه قبل ما الشاشة تجهز
extension Notification.Name {
    static let ftIncoming = Notification.Name("ftIncoming")
}

// iOS بتسلّم الملفات ملف ملف. بنلمّهم في دفعة واحدة قصيرة (نص ثانية)
// عشان لو شارك ٣ ملفات تطلع شاشة اختيار الجهاز مرة واحدة، مش ٣ مرات.
enum IncomingRouter {
    private static var pending: URL?
    private static var batch: [URL] = []
    private static var timer: Timer?
    private static var lastURL = ""
    private static var lastAt = Date.distantPast

    static func dispatch(_ url: URL) {
        pending = url
        // نفس الملف بيوصل من onOpenURL ومن الـAppDelegate: بنعمل مرة واحدة بس
        let s = url.absoluteString
        if s == lastURL, Date().timeIntervalSince(lastAt) < 3 { return }
        lastURL = s
        lastAt = Date()

        if !batch.contains(where: { $0.absoluteString == s }) { batch.append(url) }
        timer?.invalidate()
        let t = Timer(timeInterval: 0.45, repeats: false) { _ in flush() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private static func flush() {
        let all = batch
        batch = []
        timer = nil
        guard !all.isEmpty else { return }
        NotificationCenter.default.post(name: .ftIncoming, object: all)
    }

    static func takePending() -> URL? {
        let u = pending
        pending = nil
        return u
    }
}

final class IncomingAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        ArrivalWatcher.shared.registerBackgroundTask()
        return true
    }

    func application(_ application: UIApplication, open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        IncomingRouter.dispatch(url)
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        ArrivalWatcher.shared.didEnterBackground()
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        ArrivalWatcher.shared.willEnterForeground()
    }
}

// MARK: - الرفع من غير صفحة الويب

// نفس اللي صفحة الموبايل بتعمله بالظبط، بس من التطبيق:
// GET  /api/up-status  ?dir=from&name=..            -> {offset}
// POST /api/up         ?dir=from&name=..&offset=..  -> {offset}  (409 = {offset} من السيرفر)
// POST /api/up-done    ?dir=from&name=..            -> {ok,name,size}
// التوكن بيتبعت في نفس مكانه في الصفحة: ?k=<token>
final class NativeUploader: ObservableObject {
    static let shared = NativeUploader()

    struct Failure: Identifiable {
        let id = UUID()
        let file: IncomingFile
        let device: Device
        let message: String
    }

    struct UploadError: Error {
        let text: String
        let fatal: Bool
    }

    @Published private(set) var sending: String?
    @Published private(set) var progress: Double = 0
    @Published private(set) var queued: Int = 0
    @Published var failure: Failure?

    private var queue: [(IncomingFile, Device)] = []
    private var busy = false
    private let chunk = 4 * 1024 * 1024

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 600
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    var isRunning: Bool { sending != nil }

    func enqueue(_ file: IncomingFile, _ device: Device) {
        enqueue([file], device)
    }

    // كذا ملف مرة واحدة: بيروحوا ورا بعض لنفس الجهاز
    func enqueue(_ files: [IncomingFile], _ device: Device) {
        guard !files.isEmpty else { return }
        DispatchQueue.main.async {
            for f in files { self.queue.append((f, device)) }
            self.queued = self.queue.count
            self.pump()
        }
    }

    func retry() {
        guard let f = failure else { return }
        failure = nil
        enqueue(f.file, f.device)
    }

    func dismiss() { failure = nil }

    private func pump() {
        guard !busy, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        queued = queue.count
        busy = true
        sending = next.0.name
        progress = 0
        UploadMonitor.shared.begin()
        let file = next.0
        let device = next.1
        Task { [weak self] in
            guard let self = self else { return }
            do {
                _ = try await self.upload(file, device)
                DispatchQueue.main.async {
                    UploadMonitor.shared.end(count: 1, failed: 0, device: device.name, more: !self.queue.isEmpty)
                    // خلص: نشيل النسخة المؤقتة
                    try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
                    self.finish()
                }
            } catch {
                let msg = (error as? UploadError)?.text ?? "الرفع مكملش"
                DispatchQueue.main.async {
                    UploadMonitor.shared.end(count: 1, failed: 1, device: device.name, more: !self.queue.isEmpty)
                    self.failure = Failure(file: file, device: device, message: msg)
                    self.finish()
                }
            }
        }
    }

    private func finish() {
        busy = false
        sending = nil
        progress = 0
        pump()
    }

    // MARK: الرفع نفسه

    private func upload(_ file: IncomingFile, _ device: Device) async throws -> String {
        guard let base = baseString(device), let token = token(device) else {
            throw UploadError(text: "الرابط مش مظبوط. عدّل الرابط وجرّب تاني.", fatal: true)
        }
        let name = file.name
        let qName = enc(name)
        let qToken = enc(token)

        var offset: Int64 = 0
        let st = try await getJSON(base + "/api/up-status?dir=from&name=" + qName + "&k=" + qToken)
        offset = num(st["offset"])
        if offset < 0 { offset = 0 }

        // السيرفر عنده جزء أكبر من الملف (ملف قديم بنفس الاسم): نصفّره ونبدأ من الأول
        if offset > file.size {
            _ = try? await post(base + "/api/up-reset?dir=from&name=" + qName + "&k=" + qToken, body: Data())
            offset = 0
        }

        let fh = try FileHandle(forReadingFrom: file.url)
        defer { try? fh.close() }

        while offset < file.size {
            let want = Int(min(Int64(chunk), file.size - offset))
            try fh.seek(toOffset: UInt64(offset))
            let data = fh.readData(ofLength: want)
            if data.isEmpty {
                throw UploadError(text: "الملف اتقفل قبل ما يخلص", fatal: true)
            }
            let chunkURL = base + "/api/up?dir=from&name=" + qName + "&offset=" + String(offset) + "&k=" + qToken

            var done = false
            var tries = 0
            var lastText = ""
            while !done && tries < 6 {
                do {
                    let (code, obj) = try await post(chunkURL, body: data)
                    switch code {
                    case 200, 409:
                        // 409: السيرفر بيقول عنده لحد فين، بنكمل من عنده
                        offset = num(obj["offset"])
                        done = true
                    case 413:
                        throw UploadError(text: "الملف كبير على الكمبيوتر", fatal: true)
                    case 507:
                        throw UploadError(text: "المساحة على الكمبيوتر قربت تخلص", fatal: true)
                    case 401, 403:
                        throw UploadError(text: "الرابط أو التوكن اتغير. اطلع كيو آر جديد من البرنامج.", fatal: true)
                    default:
                        throw UploadError(text: "خطأ \(code)", fatal: false)
                    }
                } catch let e as UploadError {
                    if e.fatal { throw e }
                    lastText = e.text
                } catch {
                    lastText = "الاتصال قطع"
                }
                tries += 1
                if !done {
                    try? await Task.sleep(nanoseconds: UInt64(800_000_000) * UInt64(tries))
                }
            }
            if !done {
                throw UploadError(text: lastText.isEmpty ? "الاتصال قطع" : lastText, fatal: true)
            }
            DispatchQueue.main.async {
                self.progress = Double(offset) / Double(max(1, file.size))
            }
        }

        let (code, obj) = try await post(base + "/api/up-done?dir=from&name=" + qName + "&k=" + qToken, body: Data())
        if code == 200, (obj["ok"] as? Bool) == true {
            return (obj["name"] as? String) ?? name
        }
        let msg = (obj["error"] as? String) ?? "فشل الرفع"
        throw UploadError(text: msg, fatal: true)
    }

    private func getJSON(_ urlString: String) async throws -> [String: Any] {
        guard let u = URL(string: urlString) else {
            throw UploadError(text: "الرابط مش مظبوط", fatal: true)
        }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 || code == 403 {
            throw UploadError(text: "الرابط أو التوكن اتغير. اطلع كيو آر جديد من البرنامج.", fatal: true)
        }
        guard code == 200 else {
            throw UploadError(text: "مش قادر يوصل للكمبيوتر", fatal: true)
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func post(_ urlString: String, body: Data) async throws -> (Int, [String: Any]) {
        guard let u = URL(string: urlString) else {
            throw UploadError(text: "الرابط مش مظبوط", fatal: true)
        }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, obj)
    }

    private func baseString(_ d: Device) -> String? {
        guard let u = URL(string: d.url), let s = u.scheme, let h = u.host else { return nil }
        let host = h.contains(":") ? "[\(h)]" : h
        if let p = u.port { return "\(s)://\(host):\(p)" }
        return "\(s)://\(host)"
    }

    private func token(_ d: Device) -> String? {
        if let t = TokenStore.token(for: d.id), !t.isEmpty { return t }
        if let t = splitToken(d.url).token, !t.isEmpty { return t }
        return nil
    }

    // نفس encodeURIComponent اللي في الصفحة: حروف إنجليزي وأرقام و -._~ بس،
    // وأي حرف تاني (عربي مثلًا) بيتحوّل %XX
    private func enc(_ s: String) -> String {
        let a = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return s.addingPercentEncoding(withAllowedCharacters: a) ?? s
    }

    private func num(_ v: Any?) -> Int64 {
        if let n = v as? NSNumber { return n.int64Value }
        if let d = v as? Double { return Int64(d) }
        if let i = v as? Int { return Int64(i) }
        if let s = v as? String, let i = Int64(s) { return i }
        return 0
    }
}

// MARK: - شيت اختيار الجهاز

struct SendSheet: View {
    let files: [IncomingFile]
    let onScan: () -> Void
    let onCancel: () -> Void
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var status: StatusChecker
    @ObservedObject private var uploader = NativeUploader.shared

    var body: some View {
        ZStack {
            Theme.card.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("ابعت الملف فين؟").font(.title3).bold().foregroundColor(Theme.txt)

                HStack(spacing: 10) {
                    Image(systemName: files.count > 1 ? "doc.on.doc.fill" : "doc.fill")
                        .font(.system(size: 18)).foregroundColor(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleText).font(.footnote).bold().foregroundColor(Theme.txt).lineLimit(1)
                        Text(sizeText(totalSize)).font(.caption).foregroundColor(Theme.mut)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.fill).cornerRadius(12)

                if store.devices.isEmpty {
                    VStack(spacing: 12) {
                        Text("لسه مفيش أجهزة محفوظة").font(.footnote).foregroundColor(Theme.mut)
                        Button(action: onScan) {
                            HStack(spacing: 8) {
                                Image(systemName: "qrcode.viewfinder").font(.system(size: 18))
                                Text("سكان QR").font(.system(size: 17, weight: .bold))
                            }
                            .foregroundColor(Theme.onAccent)
                            .frame(maxWidth: .infinity).padding(.vertical, 15)
                            .background(Theme.accent).cornerRadius(14)
                        }
                        Text("افتح البرنامج على الكمبيوتر، سكان الكيو آر اللي فيه، وبعدها ابعت الملف تاني.")
                            .font(.caption).foregroundColor(Theme.mut).multilineTextAlignment(.center)
                    }
                    .padding(.top, 4)
                } else {
                    if uploader.isRunning {
                        Text("فيه رفع شغال دلوقتي — الملف ده هيتبعت لوحده بعد ما يخلص.")
                            .font(.caption).foregroundColor(Theme.mut)
                    }
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(store.devices) { d in row(d) }
                        }
                    }
                    Text("الملف بيروح لفولدر from_phone على الكمبيوتر.")
                        .font(.caption).foregroundColor(Theme.mut)
                }

                Button(action: onCancel) {
                    Text("إلغاء").frame(maxWidth: .infinity).padding(14)
                        .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                }
            }
            .padding(20)
        }
        .onAppear { status.refresh(store.devices) }
    }

    private var titleText: String {
        if files.count == 1 { return files[0].name }
        return "\(files.count) ملفات"
    }

    private var totalSize: Int64 {
        files.reduce(0) { $0 + $1.size }
    }

    private func row(_ d: Device) -> some View {
        Button {
            uploader.enqueue(files, d)
            onCancel()
        } label: {
            HStack(spacing: 12) {
                StatusDot(state: status.state[d.id])
                Image(systemName: store.icon(for: d))
                    .font(.system(size: 18)).foregroundColor(store.color(for: d))
                    .frame(width: 38, height: 38)
                    .background(store.color(for: d).opacity(0.15)).cornerRadius(12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name).font(.footnote).bold().foregroundColor(Theme.txt).lineLimit(1)
                    Text(hostText(d.url)).font(.caption).foregroundColor(Theme.mut).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "paperplane.fill").font(.system(size: 14)).foregroundColor(Theme.accent)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(Theme.fill).cornerRadius(12)
        }
    }
}

// MARK: - شريط الرفع وكارت الفشل (بره شاشة الويب)

struct UploadBanner: View {
    @ObservedObject var uploader: NativeUploader
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Theme.onAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text("بيبعت \(uploader.sending ?? "")")
                    .font(.footnote).bold().foregroundColor(Theme.onAccent).lineLimit(1)
                Text("سيب التطبيق مفتوح لحد ما يخلص")
                    .font(.caption2).foregroundColor(Theme.onAccent.opacity(0.85))
            }
            Spacer(minLength: 0)
            Text("\(Int(uploader.progress * 100))%")
                .font(.footnote).bold().foregroundColor(Theme.onAccent)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Theme.accent).cornerRadius(14)
        .padding(.horizontal, 16).padding(.top, 10)
    }
}

struct UploadFailureCard: View {
    @ObservedObject var uploader: NativeUploader
    var body: some View {
        if let f = uploader.failure {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 34)).foregroundColor(Color(red: 0.9, green: 0.4, blue: 0.36))
                    Text("الملف مبعوتش").font(.headline).bold().foregroundColor(Theme.txt)
                    Text(f.file.name).font(.footnote).bold().foregroundColor(Theme.txt).lineLimit(1)
                    Text(f.message)
                        .font(.footnote).foregroundColor(Theme.mut).multilineTextAlignment(.center)
                    Button { uploader.retry() } label: {
                        Text("جرّب تاني").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                            .background(Theme.accent).cornerRadius(14).foregroundColor(Theme.onAccent)
                    }
                    Button { uploader.dismiss() } label: {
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
    }
}
