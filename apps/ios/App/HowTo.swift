// "How it works" (W3 "One story", docs/design/ios/howto.html): five steps with a progress
// bar, the computer on the left and this phone on the right. Shown once after pairing and
// from Settings.

import SwiftUI
import UcKit

struct HowToView: View {
    let onDone: () -> Void
    @EnvironmentObject var model: AppModel
    @State private var page = 0

    private var device: String { model.isPad ? "iPad" : "iPhone" }

    private var pages: [(title: String, text: String)] {
        [
            ("Copy on your computer.", "Like you always do."),
            ("Open the app to sync.", "Your copy is now on this \(device)."),
            ("Use the Share sheet.", "In another app, select something and tap Share."),
            ("Choose Universal Clipboard.", "A copy goes to your other devices."),
            ("Tip: allow paste.", "In Settings, set Paste from Other Apps to Allow. Then the app does not ask each time."),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("How it works").font(.subheadline.weight(.semibold))
                HStack {
                    Spacer()
                    Button("Skip") { onDone() }.buttonStyle(RoundButton())
                        .accessibilityIdentifier("howto.skip")
                }
            }
            .frame(height: 44)
            HStack(alignment: .center, spacing: 24) {
                VStack(spacing: 6) {
                    ComputerShape().frame(width: 110, height: 92)
                    Text("Your computer").font(.caption2).foregroundStyle(Theme.label3)
                }
                StoryPhone(page: page, device: device)
                    .frame(width: 96, height: 190)
            }
            .frame(height: 240)
            .padding(.top, 8)
            HStack(spacing: 4) {
                ForEach(0..<pages.count, id: \.self) { i in
                    Capsule().fill(i <= page ? Theme.label : Theme.fill).frame(height: 3)
                }
            }
            .padding(.top, 20)
            .accessibilityHidden(true)
            Text(pages[page].title).font(.title3.weight(.bold)).padding(.top, 28)
                .accessibilityIdentifier("howto.title")
            Text(pages[page].text).font(.subheadline).foregroundStyle(Theme.label2)
                .multilineTextAlignment(.center).padding(.top, 8)
            if page == pages.count - 1 {
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                .buttonStyle(RoundButton())
                .padding(.top, 14)
            }
            Spacer()
            Button(page == pages.count - 1 ? "Done" : "Continue") {
                if page == pages.count - 1 { onDone() } else { withAnimation(.easeInOut) { page += 1 } }
            }
            .buttonStyle(PrimaryButton())
            .accessibilityIdentifier("howto.next")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: 560)
    }
}

/// The phone of the story: home screen, the app with the copy, a selection with Share,
/// the Share sheet entry, the Paste setting.
private struct StoryPhone: View {
    let page: Int
    let device: String
    var body: some View {
        RoundedRectangle(cornerRadius: 16).stroke(Theme.label, lineWidth: 1.5)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.cell))
            .overlay(content.padding(10))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case 0:
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(16), spacing: 6), count: 3), spacing: 6) {
                ForEach(0..<12, id: \.self) { _ in RoundedRectangle(cornerRadius: 4).fill(Theme.fill).frame(height: 16) }
            }
        case 1:
            VStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard").foregroundStyle(Theme.ok)
                Text("Text, from your computer").font(.system(size: 7)).foregroundStyle(Theme.label2)
                    .multilineTextAlignment(.center)
            }
        case 2:
            VStack(alignment: .leading, spacing: 5) {
                ForEach(0..<6, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(i == 2 ? Color.accentColor.opacity(0.35) : Theme.fill).frame(height: 5)
                }
                Text("Copy  Share...").font(.system(size: 7, weight: .semibold)).foregroundStyle(Theme.onDark)
                    .padding(4).background(Capsule().fill(Theme.darkBar))
            }
        case 3:
            VStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up.fill").font(.title3)
                Text("Universal\nClipboard").font(.system(size: 7)).multilineTextAlignment(.center)
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                Text("Paste from\nOther Apps").font(.system(size: 7, weight: .semibold))
                Text("Allow").font(.system(size: 7)).foregroundStyle(Theme.ok)
                    .padding(3).overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.ok))
            }
        }
    }
}
