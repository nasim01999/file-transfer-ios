import UIKit
import UserNotifications

// الإشعارات اللي بتظهر والتطبيق مفتوح (banner) بدل ما تتكتب في السجل بس
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                               willPresent notification: UNNotification,
                               withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                               didReceive response: UNNotificationResponse,
                               withCompletionHandler completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

enum NotificationManager {
    static func setup() {
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        scheduleExpiryReminders()
    }

    // رسالة أو ملف وصل من الكمبيوتر
    static func arrival(title: String, body: String, device: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.threadIdentifier = "arrival"
        c.userInfo = ["device": device]
        let t = UNTimeIntervalNotificationTrigger(timeInterval: 0.6, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: t))
    }

    static func uploadDone(count: Int, device: String) {
        let c = UNMutableNotificationContent()
        c.title = "الرفع خلص ✅"
        c.body = "\(count) ملف اتبعت لـ \(device)"
        c.sound = .default
        let t = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: t))
    }

    // لما الرفع يفشل والتطبيق مش مفتوح قدامه
    static func uploadFailed(count: Int, device: String) {
        let c = UNMutableNotificationContent()
        c.title = "الرفع مكملش ⚠️"
        c.body = "\(count) ملف مش اتبعت لـ \(device). افتح التطبيق وجرّب تاني."
        c.sound = .default
        let t = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: t))
    }

    // تاريخ انتهاء صلاحية التطبيق (مأخوذ من شهادة التوقيع اللي Sideloadly حطها)
    static func provisionExpiry() -> Date? {
        guard let p = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision"),
              let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
              let s = String(data: data, encoding: .isoLatin1),
              let a = s.range(of: "<?xml"),
              let b = s.range(of: "</plist>") else { return nil }
        let xml = String(s[a.lowerBound..<b.upperBound])
        guard let xd = xml.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: xd, options: [], format: nil) as? [String: Any],
              let d = plist["ExpirationDate"] as? Date else { return nil }
        return d
    }

    static func scheduleExpiryReminders() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["exp48", "exp4"])
        guard let exp = provisionExpiry() else { return }
        let items: [(String, TimeInterval, String)] = [
            ("exp48", 172800, "التطبيق هيقف بعد يومين. وصّل الآيفون بالكمبيوتر وجدّده من Sideloadly."),
            ("exp4", 14400, "التطبيق هيقف بعد ساعات! جدّده من Sideloadly دلوقتي.")
        ]
        for (id, lead, text) in items {
            let wait = exp.addingTimeInterval(-lead).timeIntervalSinceNow
            if wait < 5 { continue }
            let c = UNMutableNotificationContent()
            c.title = "نقل ملفات"
            c.body = text
            c.sound = .default
            let t = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: c, trigger: t))
        }
    }
}

// متابعة الرفع: بيمنع قفل الشاشة وقت الرفع، بيقول للمستخدم يسيب التطبيق مفتوح،
// وبيبان لما الرفع يفشل أو يتقطع بدل ما يفضل ساكت
final class UploadMonitor: ObservableObject {
    static let shared = UploadMonitor()

    enum State: Equatable {
        case idle
        case running
        case failed(Int)
        case interrupted
    }

    @Published private(set) var state: State = .idle

    private static let pendingKey = "upload_unfinished"
    private var bg: UIBackgroundTaskIdentifier = .invalid
    private var leftApp = false

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    // الرفع بدأ: علّم إن فيه رفع مفتوح (لو التطبيق اتقفل في النص هنعرف بعدين)
    func begin() {
        DispatchQueue.main.async {
            self.state = .running
            self.leftApp = false
            UserDefaults.standard.set(true, forKey: UploadMonitor.pendingKey)
            UIApplication.shared.isIdleTimerDisabled = true
            if self.bg == .invalid {
                self.bg = UIApplication.shared.beginBackgroundTask(withName: "upload") { [weak self] in self?.endBG() }
            }
        }
    }

    // الرفع خلص: count نجح، failed فشل. more = فيه ملفات لسه في الطابور
    func end(count: Int, failed: Int, device: String, more: Bool = false) {
        DispatchQueue.main.async {
            self.stopKeepAwake()
            UserDefaults.standard.removeObject(forKey: UploadMonitor.pendingKey)
            if failed > 0 {
                self.state = .failed(failed)
                if UIApplication.shared.applicationState == .active {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                } else if !more {
                    NotificationManager.uploadFailed(count: failed, device: device)
                }
                return
            }
            self.state = .idle
            guard count > 0 else { return }
            if UIApplication.shared.applicationState == .active {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else if !more {
                NotificationManager.uploadDone(count: count, device: device)
            }
        }
    }

    func appMovedToBackground() {
        if isRunning { leftApp = true }
    }

    // رجع للتطبيق: لو الرفع لسه مخلصش بعد 3 ثواني يبقى اتقطع
    func appReturnedToForeground() {
        guard leftApp else { return }
        leftApp = false
        guard isRunning else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard self.isRunning else { return }
            self.stopKeepAwake()
            UserDefaults.standard.removeObject(forKey: UploadMonitor.pendingKey)
            self.state = .interrupted
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    func clear() { state = .idle }

    func reset() {
        DispatchQueue.main.async {
            self.stopKeepAwake()
            UserDefaults.standard.removeObject(forKey: UploadMonitor.pendingKey)
            self.state = .idle
        }
    }

    // اتقفل التطبيق وهو بيرفع؟ (بنقراها وقت الفتح)
    static func takeUnfinishedFlag() -> Bool {
        let had = UserDefaults.standard.bool(forKey: pendingKey)
        if had { UserDefaults.standard.removeObject(forKey: pendingKey) }
        return had
    }

    private func stopKeepAwake() {
        UIApplication.shared.isIdleTimerDisabled = false
        endBG()
    }

    private func endBG() {
        if bg != .invalid {
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
    }
}
