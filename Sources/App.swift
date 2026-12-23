import SwiftUI
import Security

func dyn(_ dark: UIColor, _ light: UIColor) -> UIColor {
    UIColor { $0.userInterfaceStyle == .dark ? dark : light }
}

func schemeFor(_ t: String) -> ColorScheme? {
    t == "light" ? .light : (t == "dark" ? .dark : nil)
}

enum Theme {
    static let bgUI = dyn(UIColor(red: 0.043, green: 0.055, blue: 0.071, alpha: 1), UIColor(red: 0.949, green: 0.957, blue: 0.969, alpha: 1))
    static let bg = Color(bgUI)
    static let card = Color(dyn(UIColor(red: 0.07, green: 0.094, blue: 0.129, alpha: 1), UIColor.white))
    static let line = Color(dyn(UIColor.white.withAlphaComponent(0.08), UIColor.black.withAlphaComponent(0.09)))
    static let accent = Color(dyn(UIColor(red: 0.353, green: 0.749, blue: 0.561, alpha: 1), UIColor(red: 0.047, green: 0.56, blue: 0.40, alpha: 1)))
    static let mut = Color(dyn(UIColor(white: 0.6, alpha: 1), UIColor(red: 0.37, green: 0.42, blue: 0.48, alpha: 1)))
    static let txt = Color(dyn(UIColor.white, UIColor(red: 0.094, green: 0.129, blue: 0.169, alpha: 1)))
    static let fill = Color(dyn(UIColor.white.withAlphaComponent(0.08), UIColor.black.withAlphaComponent(0.06)))
    static let onAccent = Color(dyn(UIColor(red: 0.03, green: 0.07, blue: 0.05, alpha: 1), UIColor.white))
    static let palette: [Color] = [
        Color(red: 0.353, green: 0.749, blue: 0.561),
        Color(red: 0.36, green: 0.62, blue: 0.96),
        Color(red: 0.96, green: 0.66, blue: 0.30),
        Color(red: 0.68, green: 0.55, blue: 0.95),
        Color(red: 0.95, green: 0.50, blue: 0.70),
        Color(red: 0.95, green: 0.83, blue: 0.35)
    ]
    static let icons = ["desktopcomputer", "laptopcomputer", "house.fill", "briefcase.fill", "server.rack", "cross.case.fill"]
}

struct Device: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    // الرابط من غير التوكن. التوكن في الكي تشين لوحده
    var url: String
    var color: Int?
    var icon: String?
}

// MARK: - التوكن

// التوكن بيتخزن في الكي تشين، مش في UserDefaults، فمش بيروح مع نسخة iCloud/iTunes
enum TokenStore {
    private static let service = "com.filetransfer.app.token"

