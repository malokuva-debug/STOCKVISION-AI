import SwiftUI

/// Restricted employee shell. It deliberately exposes only capabilities present in the
/// server-issued permission set; owner administration and financial screens are absent.
struct WorkerHomeView: View {
    let session: WorkerSession
    let onSignOut: () -> Void
    @State private var selected = 0

    private var tabs: [(String, String, String)] {
        var result: [(String, String, String)] = [("Home", "house", "home.view")]
        if session.allows("activities.view") { result.append(("Activities", "list.bullet.rectangle", "activities.view")) }
        if session.allows("camera.view") { result.append(("Camera", "viewfinder", "camera.view")) }
        return result
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SV.bg.ignoresSafeArea()
                VStack(spacing: 18) {
                    if selected == 0 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Welcome, \(session.employeeName ?? "Team member")")
                                .font(SV.display(25)).foregroundStyle(.white)
                            Text(session.locationName).font(.headline).foregroundStyle(SV.accent)
                            Text("You are signed in with venue-specific employee access.")
                                .font(.subheadline).foregroundStyle(SV.textSecondary)
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Your access", systemImage: "lock.shield")
                                    .font(.headline).foregroundStyle(.white)
                                ForEach(session.permissions.sorted(), id: \.self) { permission in
                                    Label(permission.replacingOccurrences(of: ".", with: " · "), systemImage: "checkmark.circle.fill")
                                        .font(.footnote).foregroundStyle(SV.textSecondary)
                                }
                            }.svCard()
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    } else if selected < tabs.count && tabs[selected].2 == "activities.view" {
                        WorkerActivityView(session: session)
                    } else if selected < tabs.count && tabs[selected].2 == "camera.view" {
                        WorkerCameraStatusView(session: session)
                    } else {
                        ContentUnavailableView(
                            selected < tabs.count ? tabs[selected].0 : "Unavailable",
                            systemImage: selected < tabs.count ? tabs[selected].1 : "lock",
                            description: Text("This section is not available for your account.")
                        )
                    }
                    Spacer(minLength: 0)
                }
            }
            .navigationTitle("STOCKVISION GO")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: onSignOut)
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { index, tab in
                        Button { selected = index } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.1)
                                Text(tab.0).font(.caption2)
                            }.foregroundStyle(selected == index ? SV.accent : SV.textSecondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 9)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 8).background(.ultraThinMaterial)
            }
        }.preferredColorScheme(.dark)
    }
}
