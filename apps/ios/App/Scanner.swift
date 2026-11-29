// The QR scanner (F1: the camera frame opens from the black button). Only payloads read
// here are passed to the core (protocol 4.3: no URL scheme, no QR from elsewhere).

import AVFoundation
import SwiftUI
import UcKit

struct ScannerView: View {
    let found: (String) -> Void
    let onType: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var denied = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if denied || !CameraPreview.available {
                VStack(spacing: 12) {
                    Image(systemName: "camera").font(.largeTitle).foregroundStyle(.white.opacity(0.7))
                    Text(denied ? "The camera is off for this app." : "No camera here.")
                        .foregroundStyle(.white)
                    if denied {
                        Button("Open Settings") { openSettings() }.foregroundStyle(.white)
                    }
                }
            } else {
                CameraPreview(found: found, denied: $denied).ignoresSafeArea()
                RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.9), lineWidth: 3)
                    .frame(width: 240, height: 240)
            }
            VStack {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(RoundButton()).accessibilityLabel("Close")
                    Spacer()
                }
                .padding(.horizontal, 16)
                Spacer()
                Text("Point at the code on your computer.").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Button { onType() } label: {
                    Label("Type the 6 digits", systemImage: "keyboard")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Capsule().fill(.white.opacity(0.15)))
                .padding(.top, 24).padding(.bottom, 16)
                .accessibilityIdentifier("scanner.type")
            }
        }
    }

    private func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }
}

/// AVFoundation QR reader.
struct CameraPreview: UIViewRepresentable {
    let found: (String) -> Void
    @Binding var denied: Bool

    static var available: Bool { AVCaptureDevice.default(for: .video) != nil }

    // AVCaptureSession may be started off the main thread (Apple: it blocks).
    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
        let found: (String) -> Void
        var done = false
        let session = AVCaptureSession()
        init(found: @escaping (String) -> Void) { self.found = found }
        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard !done, let o = objects.first as? AVMetadataMachineReadableCodeObject,
                  let s = o.stringValue, s.hasPrefix("UCLIP1:") else { return }
            done = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            session.stopRunning()
            found(s)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        let c = context.coordinator
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok, let dev = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: dev) else {
                    denied = true
                    return
                }
                c.session.addInput(input)
                let out = AVCaptureMetadataOutput()
                c.session.addOutput(out)
                out.setMetadataObjectsDelegate(c, queue: .main)
                out.metadataObjectTypes = [.qr]
                v.layer0.session = c.session
                v.layer0.videoGravity = .resizeAspectFill
                DispatchQueue.global(qos: .userInitiated).async { c.session.startRunning() }
            }
        }
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
        coordinator.session.stopRunning()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var layer0: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
