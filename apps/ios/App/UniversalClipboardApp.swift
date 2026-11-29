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
                    Task {
                        if s == .active { await model.activate() }
                        if s == .background { await model.deactivate() }
                    }
                }
                .task { await model.activate() }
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
            Button("Try again") { Task { await model.activate() } }.buttonStyle(PrimaryButton())
        }
        .padding(24)
    }
}
