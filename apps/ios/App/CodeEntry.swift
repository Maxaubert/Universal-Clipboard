// "Enter the code": the 6 digits from the computer (E1 "Shake then clear": a wrong code
// shakes the boxes, shows the reason and clears them).

import SwiftUI
import UcKit

struct CodeEntryView: View {
    let join: (String) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var model: AppModel
    @State private var code = ""
    @State private var busy = false
    @State private var shake = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(RoundButton()).accessibilityLabel("Back")
                Spacer()
            }
            .frame(height: 44)
            Text("Enter the code").font(.title2.weight(.bold)).padding(.top, 8)
            Text("It is on your computer.").font(.subheadline).foregroundStyle(Theme.label2).padding(.top, 4)
            ZStack {
                TextField("", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($focused)
                    .opacity(0.02)
                    .accessibilityIdentifier("code.field")
                    .onChange(of: code) { _, v in
                        let d = String(v.filter(\.isNumber).prefix(6))
                        if d != v { code = d }
                        if d.count == 6 && !busy { Task { await submit() } }
                    }
                HStack(spacing: 8) {
                    ForEach(0..<6, id: \.self) { i in
                        if i == 3 { Spacer().frame(width: 10) }
                        box(i)
                    }
                }
                .modifier(Shake(times: CGFloat(shake)))
                .onTapGesture { focused = true }
            }
            .frame(height: 64)
            .padding(.top, 24)
            if let e = model.joinError {
                Text(e).font(.footnote).foregroundStyle(Theme.bad).padding(.top, 12)
                    .accessibilityIdentifier("code.error")
            }
            Spacer()
            Button {
                Task { await submit() }
            } label: {
                if busy { ProgressView().tint(Theme.onTint) } else { Text("Connect") }
            }
            .buttonStyle(PrimaryButton())
            .disabled(code.count < 6 || busy)
            .opacity(code.count < 6 ? 0.4 : 1)
            .accessibilityIdentifier("code.connect")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { focused = true; model.joinError = nil }
    }

    private func box(_ i: Int) -> some View {
        let chars = Array(code)
        let bad = model.joinError != nil && code.isEmpty
        return Text(i < chars.count ? String(chars[i]) : "")
            .font(.title.weight(.semibold).monospacedDigit())
            .frame(width: 44, height: 56)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.fill))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(bad ? Theme.bad : (i == chars.count && focused ? Theme.tint : .clear), lineWidth: 1.5))
    }

    private func submit() async {
        guard code.count == 6, !busy else { return }
        busy = true
        let ok = await join(code)
        busy = false
        if ok {
            dismiss()
        } else {
            withAnimation(.linear(duration: 0.4)) { shake += 1 }
            code = ""
        }
    }
}

/// Side-to-side shake, 3 times.
struct Shake: GeometryEffect {
    var times: CGFloat
    var animatableData: CGFloat {
        get { times }
        set { times = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(times * .pi * 6), y: 0))
    }
}
