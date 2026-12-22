import SwiftUI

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
    var url: String
    var color: Int?
    var icon: String?
}

final class DeviceStore: ObservableObject {
    @Published var devices: [Device] {
        didSet { save() }
    }
    private let key = "devices_v1"
    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([Device].self, from: data) {
            devices = list
        } else {
            devices = []
        }
    }
    func color(for d: Device) -> Color {
        let i = d.color ?? (devices.firstIndex(where: { $0.id == d.id }) ?? 0)
        return Theme.palette[abs(i) % Theme.palette.count]
    }
    func icon(for d: Device) -> String { d.icon ?? "desktopcomputer" }

    private func save() {
        if let data = try? JSONEncoder().encode(devices) {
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
