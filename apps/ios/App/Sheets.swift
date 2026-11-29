// E3 "Sheet" (docs/design/ios/errors.html): a problem opens a short sheet from the bottom
// with one icon, one sentence, one fix.

import SwiftUI
import UcKit

struct AttentionSheet: View {
    let kind: AppModel.Attention
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Theme.bad)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Theme.bad.opacity(0.12)))
                .padding(.top, 20)
            Text(title).font(.headline).multilineTextAlignment(.center)
                .accessibilityIdentifier("attention.title")
            Text(text).font(.subheadline).foregroundStyle(Theme.label2).multilineTextAlignment(.center)
            Spacer()
            Button(button) { act() }
                .buttonStyle(PrimaryButton())
                .accessibilityIdentifier("attention.fix")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .background(Theme.sheet.ignoresSafeArea())
    }

    private var icon: String {
        switch kind {
        case .localNetwork: "wifi"
        case .vpn: "shield"
        case .noComputer: "desktopcomputer"
        case .removed: "person.crop.circle.badge.xmark"
        }
    }

    private var title: String {
        switch kind {
        case .localNetwork: "Turn on Local Network"
        case .vpn: "Your VPN may be blocking your local network."
        case .noComputer: Words.noComputer
        case .removed: "Another device removed this \(model.isPad ? "iPad" : "iPhone")."
        }
    }

    private var text: String {
        switch kind {
        case .localNetwork: "Settings › Universal Clipboard › Local Network"
        case .vpn: "Turn on Local network sharing in your VPN."
        case .noComputer: Words.noComputerSub
        case .removed: "Add it again with a code from one of your computers."
        }
    }

    private var button: String {
        switch kind {
        case .localNetwork: "Open Settings"
        case .vpn, .noComputer: "Try again"
        case .removed: "Add again"
        }
    }

    private func act() {
        switch kind {
        case .localNetwork:
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
        case .vpn, .noComputer:
            Task { await model.retry() }
        case .removed:
            model.attention = nil
            model.step = .addComputer
            model.phase = .onboarding
        }
    }
}
