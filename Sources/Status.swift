import SwiftUI

// حالة كل جهاز: بنفرّق بين الكمبيوتر مقفول، إذن الشبكة المحلية، والتوكن اللي اتغير
enum DeviceStatus: Equatable {
    case unknown
    case online
    case tokenChanged
    case unreachable
    case noLocalNetwork
}

extension DeviceStatus {
    // النص القصير اللي جنب اسم الجهاز
    var shortText: String {
        switch self {
        case .online: return "شغال"
        case .tokenChanged: return "الرابط اتغير"
        case .noLocalNetwork: return "إذن الشبكة مقفول"
        case .unreachable: return "مش متاح"
        case .unknown: return ""
        }
    }
}

final class StatusChecker: ObservableObject {
    @Published var state: [UUID: DeviceStatus] = [:]
    // آخر مرة كل جهاز كان شغال (محفوظة في UserDefaults عشان تفضل بعد ما التطبيق يتقفل)
    @Published private(set) var lastSeen: [UUID: Date] = [:]

    private static let lastSeenKey = "last_seen_v1"
    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar_EG@numbers=latn")
        f.dateFormat = "h:mm a"
        return f
    }()
    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar_EG@numbers=latn")
        f.dateFormat = "d/M"
        return f
    }()

    init() {
        var out: [UUID: Date] = [:]
        if let raw = UserDefaults.standard.dictionary(forKey: StatusChecker.lastSeenKey) {
            for (k, v) in raw {
                if let id = UUID(uuidString: k), let t = v as? Double {
                    out[id] = Date(timeIntervalSince1970: t)
                }
            }
        }
        lastSeen = out
    }

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 4
        c.timeoutIntervalForResource = 5
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    func refresh(_ devices: [Device]) {
        for d in devices {
            guard let pingURL = pingURL(for: d) else { continue }
            let id = d.id
            var req = URLRequest(url: pingURL)
            req.timeoutInterval = 4
            session.dataTask(with: req) { [weak self] _, resp, err in
                let s = StatusChecker.classify(resp, err)
                DispatchQueue.main.async {
                    self?.state[id] = s
                    if s == .online { self?.markSeen(id) }
                }
            }.resume()
        }
    }

    // تسجيل إن الجهاز كان شغال دلوقتي
    private func markSeen(_ id: UUID) {
        lastSeen[id] = Date()
        persistLastSeen()
    }

    // الجهاز اتحذف: نشيل آخر ظهور بتاعه
    func forget(_ id: UUID) {
        guard lastSeen[id] != nil else { return }
        lastSeen.removeValue(forKey: id)
        persistLastSeen()
    }

    private func persistLastSeen() {
        var raw: [String: Double] = [:]
        for (k, v) in lastSeen { raw[k.uuidString] = v.timeIntervalSince1970 }
        UserDefaults.standard.set(raw, forKey: StatusChecker.lastSeenKey)
    }

    // نص هادي لآخر مرة الجهاز كان شغال، زي: آخر مرة كان شغال 2:15 م
    func lastSeenText(for id: UUID) -> String? {
        guard let d = lastSeen[id] else { return nil }
        let cal = Calendar.current
        let t = StatusChecker.timeFmt.string(from: d)
        if cal.isDateInToday(d) { return "آخر مرة كان شغال " + t }
        if cal.isDateInYesterday(d) { return "آخر مرة كان شغال امبارح " + t }
        return "آخر مرة كان شغال " + StatusChecker.dayFmt.string(from: d)
    }

    // البينج بيتبعت بالتوكن، والرد الوحيد اللي بيتحسب "شغال" هو 200
    private func pingURL(for d: Device) -> URL? {
        guard var comps = URLComponents(string: d.url) else { return nil }
        comps.path = "/ping"
        var items = comps.queryItems ?? []
        items.removeAll { $0.name == "k" }
        let tok = TokenStore.token(for: d.id) ?? splitToken(d.url).token
        if let t = tok, !t.isEmpty {
            items.append(URLQueryItem(name: "k", value: t))
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url
    }

    static func classify(_ resp: URLResponse?, _ err: Error?) -> DeviceStatus {
        if let http = resp as? HTTPURLResponse {
            switch http.statusCode {
            case 200: return .online
            case 401, 403: return .tokenChanged
            default: return .unreachable
            }
        }
        if let error = err {
            let e = error as NSError
            // -1009 = مفيش اتصال: أشهر شكل لرفض إذن الشبكة المحلية
            if e.domain == NSURLErrorDomain, e.code == NSURLErrorNotConnectedToInternet {
                return .noLocalNetwork
            }
        }
        return .unreachable
    }
}

struct StatusDot: View {
    let state: DeviceStatus?
    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
    }
    private var color: Color {
        switch state {
        case .online?: return Theme.accent
        case .tokenChanged?, .unreachable?, .noLocalNetwork?: return Color(red: 0.9, green: 0.4, blue: 0.36)
        default: return Color.gray.opacity(0.6)
        }
    }
}
