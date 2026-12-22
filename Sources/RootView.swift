import SwiftUI

enum ActiveSheet: Identifiable {
    case scan
    case newDevice(String)
    case rename(Device)
    var id: String {
        switch self {
        case .scan: return "scan"
        case .newDevice(let u): return "new-" + u
        case .rename(let d): return "rename-" + d.id.uuidString
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var status: StatusChecker
    @Environment(\.scenePhase) private var scenePhase
    private let timer = Timer.publish(every: 8, on: .main, in: .common).autoconnect()
    @State private var sheet: ActiveSheet?
    @State private var openDevice: Device?
    @State private var showAlert = false
    @State private var alertText = ""
    @State private var autoDone = false
    @State private var expiry: Date? = nil
    @AppStorage("theme") private var theme = "dark"

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                expiryBanner
                ScrollView {
                    VStack(spacing: 12) {
                        if store.devices.isEmpty { emptyView }
                        ForEach(store.devices) { d in card(d) }
                        if !store.devices.isEmpty {
                            Text("دوس على الجهاز عشان تفتحه. علشان تضيف جهاز: افتح البرنامج على الكمبيوتر وسكان الكيو آر اللي فيه.")
                                .font(.footnote).foregroundColor(Theme.mut)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 8)
                            if let e = expiry, e.timeIntervalSinceNow > 0 {
                                Text("صلاحية التطبيق: باقي \(Int(ceil(e.timeIntervalSinceNow / 86400))) يوم")
                                    .font(.caption).foregroundColor(Theme.mut)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(16)
                }
                .refreshable { status.refresh(store.devices) }
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .scan:
                ScanScreen(onCode: handleCode, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
                    .preferredColorScheme(schemeFor(theme))
            case .newDevice(let url):
                NameSheet(title: "جهاز جديد", host: hostText(url), initial: "",
                          initialColor: store.devices.count % Theme.palette.count, initialIcon: Theme.icons[0],
                          onSave: { n, c, ic in
                              store.devices.append(Device(name: n, url: url, color: c, icon: ic))
                              sheet = nil
                          }, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
                    .preferredColorScheme(schemeFor(theme))
            case .rename(let d):
                NameSheet(title: "تعديل الجهاز", host: hostText(d.url), initial: d.name,
                          initialColor: d.color ?? (store.devices.firstIndex(where: { $0.id == d.id }) ?? 0) % Theme.palette.count,
                          initialIcon: d.icon ?? Theme.icons[0],
                          onSave: { n, c, ic in
                              if let i = store.devices.firstIndex(where: { $0.id == d.id }) {
                                  store.devices[i].name = n
                                  store.devices[i].color = c
                                  store.devices[i].icon = ic
                              }
                              sheet = nil
                          }, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
                    .preferredColorScheme(schemeFor(theme))
            }
        }
        .fullScreenCover(item: $openDevice) { d in
            WebScreen(device: d, onClose: { openDevice = nil }, onSwitch: { openDevice = $0 })
                .id(d.id)
                .environmentObject(store)
                .environmentObject(status)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(schemeFor(theme))
        }
        .alert(alertText, isPresented: $showAlert) {
            Button("تمام", role: .cancel) {}
        }
        .onReceive(timer) { _ in status.refresh(store.devices) }
        .onChange(of: scenePhase) { p in
            if p == .active { status.refresh(store.devices) }
        }
        .onAppear {
            NotificationManager.setup()
            expiry = NotificationManager.provisionExpiry()
            status.refresh(store.devices)
            if !autoDone {
                autoDone = true
                if store.devices.count == 1 { openDevice = store.devices[0] }
            }
        }
    }

    private var header: some View {
        HStack {
            Text("أجهزتي").font(.system(size: 26, weight: .bold)).foregroundColor(Theme.txt)
            Spacer()
            Menu {
                Picker("المظهر", selection: $theme) {
                    Text("تلقائي (زي الموبايل)").tag("auto")
                    Text("فاتح ☀️").tag("light")
                    Text("داكن 🌙").tag("dark")
                }
            } label: {
                Image(systemName: theme == "light" ? "sun.max.fill" : (theme == "dark" ? "moon.fill" : "circle.lefthalf.filled"))
                    .font(.system(size: 18)).foregroundColor(Theme.mut)
                    .frame(width: 44, height: 44)
                    .background(Theme.fill).cornerRadius(14)
            }
            Button { sheet = .scan } label: {
                HStack(spacing: 8) {
                    Image(systemName: "qrcode.viewfinder")
                    Text("سكان QR").fontWeight(.bold)
                }
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Theme.accent).cornerRadius(14)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12)
    }

    @ViewBuilder private var expiryBanner: some View {
        if let e = expiry {
            let hours = e.timeIntervalSinceNow / 3600
            if hours < 48 {
                Text(hours <= 0 ? "صلاحية التطبيق خلصت. جدّده من Sideloadly." : "التطبيق هيقف بعد \(max(1, Int(hours))) ساعة. جدّده من Sideloadly.")
                    .font(.footnote).bold().foregroundColor(Color(red: 0.2, green: 0.1, blue: 0.0))
                    .frame(maxWidth: .infinity).padding(10)
                    .background(Color(red: 0.96, green: 0.66, blue: 0.30)).cornerRadius(12)
                    .padding(.horizontal, 16).padding(.top, 10)
            }
        }
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "desktopcomputer").font(.system(size: 44)).foregroundColor(Theme.mut)
            Text("لسه مفيش أجهزة").font(.title3).bold().foregroundColor(Theme.txt)
            Text("دوس «سكان QR» ووجّه الكاميرا على الكيو آر اللي في برنامج الكمبيوتر.")
                .foregroundColor(Theme.mut).multilineTextAlignment(.center)
        }
        .padding(.top, 70).frame(maxWidth: .infinity)
    }

    private func card(_ d: Device) -> some View {
        HStack(spacing: 6) {
            Button { openDevice = d } label: {
                HStack(spacing: 14) {
                    Image(systemName: store.icon(for: d))
                        .font(.system(size: 24)).foregroundColor(store.color(for: d))
                        .frame(width: 52, height: 52)
                        .background(store.color(for: d).opacity(0.15)).cornerRadius(16)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            StatusDot(up: status.state[d.id])
                            Text(d.name).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.txt).lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            Text(hostText(d.url)).font(.footnote).foregroundColor(Theme.mut)
                            if let up = status.state[d.id] {
                                Text(up ? "· شغال" : "· مش متاح").font(.footnote)
                                    .foregroundColor(up ? Theme.accent : Color(red: 0.9, green: 0.4, blue: 0.36))
                            }
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            Menu {
                Button { sheet = .rename(d) } label: { Label("تعديل الاسم واللون", systemImage: "pencil") }
                Button(role: .destructive) {
                    store.devices.removeAll { $0.id == d.id }
                } label: { Label("حذف", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").foregroundColor(Theme.mut).frame(width: 40, height: 52)
            }
        }
        .padding(12)
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line, lineWidth: 1))
        .cornerRadius(20)
    }

    private func handleCode(_ raw: String) {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        u = u.replacingOccurrences(of: "/hub?", with: "/phone?")
        sheet = nil
        let valid: Bool = {
            guard let url = URL(string: u), let sc = url.scheme?.lowercased(), url.host != nil else { return false }
            return (sc == "http" || sc == "https") && u.contains("k=")
        }()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if !valid {
                alertText = "ده مش كيو آر بتاع البرنامج. افتح البرنامج على الكمبيوتر وسكان الكيو آر اللي فيه."
                showAlert = true
            } else if store.devices.contains(where: { $0.url == u }) {
                alertText = "الجهاز ده مضاف قبل كده"
                showAlert = true
            } else {
                sheet = .newDevice(u)
            }
        }
    }
}

struct NameSheet: View {
    let title: String
    let host: String
    let initial: String
    let initialColor: Int
    let initialIcon: String
    let onSave: (String, Int, String) -> Void
    let onCancel: () -> Void
    @State private var text = ""
    @State private var color = 0
    @State private var icon = "desktopcomputer"

    var body: some View {
        ZStack {
            Theme.card.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title3).bold().foregroundColor(Theme.txt)
                Text(host).font(.footnote).foregroundColor(Theme.mut)
                TextField("اسم الجهاز (مثلًا: لابتوب البيت)", text: $text)
                    .padding(14)
                    .background(Theme.fill).cornerRadius(14)
                    .foregroundColor(Theme.txt)
                HStack(spacing: 12) {
                    ForEach(0..<Theme.palette.count, id: \.self) { i in
                        Button { color = i } label: {
                            Circle().fill(Theme.palette[i]).frame(width: 36, height: 36)
                                .overlay(Image(systemName: "checkmark").font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.black).opacity(color == i ? 1 : 0))
                        }
                    }
                }
                HStack(spacing: 10) {
                    ForEach(Theme.icons, id: \.self) { ic in
                        Button { icon = ic } label: {
                            Image(systemName: ic).font(.system(size: 20))
                                .foregroundColor(icon == ic ? Theme.txt : Theme.mut)
                                .frame(width: 44, height: 44)
                                .background(icon == ic ? Theme.palette[color].opacity(0.35) : Theme.fill)
                                .cornerRadius(12)
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button(action: onCancel) {
                        Text("إلغاء").frame(maxWidth: .infinity).padding(14)
                            .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                    }
                    Button {
                        let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !n.isEmpty { onSave(n, color, icon) }
                    } label: {
                        Text("حفظ").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                            .background(Theme.accent).cornerRadius(14)
                            .foregroundColor(Theme.onAccent)
                    }
                }
                Spacer()
            }
            .padding(20)
        }
        .onAppear { text = initial; color = initialColor; icon = initialIcon }
    }
}
