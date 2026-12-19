import SwiftUI

struct LoginView: View {
    @ObservedObject var auth: AuthStore
    let useOffline: () -> Void
    @State private var email = ""
    @State private var password = ""

    private var canSubmit: Bool { email.contains("@") && password.count >= 6 && !auth.isWorking }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 30)
                Image(systemName: "viewfinder").font(.system(size: 70, weight: .light)).foregroundStyle(.mint)
                Text("STOCKVISION AI").font(.largeTitle.bold())
                Text("Count stock for your bars and restaurants – shared live with your team.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)

                if SupabaseConfig.isConfigured {
                    Button { Task { await auth.signInWithGoogle() } } label: {
                        Label("Continue with Google", systemImage: "globe")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.black)
                    }
                    .disabled(auth.isWorking)

                    HStack { Rectangle().frame(height: 1); Text("or").font(.caption); Rectangle().frame(height: 1) }
                        .foregroundStyle(.secondary)

                    VStack(spacing: 12) {
                        TextField("Email", text: $email)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        SecureField("Password (min. 6 characters)", text: $password)
                            .padding(12).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        HStack(spacing: 12) {
                            Button("Sign in") { Task { await auth.signIn(email: email, password: password) } }
                                .buttonStyle(.borderedProminent).tint(.mint).disabled(!canSubmit)
                            Button("Create account") { Task { await auth.signUp(email: email, password: password) } }
                                .buttonStyle(.bordered).tint(.mint).disabled(!canSubmit)
                        }
                    }

                    if auth.isWorking { ProgressView() }
                    if let message = auth.errorMessage { Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
                    if let info = auth.infoMessage { Text(info).font(.footnote).foregroundStyle(.mint).multilineTextAlignment(.center) }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Online sign-in is not set up in this build", systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(.orange)
                        Text("Add the SUPABASE_URL and SUPABASE_ANON_KEY secrets to the GitHub repository and rebuild. You can still use the app on this device only.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }

                Button("Continue without an account (this device only)", action: useOffline)
                    .font(.footnote).padding(.top, 8)
            }
            .padding(24)
        }
    }
}

struct VenuePickerView: View {
    @ObservedObject var auth: AuthStore
    let api: BackendAPI
    let onOpen: (String, String) -> Void
    let onSignOut: () -> Void

    @State private var memberships: [VenueMembership] = []
    @State private var loading = true
    @State private var message: String?
    @State private var showCreate = false
    @State private var showJoin = false
    @State private var newName = ""
    @State private var joinCode = ""

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    ProgressView()
                } else if memberships.isEmpty {
                    ContentUnavailableView("No venues yet", systemImage: "building.2",
                                           description: Text("Create your bar or restaurant, or join one with a code from a colleague."))
                } else {
                    Section("Your venues") {
                        ForEach(memberships) { membership in
                            Button { onOpen(membership.venues.id, membership.venues.name) } label: {
                                HStack {
                                    Image(systemName: "building.2").foregroundStyle(.mint)
                                    VStack(alignment: .leading) {
                                        Text(membership.venues.name).font(.headline)
                                        Text(membership.role.capitalized).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    Button { showCreate = true } label: { Label("Create a venue", systemImage: "plus.circle") }
                    Button { showJoin = true } label: { Label("Join with a code", systemImage: "person.badge.plus") }
                }
                if let email = auth.session?.email {
                    Section { Button("Sign out (\(email))", role: .destructive, action: onSignOut) }
                } else {
                    Section { Button("Sign out", role: .destructive, action: onSignOut) }
                }
            }
            .navigationTitle("Choose venue")
            .task { await load() }
            .refreshable { await load() }
            .alert("New venue", isPresented: $showCreate) {
                TextField("Name, e.g. Harbour Bar", text: $newName)
                Button("Create") { Task { await create() } }
                Button("Cancel", role: .cancel) { newName = "" }
            }
            .alert("Join a venue", isPresented: $showJoin) {
                TextField("Join code", text: $joinCode).textInputAutocapitalization(.characters)
                Button("Join") { Task { await join() } }
                Button("Cancel", role: .cancel) { joinCode = "" }
            }
            .alert("STOCKVISION AI", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private func load() async {
        guard let userId = auth.session?.userId else { return }
        do { memberships = try await api.listVenues(userId: userId) }
        catch { message = error.localizedDescription }
        loading = false
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        newName = ""
        guard !name.isEmpty else { return }
        do { let id = try await api.createVenue(name: name); onOpen(id, name) }
        catch { message = error.localizedDescription }
    }

    private func join() async {
        let code = joinCode.trimmingCharacters(in: .whitespaces)
        joinCode = ""
        guard !code.isEmpty else { return }
        do {
            let id = try await api.joinVenue(code: code)
            await load()
            if let venue = memberships.first(where: { $0.venues.id == id }) { onOpen(id, venue.venues.name) }
        } catch { message = error.localizedDescription }
    }
}
