// Home (H3 "Pinned", T3 "On Home", P1 "Bar button"; docs/design/ios/home.html,
// settings.html, pause.html, ipad-home.html): the large title, this device's dark card with
// the last copy, the other devices, then the settings on the same page. Pause and Settings
// are the round bar buttons. Facts only, never clipboard content.

import SwiftUI
import UcKit
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var detail: Device?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HomeHeader(onSettings: { withAnimation { proxy.scrollTo("settings", anchor: .top) } })
                        ThisDeviceCard()
                            .padding(.top, 14)
                        if model.pasteOffer { PasteOffer().padding(.top, 12) }
                        DeviceList(onPick: { detail = $0 }, onAdd: { adding = true })
                            .padding(.top, 22)
                        SettingsSections()
                            .id("settings")
                            .padding(.top, 28)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .background(Theme.bg)
                .refreshable { await model.syncNow() }
            }
            .navigationDestination(item: $detail) { d in DeviceDetail(device: d) }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $adding) { AddDeviceSheet() }
    }
}

/// Title, status line and the two bar buttons.
struct HomeHeader: View {
    @EnvironmentObject var model: AppModel
    var onSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Spacer()
                if model.paused {
                    Button { Task { await model.togglePause() } } label: {
                        Label("Resume", systemImage: "play.fill").padding(.horizontal, 8)
                    }
                    .buttonStyle(ResumeButton())
                    .accessibilityIdentifier("home.resume")
                } else {
                    Button { Task { await model.togglePause() } } label: { Image(systemName: "pause.fill") }
                        .buttonStyle(RoundButton())
                        .accessibilityLabel("Pause")
                        .accessibilityIdentifier("home.pause")
                }
                if let s = onSettings {
                    Button(action: s) { Image(systemName: "gearshape") }
                        .buttonStyle(RoundButton())
                        .accessibilityLabel("Settings")
                }
            }
            .frame(height: 44)
            Text(model.title)
                .font(.largeTitle.weight(.bold))
                .accessibilityIdentifier("home.title")
            HStack(spacing: 6) {
                if model.paused {
                    Image(systemName: "pause.fill").font(.caption2)
                } else if (model.status?.connected ?? 0) > 0 {
                    Circle().fill(Theme.ok).frame(width: 7, height: 7)
                } else {
                    Circle().stroke(Theme.label3, lineWidth: 1).frame(width: 7, height: 7)
                }
                Text(model.subtitle).font(.subheadline).foregroundStyle(Theme.label2)
                    .accessibilityIdentifier("home.subtitle")
            }
        }
    }
}

/// P1: the black "Resume" capsule that replaces the pause button.
struct ResumeButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.onTint)
            .frame(minHeight: 36)
            .padding(.horizontal, 6)
            .background(Capsule().fill(Theme.tint))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// H3: this device, pinned and always dark, with the last copy.
struct ThisDeviceCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image("logoApple").resizable().scaledToFit().frame(width: 18, height: 20)
                    .foregroundStyle(Theme.onDark)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Theme.darkBar2))
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.thisName).font(.body.weight(.semibold)).foregroundStyle(Theme.onDark)
                    Text(model.paused ? "Paused" : Words.thisDevice(model.isPad))
                        .font(.caption).foregroundStyle(Theme.onDark2)
                }
                Spacer()
            }
            Rectangle().fill(Theme.onDark2.opacity(0.25)).frame(height: 0.5)
            if let a = model.status?.activity.first {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Last copy").font(.caption).foregroundStyle(Theme.onDark2)
                    Text(Words.copyFact(a)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onDark)
                        .accessibilityIdentifier("home.lastcopy")
                }
            } else {
                Text("No copy yet").font(.subheadline).foregroundStyle(Theme.onDark2)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.darkBar))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .accessibilityElement(children: .combine)
    }
}

