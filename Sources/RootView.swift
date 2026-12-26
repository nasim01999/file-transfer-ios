import SwiftUI
import UniformTypeIdentifiers

enum ActiveSheet: Identifiable {
    case scan
    case newDevice(String)
    case rename(Device)
    case editLink(Device)
    case send([IncomingFile])
    var id: String {
        switch self {
        case .scan: return "scan"
        case .newDevice(let u): return "new-" + u
        case .rename(let d): return "rename-" + d.id.uuidString
        case .editLink(let d): return "link-" + d.id.uuidString
        case .send(let f): return "send-" + (f.first?.id.uuidString ?? "0")
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: DeviceStore
    @EnvironmentObject var status: StatusChecker
    @Environment(\.scenePhase) private var scenePhase
    private let timer = Timer.publish(every: 45, on: .main, in: .common).autoconnect()
    @State private var sheet: ActiveSheet?
    @State private var openDevice: Device?
    @State private var editAfterClose: Device?
    @State private var showAlert = false
    @State private var alertText = ""
    @State private var autoDone = false
    @State private var lastIncoming = ""
    @State private var lastIncomingAt = Date.distantPast
    @State private var openAfterAlert = false
    @State private var expiry: Date? = nil
    @State private var dropTargeted = false
    @AppStorage("theme") private var theme = "dark"
    @ObservedObject private var uploader = NativeUploader.shared
    @ObservedObject private var watcher = ArrivalWatcher.shared

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                expiryBanner
                if uploader.isRunning { UploadBanner(uploader: uploader) }
                ScrollView {
                    VStack(spacing: 12) {
                        if store.devices.isEmpty { emptyView }
                        if allOffline { offlineBanner }
                        ForEach(store.devices) { d in card(d) }
                        if !store.devices.isEmpty {
                            if let e = expiry, e.timeIntervalSinceNow > 0 {
                                let soon = e.timeIntervalSinceNow < 172800
                                Text("صلاحية التطبيق: باقي \(Int(ceil(e.timeIntervalSinceNow / 86400))) يوم")
                                    .font(.caption)
                                    .foregroundColor(soon ? Color(red: 0.96, green: 0.66, blue: 0.30) : Theme.mut)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(16)
                }
                .refreshable { status.refresh(store.devices) }
            }
            UploadFailureCard(uploader: uploader)
            if dropTargeted { dropHint }
        }
        .onDrop(of: [UTType.fileURL, UTType.image, UTType.movie, UTType.data], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
            return true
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
                              store.add(name: n, rawURL: url, color: c, icon: ic)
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
            case .send(let f):
                SendSheet(files: f,
                          onScan: {
                              sheet = nil
                              DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { sheet = .scan }
                          },
                          onCancel: { sheet = nil })
                    .environmentObject(store)
                    .environmentObject(status)
                    .environment(\.layoutDirection, .rightToLeft)
                    .preferredColorScheme(schemeFor(theme))
            case .editLink(let d):
                LinkSheet(title: "تعديل الرابط", initial: d.url,
                          onSave: { u in
                              store.setURL(u, for: d.id)
                              status.refresh(store.devices)
                              sheet = nil
                          }, onCancel: { sheet = nil })
                    .environment(\.layoutDirection, .rightToLeft)
                    .preferredColorScheme(schemeFor(theme))
            }
        }
        .fullScreenCover(item: $openDevice, onDismiss: {
            // «تعديل الرابط» من شاشة الخطأ: نقفل الجهاز الأول وبعدين نفتح التعديل
            if let d = editAfterClose {
                editAfterClose = nil
                sheet = .editLink(d)
            }
        }) { d in
            WebScreen(device: d,
                      onClose: { openDevice = nil },
                      onSwitch: { openDevice = $0 },
                      onEditLink: { editAfterClose = d; openDevice = nil },
                      onDropFiles: { files in
                          guard !files.isEmpty else { return }
                          openDevice = nil
                          DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                              autoDone = true
                              sheet = .send(files)
                          }
                      })
                .id(d.id)
                .environmentObject(store)
                .environmentObject(status)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(schemeFor(theme))
        }
        .alert(alertText, isPresented: $showAlert) {
            Button("تمام", role: .cancel) {
                if openAfterAlert {
                    openAfterAlert = false
                    openDevice = store.devices.first
                }
            }
        }
        .onReceive(timer) { _ in status.refresh(store.devices) }
        .onOpenURL { url in handleIncoming([url]) }
        .onReceive(NotificationCenter.default.publisher(for: .ftIncoming)) { note in
            if let list = note.object as? [URL] { handleIncoming(list) }
            else if let u = note.object as? URL { handleIncoming([u]) }
        }
        .onChange(of: scenePhase) { p in
            if p == .active {
                status.refresh(store.devices)
                watcher.appBecameActive()
            }
        }
        .onChange(of: store.devices) { list in
            watcher.setDevices(list)
        }
        .onAppear {
            if let u = IncomingRouter.takePending() { handleIncoming([u]) }
            NotificationManager.setup()
            expiry = NotificationManager.provisionExpiry()
            status.refresh(store.devices)
            watcher.start(store.devices)
            // رفع كان شغال والتطبيق اتقفل في النص
            let interrupted = UploadMonitor.takeUnfinishedFlag()
            if interrupted {
                openAfterAlert = store.devices.count == 1 && !autoDone
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    alertText = "الرفع اللي كان شغال المرة اللي فاتت مكملش. اتأكد إن الملفات وصلت على الكمبيوتر وجرّب تبعتها تاني."
                    showAlert = true
                }
            }
            if !autoDone {
                autoDone = true
                if store.devices.count == 1 && !interrupted { openDevice = store.devices[0] }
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
            if !store.devices.isEmpty {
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
        VStack(spacing: 14) {
            Image(systemName: "desktopcomputer").font(.system(size: 44)).foregroundColor(Theme.mut)
            Text("لسه مفيش أجهزة").font(.title3).bold().foregroundColor(Theme.txt)
            Button { sheet = .scan } label: {
                HStack(spacing: 8) {
                    Image(systemName: "qrcode.viewfinder").font(.system(size: 20))
                    Text("سكان QR").font(.system(size: 18, weight: .bold))
                }
                .foregroundColor(Theme.onAccent)
                .frame(maxWidth: .infinity).padding(.vertical, 18)
                .background(Theme.accent).cornerRadius(16)
            }
            .padding(.top, 6)
            Text("افتح البرنامج على الكمبيوتر وسكان الكيو آر اللي فيه")
                .font(.footnote).foregroundColor(Theme.mut).multilineTextAlignment(.center)
        }
        .padding(.top, 60).frame(maxWidth: .infinity)
    }

    // كل الأجهزة مش متاحة: سطر واحد فوق بدل ما تتكرر على كل كارت
    private var allOffline: Bool {
        guard !store.devices.isEmpty else { return false }
        for d in store.devices {
            guard let s = status.state[d.id], s != .online else { return false }
        }
        return true
    }

    private var offlineSummary: String {
        let states = store.devices.compactMap { status.state[$0.id] }
        if !states.isEmpty, states.allSatisfy({ $0 == .noLocalNetwork }) {
            return "إذن الشبكة المحلية مقفول. فعّله من الإعدادات ← نقل ملفات."
        }
        if !states.isEmpty, states.allSatisfy({ $0 == .tokenChanged }) {
            return "الرابط اتغير على كل الأجهزة. اطلع كيو آر جديد من البرنامج."
        }
        return "مفيش جهاز متاح دلوقتي. اتأكد إن الكمبيوتر شغال والبرنامج مفتوح."
    }

    private var offlineBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 15)).foregroundColor(Theme.mut)
            Text(offlineSummary)
                .font(.footnote).foregroundColor(Theme.mut)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button { status.refresh(store.devices) } label: {
                Text("جرّب تاني").font(.footnote).bold().foregroundColor(Theme.accent)
                    .padding(.vertical, 6).padding(.horizontal, 10)
                    .background(Theme.fill).cornerRadius(10)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Theme.card).cornerRadius(14)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line, lineWidth: 1))
    }

    // نص هادي جنب اسم الجهاز: شغال / السبب / آخر مرة كان شغال
    private func quietStatusText(_ d: Device) -> String? {
        switch status.state[d.id] {
        case .online?:
            return "شغال"
        case .tokenChanged?:
            return "الرابط اتغير"
        case .noLocalNetwork?:
            return "إذن الشبكة مقفول"
        case .unreachable?:
            return status.lastSeenText(for: d.id) ?? (allOffline ? "" : "مش متاح")
        default:
            return status.lastSeenText(for: d.id)
        }
    }

    private func card(_ d: Device) -> some View {
        HStack(spacing: 6) {
            Button {
                ArrivalWatcher.shared.clearUnread(d.id)
                openDevice = d
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: store.icon(for: d))
                        .font(.system(size: 24)).foregroundColor(store.color(for: d))
                        .frame(width: 52, height: 52)
                        .background(store.color(for: d).opacity(0.15)).cornerRadius(16)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            StatusDot(state: status.state[d.id])
                            Text(d.name).font(.system(size: 18, weight: .bold)).foregroundColor(Theme.txt).lineLimit(1)
                            if let n = watcher.unread[d.id], n > 0 { unreadTag(n) }
                        }
                        Text(hostText(d.url)).font(.footnote).foregroundColor(Theme.mut).lineLimit(1)
                        if let q = quietStatusText(d), !q.isEmpty {
                            Text(q).font(.footnote)
                                .foregroundColor(status.state[d.id] == .online ? Theme.accent : Theme.mut)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            Menu {
                Button { sheet = .rename(d) } label: { Label("تعديل الاسم واللون", systemImage: "pencil") }
                Button { sheet = .editLink(d) } label: { Label("تعديل الرابط", systemImage: "link") }
                Button(role: .destructive) {
                    store.remove(d)
                    status.forget(d.id)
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

    // ملف جاي من شير شيت أو سحب وإفلات (ممكن يكونوا أكتر من ملف)
    private func handleIncoming(_ urls: [URL]) {
        var taken: [IncomingFile] = []
        for url in urls {
            if url.absoluteString == lastIncoming, Date().timeIntervalSince(lastIncomingAt) < 3 { continue }
            lastIncoming = url.absoluteString
            lastIncomingAt = Date()
            if let f = IncomingInbox.take(url) { taken.append(f) }
        }
        guard !taken.isEmpty else {
            alertText = "مش قادر أستلم الملف ده. جرّب تبعته من صفحة الجهاز."
            showAlert = true
            return
        }
        // نقفل شاشة الويب الأول لو مفتوحة، وبعدين نعرض اختيار الجهاز.
        // autoDone بيمنع الفتح التلقائي للجهاز الوحيد وهو جاي من شير شيت
        autoDone = true
        openDevice = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            sheet = .send(taken)
        }
    }

    // MARK: - السحب والإفلات

    private var dropHint: some View {
        ZStack {
            Theme.bg.opacity(0.92).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 46)).foregroundColor(Theme.accent)
                Text("سيب الملف هنا").font(.title3).bold().foregroundColor(Theme.txt)
            }
            .padding(34)
            .background(Theme.card)
            .cornerRadius(22)
            .overlay(RoundedRectangle(cornerRadius: 22)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
        }
        .allowsHitTesting(false)
    }

    // بنسحب الملفات من تطبيق تاني ونفلتها: بناخد نسخة جوه التطبيق على طول
    // (الرابط اللي بيديه النظام بيبقى صالح لحظتها بس)
    private func handleDrop(_ providers: [NSItemProvider]) {
        collectDropFiles(providers) { files in
            guard !files.isEmpty else {
                alertText = "مش قادر أستلم الملف ده. جرّب تبعته من صفحة الجهاز."
                showAlert = true
                return
            }
            autoDone = true
            openDevice = nil
            sheet = .send(files)
        }
    }

    private func unreadTag(_ n: Int) -> some View {
        Text(n > 99 ? "99+" : "\(n)")
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color(red: 0.94, green: 0.33, blue: 0.24))
            .cornerRadius(9)
    }

    private func handleCode(_ raw: String) {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        u = u.replacingOccurrences(of: "/hub?", with: "/phone?")
        sheet = nil
        let parsed = URL(string: u)
        let notLocal = parsed?.host.map { !isLocalHost($0) } ?? false
        let valid = isPairingURL(u)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            if !valid {
                alertText = notLocal
                    ? "الكيو آر ده مش عنوان على الشبكة المحلية. لازم يبقى زي http://192.168.x.x:800."
                    : "ده مش كيو آر بتاع البرنامج. افتح البرنامج على الكمبيوتر وسكان الكيو آر اللي فيه."
                showAlert = true
            } else if store.devices.contains(where: { $0.url == splitToken(u).base }) {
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

// تعديل الرابط المحفوظ من غير ما تحذف الجهاز وتعمل سكان تاني
struct LinkSheet: View {
    let title: String
    let initial: String
    let onSave: (String) -> Void
    let onCancel: () -> Void
    @State private var text = ""
    @State private var bad = false

    var body: some View {
        ZStack {
            Theme.card.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.title3).bold().foregroundColor(Theme.txt)
                Text("حطّ الرابط اللي في البرنامج على الكمبيوتر. لو الرابط فيه توكن جديد هيتحفظ لوحده.")
                    .font(.footnote).foregroundColor(Theme.mut)
                TextField("http://192.168.1.5:800/phone", text: $text)
                    .padding(14)
                    .background(Theme.fill).cornerRadius(14)
                    .foregroundColor(Theme.txt)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .keyboardType(.URL)
                if bad {
                    Text("الرابط لازم يبقى http على عنوان الشبكة المحلية، زي 192.168.1.5:800.")
                        .font(.footnote).foregroundColor(Color(red: 0.9, green: 0.4, blue: 0.36))
                }
                HStack(spacing: 10) {
                    Button(action: onCancel) {
                        Text("إلغاء").frame(maxWidth: .infinity).padding(14)
                            .background(Theme.fill).cornerRadius(14).foregroundColor(Theme.txt)
                    }
                    Button { save() } label: {
                        Text("حفظ").fontWeight(.bold).frame(maxWidth: .infinity).padding(14)
                            .background(Theme.accent).cornerRadius(14)
                            .foregroundColor(Theme.onAccent)
                    }
                }
                Spacer()
            }
            .padding(20)
        }
        .onAppear { text = initial }
    }

    private func save() {
        let u = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: u),
              url.scheme?.lowercased() == "http",
              let h = url.host, isLocalHost(h) else {
            bad = true
            return
        }
        bad = false
        onSave(u)
    }
}
