import UIKit
import UserNotifications

enum NotificationManager {
    static func setup() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        scheduleExpiryReminders()
    }

    static func uploadDone(count: Int, device: String) {
        let c = UNMutableNotificationContent()
        c.title = "الرفع خلص ✅"
        c.body = "\(count) ملف اتبعت لـ \(device)"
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

// متابعة الرفع: بيمنع قفل الشاشة وقت الرفع، وبيبعت إشعار لما يخلص لو التطبيق في الخلفية
final class UploadMonitor {
    static let shared = UploadMonitor()
    private var bg: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = true
            if self.bg == .invalid {
                self.bg = UIApplication.shared.beginBackgroundTask(withName: "upload") { [weak self] in self?.endBG() }
            }
        }
    }

    func end(count: Int, device: String) {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
            self.endBG()
            guard count > 0 else { return }
            if UIApplication.shared.applicationState == .active {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else {
                NotificationManager.uploadDone(count: count, device: device)
            }
        }
    }

    func reset() {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
            self.endBG()
        }
    }

    private func endBG() {
        if bg != .invalid {
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
    }
}
