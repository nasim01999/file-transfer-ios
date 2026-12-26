import Foundation
import Combine
import UIKit
import UserNotifications
import BackgroundTasks

// مراقب الوصول: بيسأل الكمبيوتر كل شوية «فيه حاجة جديدة؟» — رسالة في الشات
// أو ملف نزل في to_phone — ولو فيه بيطلّع إشعار نظام على الموبايل.
//
// الحد الحقيقي: الإشعار بيوصل والتطبيق مفتوح أو في الخلفية ولسه عايش.
// لو التطبيق اتقفل خالص (اتشال من قائمة التطبيقات) مفيش إشعار،
// لأن ده محتاج سيرفر إشعارات (push) وشهادة مدفوعة.
//
// نفس الـendpoint اللي صفحة الموبايل بتستخدمه:
// POST /api/state?k=<token>  {id, name, peer, after_msg, after_ev}
//   -> {ok, me, files:{to:[{name,size}]}, msgs:[{id,frm,text}], ...}
final class ArrivalWatcher: ObservableObject {
    static let shared = ArrivalWatcher()

    // معرّف التحديث في الخلفية (لازم يبقى نفسه اللي في Info.plist)
    static let bgTaskId = "com.filetransfer.app.refresh"
    // معرّف الموبايل على السيرفر، بيتقري من صفحة الموبايل نفسها (localStorage ft_id)
    static let deviceIdKey = "ft_device_id"

    struct Cursor: Codable {
        var msg: Int = 0
        var files: [String] = []
        var ready: Bool = false
    }

    // عدد الجديد لكل جهاز — للشارة جوه التطبيق
    @Published private(set) var unread: [UUID: Int] = [:]

    private let storeKey = "arrival_watch_v1"
    private var cursors: [String: Cursor] = [:]
    // وقت بداية آخر سؤال لكل جهاز: بيمنع التكرار وبيمنع إن طلب متعلّق يعلّق الجهاز للأبد
    private var pollStarted: [String: Date] = [:]
    private var devices: [Device] = []
    private var timer: Timer?
    private var bg: UIBackgroundTaskIdentifier = .invalid
    private var backoffUntil: [String: Date] = [:]

    // الشاشة المفتوحة دلوقتي: منعملش إشعار لها وهي قدامه، الصفحة نفسها بتنبهه
    var openScreen: UUID?
    // لسه راجع من الخلفية: بنورّي اللي وصل وهو بعيد حتى لو الصفحة مفتوحة
    private var justResumed = false

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.timeoutIntervalForResource = 10
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    init() { load() }

    // MARK: - التشغيل

