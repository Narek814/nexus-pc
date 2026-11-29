import SwiftUI

/// More → Help & Support. Owner's decision (E6-SCREENS-3): articles appear only when their text exists
/// in docs/design (help.connect, help.permissions, help.offline, help.pro have no help.<id>.body yet), and
/// "Contact Support" only with a real SUPPORT_URL. Until then the screen holds Diagnostics only.
struct HelpView: View {
    let controller: PCController

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: Theme.Space.m) {
                    NavigationLink {
                        DiagnosticsView(controller: controller)
                    } label: {
                        NavRow(title: "diag.title", systemImage: "stethoscope")
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .padding(Theme.Space.xl)
            }
        }
        .navigationTitle(Text("more.help"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
