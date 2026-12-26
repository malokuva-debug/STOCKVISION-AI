import SwiftUI

@main
struct StockVisionApp: App {
    init() { MainActor.assumeIsolated { SVBar.style(); GoNotifier.shared.start() } }
    var body: some Scene {
        WindowGroup {
            RootView()
                .modalRoot()
        }
        .backgroundTask(.appRefresh(GoNotifier.taskId)) { await GoNotifier.shared.checkInBackground() }
    }
}
