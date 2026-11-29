// The Share sheet entry (X1 "Quick", docs/design/ios/share.html): the shared text, link or
// image becomes the latest copy on the user's other devices. A small card says
// "Sending...", then closes. The core runs here only for this moment (one core per state
// folder: the app stops its core when it goes to the background).

import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UcKit

final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(state: state, close: { [weak self] in self?.finish() }))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        Task { await run() }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    @MainActor
    private func run() async {
        let (text, png) = await loadShared()
        state.kind = png != nil ? "Image" : "Text"
        guard text != nil || png != nil else {
            state.phase = .failed("There is nothing here to copy.")
            return
        }
        let core: RealCore
        do {
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            core = try await RealCore.start(deviceType: pad ? 5 : 4, name: UIDevice.current.name)
        } catch let e as CoreError where e.code == "already-running" {
            // The app is open and runs the core (for example in Split View): hand it over.
            do {
                try Outbox.put(text: text, png: png)
            } catch {
                state.phase = .failed("This was not copied.")
                return
            }
            for _ in 0..<30 where Outbox.waiting {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            if Outbox.waiting {
                state.phase = .failed("It is copied when you open Universal Clipboard.")
            } else {
                state.phase = .done
                try? await Task.sleep(nanoseconds: 700_000_000)
                finish()
            }
            return
        } catch {
            state.phase = .failed("Universal Clipboard could not start.")
            return
        }
        let bonjour = Bonjour(core: core)
        bonjour.start()
        defer { bonjour.stop() }
        // Links to the computers come up in about 1 s on a LAN.
        var connected = false
        for _ in 0..<40 {
            if let s = try? await core.status(), s.connected > 0 { connected = true; break }
            if let s = try? await core.status(), s.devices <= 1 { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if let s = try? await core.status(), s.devices <= 1 {
            await core.stop()
            state.phase = .failed("Open Universal Clipboard first to add your computers.")
            return
        }
        guard connected else {
            await core.stop()
            state.phase = .failed(Words.noComputer)
            return
        }
        do {
            let r = try await core.share(text: text, png: png)
            // Give the copy a moment to leave before the links close.
            try? await Task.sleep(nanoseconds: 600_000_000)
            await core.stop()
            if let s = r.skipped {
                state.phase = .failed(s.contains("Size") || s.contains("Large") ? "This image is too large to sync." : "This was not copied.")
            } else if r.noMemberOnline {
                state.phase = .failed(Words.noComputer)
            } else {
                state.phase = .done
                try? await Task.sleep(nanoseconds: 700_000_000)
                finish()
            }
        } catch {
            await core.stop()
            state.phase = .failed((error as? CoreError)?.message ?? "This was not copied.")
        }
    }

    /// The first text, link or image in what was shared.
    private func loadShared() async -> (String?, Data?) {
        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            // The file or data, never a decoded UIImage: a photo decoded at full size can use
            // most of the extension's memory limit next to the core.
            let type = p.hasItemConformingToTypeIdentifier(UTType.png.identifier) ? UTType.png : UTType.image
            let data: Data? = await withCheckedContinuation { c in
                _ = p.loadDataRepresentation(for: type) { d, _ in c.resume(returning: d) }
            }
            if let d = data, let png = await Task.detached(operation: { ImageData.png(from: d) }).value {
                return (nil, png)
            }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let u = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !u.isFileURL {
                return (u.absoluteString, nil)
            }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            if let t = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                return (t, nil)
            }
        }
        return (nil, nil)
    }
}

@MainActor
final class ShareState: ObservableObject {
    enum Phase: Equatable { case sending, done, failed(String) }
    @Published var phase: Phase = .sending
    @Published var kind = "Text"
}

/// The card in the middle of the screen (X1).
struct ShareCard: View {
    @ObservedObject var state: ShareState
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            VStack(spacing: 10) {
                switch state.phase {
                case .sending:
                    ProgressView().controlSize(.large)
                    Text("Sending...").font(.headline)
                    Text(state.kind).font(.subheadline).foregroundStyle(Theme.label2)
                case .done:
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(Theme.ok)
                    Text("On your devices").font(.headline)
                case .failed(let why):
                    Image(systemName: "exclamationmark.circle").font(.largeTitle).foregroundStyle(Theme.bad)
                    Text(why).font(.subheadline).multilineTextAlignment(.center)
                    Button("Close", action: close).buttonStyle(PrimaryButton()).padding(.top, 6)
                }
            }
            .padding(22)
            .frame(width: 240)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.cell))
            .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
            .accessibilityIdentifier("share.card")
        }
    }
}

/// Image bytes to PNG without decoding the whole photo into a UIImage: PNGs pass through, other
/// formats are drawn at most 4096 px on the long side by ImageIO (the core caps 16,384 px and
/// 25 MB anyway).
enum ImageData {
    static func png(from data: Data) -> Data? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, nil)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
}
