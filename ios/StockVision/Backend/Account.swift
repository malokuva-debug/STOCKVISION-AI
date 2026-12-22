import SwiftUI

/// Who is signed in, as the server says. It only picks the shell to show; every request is checked again on the server.
struct AccountInfo: Codable, Equatable {
    enum Role: String, Codable { case superAdmin = "super_admin", owner }
    var role: Role
    var status: String                      // active | pending | suspended
    var services: [String]
    var mustChangePassword: Bool
    var invited: Bool?
    enum CodingKeys: String, CodingKey { case role, status, services, invited, mustChangePassword = "must_change_password" }

    static let everything = ["cameras", "recognition", "recordings", "workers"]

    private static func key(_ userId: String) -> String { "account-" + userId }
    static func cached(_ userId: String) -> AccountInfo? { UserDefaults.standard.data(forKey: key(userId)).flatMap { try? JSONDecoder().decode(AccountInfo.self, from: $0) } }
    func cache(_ userId: String) { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key(userId)) } }
}

extension BackendAPI {
    func account() async throws -> AccountInfo {
        do { return try JSONDecoder().decode(AccountInfo.self, from: await rpc("my_account")) }
        catch BackendError.http(404, _) { return AccountInfo(role: .owner, status: "active", services: AccountInfo.everything, mustChangePassword: false) }   // server without migration 0016
    }
}

private struct ServicesKey: EnvironmentKey { static let defaultValue = Set(AccountInfo.everything) }
extension EnvironmentValues {
    /// Services Gastro Smart switched on for this customer. Screens hide what is off; the server refuses it anyway.
    var services: Set<String> { get { self[ServicesKey.self] } set { self[ServicesKey.self] = newValue } }
}

/// Shown instead of the owner app while the account is not active.
struct AccountClosedView: View {
    let status: String
    let email: String?
    let onRetry: () async -> Void
    let onSignOut: () -> Void
    @State private var busy = false
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: status == "pending" ? "hourglass" : "lock.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(SV.accent).frame(width: 84, height: 84).background(SV.accent.opacity(0.14), in: Circle())
            Text(status == "pending" ? tr("Your account is being activated") : tr("Your account is paused")).font(.title2.bold()).foregroundStyle(.white).multilineTextAlignment(.center)
            Text(status == "pending" ? tr("Gastro Smart has to approve your account. You can come back later.") : tr("Contact Gastro Smart to switch it on again. Your data is kept.")).font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
            if let email { Text(email).font(.footnote).foregroundStyle(SV.textSecondary) }
            Spacer()
            Button(tr("Check again")) { Task { busy = true; await onRetry(); busy = false } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy)
            Button(tr("Sign out"), action: onSignOut).buttonStyle(SVSecondaryButtonStyle())
        }.padding(24).frame(maxWidth: 480).frame(maxWidth: .infinity).svBackdrop()
    }
}

/// After Gastro Smart gave out a temporary password.
struct NewPasswordView: View {
    let api: BackendAPI
    var welcome = false
    let onDone: () async -> Void
    let onSignOut: () -> Void
    @State private var one = ""
    @State private var two = ""
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            SVForm {
                Section { SecureField(tr("New password"), text: $one).textContentType(.newPassword); SecureField(tr("Repeat the password"), text: $two).textContentType(.newPassword) }
                    header: { Text(welcome ? tr("Welcome! Create the password you will sign in with.") : tr("Choose your own password to continue.")).textCase(nil).font(.subheadline).foregroundStyle(SV.textSecondary) }
                    footer: { Text(!two.isEmpty && one != two ? tr("The passwords do not match.") : tr("At least 8 characters.")) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                Button(tr("Save")) { Task { busy = true; do { try await api.changePassword(one); PrivateData.shared.password = one; await onDone() } catch { self.error = goMessage(error) }; busy = false } }.disabled(busy || one.count < 8 || one != two)
                Button(tr("Sign out"), role: .destructive, action: onSignOut)
            }.navigationTitle(welcome ? tr("Create your password") : tr("Choose a new password")).navigationBarTitleDisplayMode(.inline)
        }
    }
}
