// iPad (docs/design/ios/ipad-home.html): in landscape, Home on the left and Settings or a
// device's detail on the right. In portrait and in a narrow window, one column with the
// settings on Home (the T3 portrait mockup).

import SwiftUI
import UcKit

struct PadHome: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var size
    @State private var detail: Device?
    @State private var adding = false

    var body: some View {
        GeometryReader { g in
            if size == .compact || g.size.width < g.size.height {
                HomeView()
            } else {
                split
            }
        }
    }

    private var split: some View {
        Group {
            NavigationSplitView {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HomeHeader(onSettings: { detail = nil })
                        ThisDeviceCard().padding(.top, 14)
                        if model.pasteOffer { PasteOffer().padding(.top, 12) }
                        DeviceList(onPick: { detail = $0 }, onAdd: { adding = true }).padding(.top, 22)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .background(Theme.bg)
                .refreshable { await model.syncNow() }
                .toolbar(.hidden, for: .navigationBar)
                .navigationSplitViewColumnWidth(min: 320, ideal: 360)
            } detail: {
                NavigationStack {
                    Group {
                        if let d = detail {
                            DeviceDetail(device: d)
                        } else {
                            ScrollView {
                                SettingsSections()
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 16)
                                    .frame(maxWidth: 620)
                                    .frame(maxWidth: .infinity)
                            }
                            .background(Theme.bg)
                            .navigationTitle("Settings")
                            .navigationBarTitleDisplayMode(.inline)
                        }
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
            .sheet(isPresented: $adding) { AddDeviceSheet() }
        }
    }
}
