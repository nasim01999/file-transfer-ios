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
    @State private var sheet: ActiveSheet?
    @State private var openDevice: Device?
    @State private var showAlert = false
    @State private var alertText = ""
    @State private var autoDone = false

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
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
                        }
                    }
                    .padding(16)
                }
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .scan:
                ScanScreen(onCode: handleCode, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
            case .newDevice(let url):
                NameSheet(title: "جهاز جديد", host: hostText(url), initial: "",
                          onSave: { n in
                              store.devices.append(Device(name: n, url: url))
                              sheet = nil
                          }, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
            case .rename(let d):
                NameSheet(title: "تعديل الاسم", host: hostText(d.url), initial: d.name,
                          onSave: { n in
                              if let i = store.devices.firstIndex(where: { $0.id == d.id }) {
                                  store.devices[i].name = n
                              }
                              sheet = nil
                          }, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
            }
        }
        .fullScreenCover(item: $openDevice) { d in
            WebScreen(device: d, onClose: { openDevice = nil })
                .environment(\.layoutDirection, .rightToLeft)
        }
        .alert(alertText, isPresented: $showAlert) {
            Button("تمام", role: .cancel) {}
        }
        .onAppear {
            if !autoDone {
                autoDone = true
                if store.devices.count == 1 { openDevice = store.devices[0] }
            }
        }
    }

    private var header: some View {
        HStack {
            Text("أجهزتي").font(.system(size: 26, weight: .bold)).foregroundColor(.white)
            Spacer()
            Button { sheet = .scan } label: {
                HStack(spacing: 8) {
                    Image(systemName: "qrcode.viewfinder")
                    Text("سكان QR").fontWeight(.bold)
                }
                .foregroundColor(Color(red: 0.03, green: 0.07, blue: 0.05))
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(Theme.accent).cornerRadius(14)
            }
        }
        .padding(.horizontal, 16).padding(.top, 12)
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "desktopcomputer").font(.system(size: 44)).foregroundColor(Theme.mut)
            Text("لسه مفيش أجهزة").font(.title3).bold().foregroundColor(.white)
            Text("دوس «سكان QR» ووجّه الكاميرا على الكيو آر اللي في برنامج الكمبيوتر.")
                .foregroundColor(Theme.mut).multilineTextAlignment(.center)
        }
        .padding(.top, 70).frame(maxWidth: .infinity)
    }

    private func card(_ d: Device) -> some View {
        HStack(spacing: 6) {
            Button { openDevice = d } label: {
                HStack(spacing: 14) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 24)).foregroundColor(Theme.accent)
                        .frame(width: 52, height: 52)
                        .background(Color.white.opacity(0.05)).cornerRadius(16)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(d.name).font(.system(size: 18, weight: .bold)).foregroundColor(.white).lineLimit(1)
                        Text(hostText(d.url)).font(.footnote).foregroundColor(Theme.mut)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            Menu {
                Button { sheet = .rename(d) } label: { Label("تعديل الاسم", systemImage: "pencil") }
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
    let onSave: (String) -> Void
    let onCancel: () -> Void
    @State private var text = ""

    var body: some View {
        ZStack {
            Theme.card.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title3).bold().foregroundColor(.white)
                Text(host).font(.footnote).foregroundColor(Theme.mut)
                TextField("اسم الجهاز (مثلًا: لابتوب البيت)", text: $text)
                    .padding(14)
                    .background(Color.black.opacity(0.35)).cornerRadius(14)
                    .foregroundColor(.white)
                HStack(spacing: 10) {
                    Button(action: onCancel) {
                        Text("إلغاء").frame(maxWidth: .infinity).padding(14)
                            .background(Color.white.opacity(0.08)).cornerRadius(14).foregroundColor(.white)
                    }
                    Button {
                        let n = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !n.isEmpty { onSave(n) }
                    } label: {
                        Text("حفظ").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                            .background(Theme.accent).cornerRadius(14)
                            .foregroundColor(Color(red: 0.03, green: 0.07, blue: 0.05))
                    }
                }
                Spacer()
            }
            .padding(20)
        }
        .onAppear { text = initial }
    }
}
