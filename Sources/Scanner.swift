import SwiftUI
import AVFoundation

struct ScanScreen: View {
    let onCode: (String) -> Void
    let onCancel: () -> Void
    var body: some View {
        ZStack {
            ScannerView(onCode: onCode).ignoresSafeArea()
            RoundedRectangle(cornerRadius: 24)
                .stroke(Theme.accent, lineWidth: 3)
                .frame(width: 260, height: 260)
            VStack {
                Text("وجّه الكاميرا على الكيو آر اللي في شاشة الكمبيوتر")
                    .foregroundColor(.white).multilineTextAlignment(.center)
                    .padding(12).background(Color.black.opacity(0.5)).cornerRadius(12)
                    .padding(.top, 40)
                Spacer()
                Button(action: onCancel) {
                    Text("إلغاء").foregroundColor(.white)
                        .padding(.horizontal, 36).padding(.vertical, 14)
                        .background(Color.black.opacity(0.6)).cornerRadius(14)
                }
                .padding(.bottom, 40)
            }
            .padding(.horizontal, 20)
        }
        .background(Color.black.ignoresSafeArea())
    }
}

struct ScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerVC {
        let vc = ScannerVC()
        vc.onCode = onCode
        return vc
    }
    func updateUIViewController(_ vc: ScannerVC, context: Context) {}
}

final class ScannerVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var done = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                if granted { self.setup() } else { self.showDenied() }
            }
        }
    }

    private func showDenied() {
        let l = UILabel()
        l.text = "لازم تسمح للكاميرا من: الإعدادات ← نقل ملفات ← الكاميرا"
        l.textColor = .white
        l.textAlignment = .center
        l.numberOfLines = 0
        l.frame = view.bounds.insetBy(dx: 30, dy: 0)
        l.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(l)
    }

    private func setup() {
        guard let dev = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: dev),
              session.canAddInput(input) else { showDenied(); return }
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        guard session.canAddOutput(out) else { return }
        session.addOutput(out)
        out.setMetadataObjectsDelegate(self, queue: .main)
        out.metadataObjectTypes = [.qr]
        let p = AVCaptureVideoPreviewLayer(session: session)
        p.videoGravity = .resizeAspectFill
        p.frame = view.bounds
        view.layer.addSublayer(p)
        preview = p
        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning { session.stopRunning() }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !done,
              let obj = objects.first as? AVMetadataMachineReadableCodeObject,
              let s = obj.stringValue else { return }
        done = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        session.stopRunning()
        onCode?(s)
    }
}
