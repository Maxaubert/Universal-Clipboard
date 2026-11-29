// iPad (docs/design/ios/ipad-home.html): Home on the left; Settings or a device's detail on
// the right. In portrait and in a narrow window the split view folds to the iPhone layout.

import SwiftUI
import UcKit

struct PadHome: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var size
    @State private var detail: Device?
    @State private var adding = false

    var body: some View {
        if size == .compact {
            HomeView()
        } else {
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