/// iOS did not let the app read a new copy by itself (Paste from Other Apps is not Allow).
/// The system Paste button needs no permission: one tap makes it the latest copy.
struct PasteOffer: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("You copied something new").font(.subheadline.weight(.semibold))
                Text("Tap Paste to make it your latest copy.").font(.footnote).foregroundStyle(Theme.label2)
                Button("Not now") { model.dismissPaste() }
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.label)
                    .frame(minHeight: 32)
            }
            Spacer()
            Group {
                if UIPasteboard.general.hasStrings {
                    PasteButton(payloadType: String.self) { strings in
                        let t = strings.first
                        Task { @MainActor in await model.pasted(text: t, png: nil) }
                    }
                } else {
                    PasteButton(supportedContentTypes: [.png, .image]) { providers in
                        Task { @MainActor in
                            await model.pasted(text: nil, png: await PasteOffer.image(providers))
                        }
                    }
                }
            }
            .labelStyle(.titleAndIcon)
            .buttonBorderShape(.capsule)
            .tint(Theme.tint)
            .accessibilityIdentifier("home.paste")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.cell))
    }

    static func image(_ providers: [NSItemProvider]) async -> Data? {
        for p in providers {
            for t in [UTType.png, UTType.image] where p.hasItemConformingToTypeIdentifier(t.identifier) {
                let d: Data? = await withCheckedContinuation { c in
                    _ = p.loadDataRepresentation(for: t) { data, _ in c.resume(returning: data) }
                }
                if let d, let img = UIImage(data: d) { return img.pngData() }
            }
        }
        return nil
    }
}

/// "Other devices", "Add a device", and the honest footer.
struct DeviceList: View {
    @EnvironmentObject var model: AppModel
    let onPick: (Device) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Other devices").font(.subheadline.weight(.semibold)).padding(.leading, 4)
            VStack(spacing: 0) {
                ForEach(model.others) { d in
                    Button { onPick(d) } label: { DeviceRow(device: d, paused: model.paused) }
                        .buttonStyle(.plain)
                    Divider().padding(.leading, 56)
                }
                Button(action: onAdd) {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").font(.subheadline.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.separator))
                        Text("Add a device").font(.body)
                        Spacer()
                    }
                    .padding(.horizontal, 12).frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.add")
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cell))
            Text("This \(model.isPad ? "iPad" : "iPhone") syncs each time you open the app.")
                .font(.footnote).foregroundStyle(Theme.label3).padding(.leading, 4).padding(.top, 2)
        }
    }
}

struct DeviceRow: View {
    let device: Device
    let paused: Bool