    func start(_ list: [Device]) {
        devices = list
        if timer == nil {
            let t = Timer(timeInterval: 4, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        tick()
    }

    func setDevices(_ list: [Device]) {
        devices = list
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // بعد ما نتعلم معرّف الموبايل من الصفحة
    func poke() { tick() }

    func clearUnread(_ id: UUID) {
        guard unread[id] != nil else { return }
        unread[id] = nil
        syncBadge()
    }

    private var serverId: String {
        (UserDefaults.standard.string(forKey: ArrivalWatcher.deviceIdKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func tick() {
        guard !devices.isEmpty else { return }
        // لسه ما فتحناش صفحة جهاز ولا مرة: مفيش معرّف نكلّم بيه السيرفر
        guard !serverId.isEmpty else { return }
        for d in devices { poll(d) }
    }

    // MARK: - الخلفية

    func didEnterBackground() {
        endBG()
        bg = UIApplication.shared.beginBackgroundTask(withName: "watch") { [weak self] in self?.endBG() }
        scheduleRefresh()
    }

    func willEnterForeground() {
        appBecameActive()
    }

    // رجع للتطبيق: بنسأل على طول، فأي حاجة وصلت وهو متوقف تبان دلوقتي
    // بالعداد، مش بعد أول دورة
    func appBecameActive() {
        endBG()
        pollStarted.removeAll()
        backoffUntil.removeAll()
        justResumed = true
        tick()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.justResumed = false
        }
    }

    private func endBG() {
        if bg != .invalid {
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
    }

    // تسجيل التحديث في الخلفية — بيتنادى من didFinishLaunching.
    // بنتأكد الأول إن المعرّف مكتوب في Info.plist، وإلا التسجيل بيرمي استثناء.
    func registerBackgroundTask() {
        guard let ids = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String],
              ids.contains(ArrivalWatcher.bgTaskId) else { return }
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: ArrivalWatcher.bgTaskId, using: nil) { [weak self] task in
            self?.handleRefresh(task)
        }
    }

    func scheduleRefresh() {
        guard Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") != nil else { return }
        let req = BGAppRefreshTaskRequest(identifier: ArrivalWatcher.bgTaskId)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 120)
        try? BGTaskScheduler.shared.submit(req)
    }

    private func handleRefresh(_ task: BGTask) {
        scheduleRefresh()
        task.expirationHandler = { [weak self] in self?.endBG() }
        tick()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            task.setTaskCompleted(success: true)
        }
    }

    // MARK: - السؤال

    private func poll(_ d: Device) {
        let key = d.id.uuidString
        if let t = pollStarted[key], Date().timeIntervalSince(t) < 15 { return }
        if let until = backoffUntil[key], until > Date() { return }
        guard let base = baseString(d), let token = token(d) else { return }
        guard var comps = URLComponents(string: base + "/api/state") else { return }
        comps.queryItems = [URLQueryItem(name: "k", value: token)]
        guard let url = comps.url else { return }

        let cur = cursors[key] ?? Cursor()
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "id": serverId,
            // اسم فاضي عن قصد: الجهاز مسجل باسمه من صفحة الموبايل،
            // ومش عايزين نسأل باسم تاني يغيّر الاسم اللي هو حاطه
            "name": "",
            "peer": "",
            "after_msg": cur.msg,
            "after_ev": 0
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        pollStarted[key] = Date()
        session.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self = self else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            var next = cur
            var newMsgs: [String] = []
            var newFiles: [String] = []
            var ok = false

            if code == 200, let data = data,
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               (obj["ok"] as? Bool) == true {
                ok = true
                let me = (obj["me"] as? String) ?? self.serverId
                let msgs = (obj["msgs"] as? [[String: Any]]) ?? []
                var maxMsg = cur.msg
                for m in msgs {
                    let mid = ArrivalWatcher.intValue(m["id"])
                    if mid > maxMsg { maxMsg = mid }
                    let frm = (m["frm"] as? String) ?? ""
                    let text = ((m["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    // أول مرة بنعلّم بس ومش بنبعت إشعارات لرسايل قديمة
                    if cur.ready, !text.isEmpty, frm != me, frm != self.serverId {
                        newMsgs.append(text)
                    }
                }
                next.msg = maxMsg

                let list = ((obj["files"] as? [String: Any])?["to"] as? [[String: Any]]) ?? []
                let names = list.compactMap { $0["name"] as? String }
                if cur.ready {
                    newFiles = names.filter { !cur.files.contains($0) }
                }
                next.files = Array(names.suffix(300))
                next.ready = true
            } else if code == 401 || code == 403 {
                // التوكن اتغير: نهدا ٥ دقايق
                self.backoffUntil[key] = Date().addingTimeInterval(300)
            } else {
                self.backoffUntil[key] = Date().addingTimeInterval(20)
            }

            DispatchQueue.main.async {
                self.pollStarted[key] = nil
                if ok {
                    self.backoffUntil[key] = nil
                    self.cursors[key] = next
                    self.save()
                    self.deliver(d, msgs: newMsgs, files: newFiles)
                }
            }
        }.resume()
    }

    // MARK: - الإشعار

    private func deliver(_ d: Device, msgs: [String], files: [String]) {
        guard !msgs.isEmpty || !files.isEmpty else { return }
        // قدامه على الشاشة: الصفحة نفسها بتعمل تنبيه، فمفيش داعي لإشعار فوقها
        if UIApplication.shared.applicationState == .active, openScreen == d.id, !justResumed { return }

        if !msgs.isEmpty {
            let body = msgs.count == 1
                ? ArrivalWatcher.short(msgs[0])
                : "\(msgs.count) رسائل: " + ArrivalWatcher.short(msgs[0])
            NotificationManager.arrival(title: "رسالة من الكمبيوتر 💬", body: body, device: d.name)
        }
        if !files.isEmpty {
            let body = files.count == 1
                ? ArrivalWatcher.short(files[0])
                : "\(files.count) ملفات: " + ArrivalWatcher.short(files.prefix(2).joined(separator: "، "))
            NotificationManager.arrival(title: "وصل ملف 📥", body: body, device: d.name)
        }

        unread[d.id] = (unread[d.id] ?? 0) + msgs.count + files.count
        syncBadge()
    }

    private func syncBadge() {
        let total = unread.values.reduce(0, +)
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = total
        }
    }

    // MARK: - الحفظ

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let obj = try? JSONDecoder().decode([String: Cursor].self, from: data) else { return }
        cursors = obj
    }

    private func save() {
        if let data = try? JSONEncoder().encode(cursors) {
            UserDefaults.standard.set(data, forKey: storeKey)
        }
    }

    // MARK: - مساعدات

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

    static func intValue(_ v: Any?) -> Int {
        if let n = v as? NSNumber { return n.intValue }
        if let i = v as? Int { return i }
        if let s = v as? String, let i = Int(s) { return i }
        return 0
    }

    static func short(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count > 90 ? String(t.prefix(90)) + "…" : t
    }
}
