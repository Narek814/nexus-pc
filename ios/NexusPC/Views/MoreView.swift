import SwiftUI

/// More tab root: Account first (only while `AccountFeature.isAvailable` — always in Debug, using the
/// fake server when no config is set; in Release only when NexusAccountURL/NexusAccountAnonKey are
/// present); "This PC" when a PC is paired, otherwise
/// "Connect PC"; Settings; Help & Support (with Diagnostics).
struct MoreView: View {
    let controller: PCController
    let onConnect: () -> Void
    @State private var account = AccountModel.makeDefault()

    init(controller: PCController, onConnect: @escaping () -> Void) {
        self.controller = controller
        self.onConnect = onConnect
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: Theme.Space.m) {
                    if AccountFeature.isAvailable, let account {
                        NavigationLink {
                            AccountView(model: account)
                        } label: {
                            NavRow(title: "account.title", systemImage: "person.crop.circle")
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    if controller.pc != nil {
                        NavigationLink {
                            ThisPCView(controller: controller, onUpdateAddress: onConnect)
                        } label: {
                            NavRow(title: "section.thisPC", systemImage: "desktopcomputer")
                        }
                        .buttonStyle(PressableButtonStyle())
                    } else {
                        Button(action: onConnect) {
                            NavRow(title: "empty.noPC.action", systemImage: "qrcode.viewfinder")
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    NavigationLink {
                        SettingsView()
                    } label: {
                        NavRow(title: "more.settings", systemImage: "gearshape")
                    }
                    .buttonStyle(PressableButtonStyle())
                    NavigationLink {
                        HelpView(controller: controller)
                    } label: {
                        NavRow(title: "more.help", systemImage: "questionmark.circle")
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("tab.more"))
    }
}
