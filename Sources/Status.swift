import SwiftUI

final class StatusChecker: ObservableObject {
    // true = شغال، false = مش متاح، مفيش قيمة = لسه بيتشيك
    @Published var state: [UUID: Bool] = [:]

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2.5
        c.timeoutIntervalForResource = 3
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    func refresh(_ devices: [Device]) {
        for d in devices {
            guard let u = URL(string: d.url),
                  var comps = URLComponents(url: u, resolvingAgainstBaseURL: false) else { continue }
            comps.path = "/ping"
            comps.query = nil
            guard let pingURL = comps.url else { continue }
            let id = d.id
            session.dataTask(with: pingURL) { [weak self] _, resp, err in
                let ok = (resp as? HTTPURLResponse) != nil && err == nil
                DispatchQueue.main.async { self?.state[id] = ok }
            }.resume()
        }
    }
}

struct StatusDot: View {
    let up: Bool?
    var body: some View {
        Circle()
            .fill(up == true ? Theme.accent : (up == false ? Color(red: 0.9, green: 0.4, blue: 0.36) : Color.gray.opacity(0.6)))
            .frame(width: 10, height: 10)
    }
}