    var body: some View {
        HStack(spacing: 12) {
            OSLogo(os: device.os, muted: paused)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(.body).foregroundStyle(paused ? Theme.label2 : Theme.label)
                HStack(spacing: 5) {
                    Circle()
                        .fill(device.connected && !paused ? Theme.ok : Theme.label3.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(Words.deviceState(device, paused: paused)).font(.caption).foregroundStyle(Theme.label2)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.label3)
        }
        .padding(.horizontal, 12).frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct OSLogo: View {
    let os: String
    var muted = false
    var body: some View {
        let name: String = switch os {
        case "Windows": "logoWindows"
        case "Linux": "logoLinux"
        case "Android phone", "Android tablet": "logoAndroid"
        default: "logoApple"
        }
        Image(name).resizable().scaledToFit().frame(width: 15, height: 15)
            .foregroundStyle(muted ? Theme.muteIcon : Theme.label)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 7).fill(Theme.fill))
    }
}

/// T3: the settings on Home.
struct SettingsSections: View {
    @EnvironmentObject var model: AppModel
    @State private var howTo = false
    @State private var confirmLeave = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Settings").font(.subheadline.weight(.semibold)).padding(.leading, 4)
            section("Sync") {
                Toggle("Sync images", isOn: Binding(
                    get: { model.settings.syncImages },
                    set: { v in Task { await model.setSyncImages(v) } }))
                    .tint(Theme.ok)
                    .padding(.horizontal, 12).frame(minHeight: 48)
                    .accessibilityIdentifier("settings.images")
                Divider().padding(.leading, 12)
                HStack {
                    Text("Largest image")
                    Spacer()
                    Text("\(model.settings.imageLimitMB) MB").foregroundStyle(Theme.label2)
                }
                .padding(.horizontal, 12).frame(minHeight: 48)
                .opacity(model.settings.syncImages ? 1 : 0.4)
            }
            footer(model.settings.syncImages ? "Text and images up to \(model.settings.imageLimitMB) MB are synced." : "Only text is synced.")
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "list.clipboard").frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Paste from Other Apps")
                        Text("Set it to Allow so the app does not ask each time.")
                            .font(.footnote).foregroundStyle(Theme.label2)
                    }
                }
                .padding(12)
                Divider().padding(.leading, 12)
                Button("Open Settings") { openSettings() }
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.label)
                    .padding(.horizontal, 12).frame(minHeight: 46)
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cell))
            .padding(.top, 12)
            Button { howTo = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "info.circle").frame(width: 22)
                    Text("How it works")
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.label3)
                }
                .padding(.horizontal, 12).frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cell))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
            section("About") {
                HStack {
                    Text("Version \(model.status?.version ?? "")")
                    Spacer()
                }
                .padding(.horizontal, 12).frame(minHeight: 48)
                .accessibilityIdentifier("settings.version")
            }
            .padding(.top, 8)
            footer("Updates come from the App Store.")
            Button(role: .destructive) { confirmLeave = true } label: {
                Text("Remove this \(model.isPad ? "iPad" : "iPhone") and forget everything")
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cell))
            }
            .foregroundStyle(Theme.bad)
            .padding(.top, 18)
            .confirmationDialog("Remove this \(model.isPad ? "iPad" : "iPhone") and forget everything?",
                                isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Remove and forget", role: .destructive) { Task { await model.leave() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It leaves your devices and forgets them.")
            }
        }
        .sheet(isPresented: $howTo) { HowToView(onDone: { howTo = false }) }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(Theme.label3).padding(.leading, 12).padding(.top, 8)
            VStack(spacing: 0) { c() }
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.cell))
        }
    }

    private func footer(_ t: String) -> some View {
        Text(t).font(.footnote).foregroundStyle(Theme.label3).padding(.leading, 12).padding(.top, 2)
    }

    private func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }
}

/// One other device: rename, remove.
struct DeviceDetail: View {
    let device: Device
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirm = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    OSLogo(os: device.os)
                    VStack(alignment: .leading) {
                        Text(device.os).font(.footnote).foregroundStyle(Theme.label2)
                        Text(Words.deviceState(device, paused: model.paused)).font(.footnote).foregroundStyle(Theme.label2)
                    }
                }
            }
            Section("Name") {
                TextField("Name", text: $name)
                    .onSubmit { Task { await model.rename(device, to: name) } }
                    .submitLabel(.done)
            }
            Section {
                Button("Remove \(device.name)", role: .destructive) { confirm = true }
            } footer: {
                Text("It stops syncing with your devices. You can add it again with a new code.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .navigationTitle(device.name)
        .onAppear { name = device.name }
        .confirmationDialog("Remove \(device.name)?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    await model.remove(device)
                    dismiss()
                }
            }
        }
    }
}

/// "Add a device": the phone joins another group member's code (same flow as first run).
struct AddDeviceSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 16) {
            Text("Add a device").font(.title3.weight(.bold)).padding(.top, 24)
            Text("To add a computer, install Universal Clipboard on it and choose Show a code there. Then scan it with this \(model.isPad ? "iPad" : "iPhone").")
                .font(.subheadline).foregroundStyle(Theme.label2).multilineTextAlignment(.center)
            Text("To add another phone or tablet, open Universal Clipboard on a computer and choose Add a device.")
                .font(.subheadline).foregroundStyle(Theme.label2).multilineTextAlignment(.center)
            Spacer()
            Button("Done") { dismiss() }.buttonStyle(PrimaryButton())
        }
        .padding(24)
        .presentationDetents([.medium])
    }
}
