import SwiftUI

@main
struct StockVisionApp: App {
    init() { MainActor.assumeIsolated { GoNotifier.shared.start() } }
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
        .backgroundTask(.appRefresh(GoNotifier.taskId)) { await GoNotifier.shared.checkInBackground() }
    }
}
