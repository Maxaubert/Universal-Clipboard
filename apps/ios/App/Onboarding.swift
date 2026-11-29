// First run and pairing (F1 "One shape", docs/design/ios/setup.html): Welcome, Local
// Network, Add a computer (scan the code or type the 6 digits), Connecting, added.
// The black button never leaves; its word changes on each step.

import SwiftUI
import UcKit

struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @State private var scanning = false
    @State private var typing = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if model.step == .localNetwork || model.step == .addComputer {
                    Button { withAnimation { back() } } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(RoundButton())
                        .accessibilityLabel("Back")
                }
                Spacer()
            }
            .frame(height: 44)
            .padding(.horizontal, 16)
            Spacer()
            art.frame(height: 220)
            Spacer().frame(height: 32)
            Text(title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("onboarding.title")
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Theme.label2)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            if let e = model.joinError, model.step == .addComputer {
                Text(e).font(.footnote).foregroundStyle(Theme.bad).padding(.top, 10)
                    .accessibilityIdentifier("onboarding.error")
            }
            Spacer()
            if let label = buttonLabel {
                Button { primary() } label: {
                    HStack(spacing: 6) {
                        if model.step == .addComputer { Image(systemName: "qrcode.viewfinder") }
                        Text(label)
                    }
                }
                .buttonStyle(PrimaryButton())
                .accessibilityIdentifier("onboarding.primary")
            } else {
                Color.clear.frame(height: 50)
            }
            Button("Type the 6 digits") { typing = true }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.label)
                .frame(minHeight: 44)
                .opacity(model.step == .addComputer ? 1 : 0)
                .disabled(model.step != .addComputer)
                .accessibilityIdentifier("onboarding.type")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: 560)
        .animation(.easeInOut(duration: 0.35), value: model.step)
        .fullScreenCover(isPresented: $scanning) {
            ScannerView { text in
                scanning = false
                Task { await model.join(qr: text) }
            } onType: {
                scanning = false
                typing = true
            }
        }
        .sheet(isPresented: $typing) {
            CodeEntryView { code in
                await model.join(code: code)
            }
        }
    }

    private var title: String {
        switch model.step {
        case .welcome: return "Your latest copy, on\nevery device."
        case .localNetwork: return "Find your computers"
        case .addComputer: return "Add a computer"
        case .connecting: return "Connecting..."
        case .added: return "\(model.joinedName) is added"
        }
    }

    private var subtitle: String {
        switch model.step {
        case .welcome: return "Copy once. Paste anywhere."
        case .localNetwork: return "Your iPhone talks to your computers on this Wi-Fi only. Nothing goes to the internet."
        case .addComputer: return "On your computer, open Universal Clipboard\nand choose Show a code."
        case .connecting: return "Talking to your computer."
        case .added: return "Your latest copy is on both."
        }
    }

    private var buttonLabel: String? {
        switch model.step {
        case .welcome: return "Get started"
        case .localNetwork: return "Continue"
        case .addComputer: return "Scan the code"
        case .connecting: return nil
        case .added: return "Continue"
        }
    }

    @ViewBuilder private var art: some View {
        switch model.step {
        case .welcome: DevicesArt(state: .apart)
        case .localNetwork: DevicesArt(state: .apart)
        case .addComputer: ComputerWithCode()
        case .connecting: DevicesArt(state: .connecting)
        case .added: DevicesArt(state: .joined)
        }
    }

    private func back() {
        model.joinError = nil
        model.step = model.step == .addComputer ? .localNetwork : .welcome
    }

    private func primary() {
        switch model.step {
        case .welcome:
            withAnimation { model.step = .localNetwork }
        case .localNetwork:
            // The browser already started with the core; iOS shows the Local Network prompt
            // the first time it browses.
            withAnimation { model.step = .addComputer }
        case .addComputer:
            scanning = true
        case .connecting:
            break
        case .added:
            model.finishedPairing()
        }
    }
}

/// The devices of the welcome and pairing steps: a computer and this phone, apart,
/// connecting (a dot between them) or joined (a green line).
struct DevicesArt: View {
    enum Look { case apart, connecting, joined }
    let state: Look
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 0) {
            ComputerShape().frame(width: 120, height: 100)
            ZStack {
                if state == .apart {
                    Color.clear
                } else {
                    Rectangle()
                        .fill(state == .joined ? Theme.ok : Theme.label3)
                        .frame(height: 2)
                        .mask(state == .connecting ? AnyView(DashMask()) : AnyView(Rectangle()))
                    if state == .connecting {
                        Circle().fill(Theme.label2).frame(width: 12, height: 12)
                            .scaleEffect(pulse ? 1.2 : 0.8)
                            .animation(.easeInOut(duration: 0.7).repeatForever(), value: pulse)
                            .onAppear { pulse = true }
                    }
                }
            }
            .frame(width: 60, height: 20)
            PhoneShape().frame(width: 52, height: 96)
        }
        .accessibilityHidden(true)
    }
}

private struct DashMask: View {
    var body: some View {
        HStack(spacing: 4) { ForEach(0..<8, id: \.self) { _ in Rectangle().frame(width: 4) } }
    }
}

struct ComputerShape: View {
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 6).stroke(Theme.label, lineWidth: 1.5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.cell))
                .overlay(Image("logoWindows").resizable().frame(width: 20, height: 20).foregroundStyle(Theme.label))
            Rectangle().fill(Theme.label).frame(width: 1.5, height: 10)
            Rectangle().fill(Theme.label).frame(width: 40, height: 1.5)
        }
    }
}

struct PhoneShape: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12).stroke(Theme.label, lineWidth: 1.5)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cell))
            .overlay(Image("logoApple").resizable().frame(width: 16, height: 18).foregroundStyle(Theme.label))
    }
}

/// "Add a computer": the computer shows its code.
struct ComputerWithCode: View {
    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 6).stroke(Theme.label, lineWidth: 1.5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.cell))
                .overlay(
                    VStack(spacing: 4) {
                        Image(systemName: "qrcode").font(.system(size: 48)).foregroundStyle(Theme.onDark)
                        Text("--- ---").font(.caption2.monospaced()).foregroundStyle(Theme.onDark2)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.darkBar))
                )
                .frame(width: 180, height: 130)
            Rectangle().fill(Theme.label).frame(width: 1.5, height: 12)
            Rectangle().fill(Theme.label).frame(width: 50, height: 1.5)
        }
        .accessibilityHidden(true)
    }
}
