import SwiftUI

@MainActor
final class AppEnvironment: ObservableObject {
    let db: LocalDatabase?
    let startupError: String?

    init() {
        var database: LocalDatabase? = nil
        var failure: String? = nil
        do {
            let url = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            database = try LocalDatabase(appSupport: url)
        } catch {
            failure = error.localizedDescription
        }
        db = database
        startupError = failure
    }
}

@main
struct StockVisionApp: App {
    @StateObject private var environment = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            Group {
                if let db = environment.db {
                    MainTabView(db: db)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.trianglebadge.exclamationmark").font(.system(size: 44)).foregroundStyle(.orange)
                        Text("Secure database could not be opened").font(.headline)
                        Text(environment.startupError ?? "Unknown error").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding()
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
