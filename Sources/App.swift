import SwiftUI

enum Theme {
    static let bg = Color(red: 0.043, green: 0.055, blue: 0.071)
    static let card = Color(red: 0.07, green: 0.094, blue: 0.129)
    static let line = Color.white.opacity(0.08)
    static let accent = Color(red: 0.353, green: 0.749, blue: 0.561)
    static let mut = Color(white: 0.6)
}

struct Device: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var url: String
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
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
        }
    }
}
