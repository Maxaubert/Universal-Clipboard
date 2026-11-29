import SwiftUI
import UcKit

@main
struct UniversalClipboardApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scene

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Theme.tint)
                .onChange(of: scene) { _, s in
                    if s == .active { model.setActive(true) }
                    if s == .background { model.setActive(false) }
                }
                .onAppear { model.setActive(true) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch model.phase {
            case .loading:
                if let e = model.startError {
                    StartFailed(message: e)
                } else {
                    ProgressView().accessibilityIdentifier("loading")
                }
            case .onboarding:
                OnboardingView()
            case .howTo:
                HowToView(onDone: model.finishedHowTo)
            case .home:
                if model.isPad { PadHome() } else { HomeView() }
            }
            if let e = model.startError, model.phase != .loading {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Text(e).font(.footnote).foregroundStyle(Theme.onDark)
                        Button("Try again") { model.setActive(true) }
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.onDark)
                    }
                    .padding(12)
                    .background(Capsule().fill(Theme.darkBar))
                    .padding(.bottom, 12)
                }
            }
        }
        .sheet(item: $model.attention) { a in
            AttentionSheet(kind: a)
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
        }
    }
}

/// The core did not start (for example the Keychain is locked after a restart).
struct StartFailed: View {
    let message: String
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 16) {
            Text("Universal Clipboard could not start.").font(.title3.weight(.semibold))
            Text(message).font(.subheadline).foregroundStyle(Theme.label2).multilineTextAlignment(.center)
            Button("Try again") { model.setActive(true) }.buttonStyle(PrimaryButton())
        }
        .padding(24)
    }
}
