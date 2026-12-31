import SwiftUI

@main
struct NexusPCApp: App {
    init() {
        // Starts the interstitial launch grace period (no ad in the first minute). Reads Info.plist only;
        // no Google class is touched here.
        _ = AdsService.shared
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .preferredColorScheme(.dark)
        }
    }
}