    private static func base(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString
        ]
    }

    static func save(_ token: String, for id: UUID) {
        guard let data = token.data(using: .utf8) else { return }
        var q = base(id)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func token(for id: UUID) -> String? {
        var q = base(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    static func delete(for id: UUID) {
        SecItemDelete(base(id) as CFDictionary)
    }
}

// يفصل k= عن الرابط
func splitToken(_ raw: String) -> (base: String, token: String?) {
    guard var comps = URLComponents(string: raw) else { return (raw, nil) }
    var tok: String?
    if let items = comps.queryItems {
        tok = items.first(where: { $0.name == "k" })?.value
        let rest = items.filter { $0.name != "k" }
        comps.queryItems = rest.isEmpty ? nil : rest
    }
    return (comps.string ?? raw, tok)
}

func urlWithToken(_ raw: String, token: String?) -> URL? {
    guard var comps = URLComponents(string: raw) else { return nil }
    guard let t = token, !t.isEmpty else { return comps.url }
    var items = comps.queryItems ?? []
    items.removeAll { $0.name == "k" }
    items.append(URLQueryItem(name: "k", value: t))
    comps.queryItems = items
    return comps.url
}

func deviceURL(_ d: Device) -> URL? {
    let (base, inline) = splitToken(d.url)
    return urlWithToken(base, token: TokenStore.token(for: d.id) ?? inline)
}

// MARK: - الشبكة المحلية

private func ipv4Parts(_ s: String) -> [Int]? {
    let parts = s.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4 else { return nil }
    var out: [Int] = []
    for p in parts {
        guard !p.isEmpty, p.count <= 3, let v = Int(p), v >= 0, v <= 255 else { return nil }
        out.append(v)
    }
    return out
}

// عنوان على الشبكة المحلية بس: 192.168.x / 10.x / 172.16-31.x / 127.x / 169.254.x / .local / اسم جهاز من غير نقط / IPv6 محلي
func isLocalHost(_ rawHost: String) -> Bool {
    let h = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if h.isEmpty { return false }
    if h == "localhost" { return true }
    if h.hasSuffix(".local") { return true }
    if let ip = ipv4Parts(h) {
        if ip[0] == 10 { return true }
        if ip[0] == 127 { return true }
        if ip[0] == 192 && ip[1] == 168 { return true }
        if ip[0] == 172 && (16...31).contains(ip[1]) { return true }
        if ip[0] == 169 && ip[1] == 254 { return true }
        return false
    }
    if h.contains(":") {
        return h.hasPrefix("fe80") || h.hasPrefix("fd") || h.hasPrefix("fc") || h == "::1"
    }
    if !h.contains(".") { return true } // اسم الجهاز على الشبكة
    return false
}

// كيو آر مقبول: http على عنوان محلي ومعاه توكن
func isPairingURL(_ raw: String) -> Bool {
    guard let u = URL(string: raw),
          u.scheme?.lowercased() == "http",
          let h = u.host else { return false }
    return isLocalHost(h) && raw.contains("k=")
}

final class DeviceStore: ObservableObject {
    @Published var devices: [Device] {
        didSet { save() }
    }
    private let key = "devices_v1"
    init() {
        var list: [Device] = []
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Device].self, from: data) {
            list = decoded
        }
        // هجرة: أي توكن متخزن جوه الرابط بيتنقل للكي تشين ويتشال من الرابط
        var migrated = false
        for i in list.indices {
            let (base, tok) = splitToken(list[i].url)
            if let t = tok, !t.isEmpty {
                if TokenStore.token(for: list[i].id) == nil { TokenStore.save(t, for: list[i].id) }
                list[i].url = base
                migrated = true
            }
        }
        devices = list
        if migrated { save() }
    }
    func color(for d: Device) -> Color {
        let i = d.color ?? (devices.firstIndex(where: { $0.id == d.id }) ?? 0)
        return Theme.palette[abs(i) % Theme.palette.count]
    }
    func icon(for d: Device) -> String { d.icon ?? "desktopcomputer" }

    // جهاز جديد من الكيو آر: التوكن يروح للكي تشين والرابط يتخزن من غيره
    func add(name: String, rawURL: String, color: Int, icon: String) {
        let (base, tok) = splitToken(rawURL)
        let d = Device(name: name, url: base, color: color, icon: icon)
        if let t = tok, !t.isEmpty { TokenStore.save(t, for: d.id) }
        devices.append(d)
    }

    // تحديث رابط جهاز: التوكن الجديد يروح للكي تشين والرابط يتخزن من غيره
    func setURL(_ raw: String, for id: UUID) {
        let (base, tok) = splitToken(raw)
        if let t = tok, !t.isEmpty { TokenStore.save(t, for: id) }
        if let i = devices.firstIndex(where: { $0.id == id }) {
            devices[i].url = base
        }
    }

    func remove(_ d: Device) {
        TokenStore.delete(for: d.id)
        devices.removeAll { $0.id == d.id }
    }

    private func save() {
        // أمان زيادة: مفيش توكن بيتخزن في UserDefaults
        let clean = devices.map { d -> Device in
            var c = d
            c.url = splitToken(d.url).base
            return c
        }
        if let data = try? JSONEncoder().encode(clean) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

func hostText(_ s: String) -> String {
    guard let u = URL(string: s), let h = u.host else { return s }
    if let p = u.port { return "\(h):\(p)" }
    return h
}

func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
}

@main
struct FileTransferApp: App {
    @UIApplicationDelegateAdaptor(IncomingAppDelegate.self) private var appDelegate
    @StateObject private var store = DeviceStore()
    @StateObject private var status = StatusChecker()
    @AppStorage("theme") private var theme = "dark"
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(status)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(schemeFor(theme))
        }
    }
}
