import SwiftUI

struct LoginView: View {
    @ObservedObject var auth: AuthStore
    @EnvironmentObject private var language: LanguageStore
    let useOffline: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var showLanguages = false

    private var canSubmit: Bool { email.contains("@") && password.count >= 6 && !auth.isWorking }

    private var languageName: String {
        AppLanguage.all.first(where: { $0.code == language.effective })?.nativeName ?? language.effective
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(14)
            .background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SV.stroke, lineWidth: 1))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                HStack {
                    Spacer()
                    Button { showLanguages = true } label: {
                        Label(languageName, systemImage: "globe")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(SV.surface, in: Capsule())
                            .overlay(Capsule().stroke(SV.stroke, lineWidth: 1))
                    }
                    .tint(SV.accent)
                }

                VStack(spacing: 14) {
                    SVLogo(size: 84)
                    Text("STOCKVISION AI")
                        .font(SV.display(32)).tracking(1.5).foregroundStyle(.white)
                    Text(tr("Count stock for your bars and restaurants – shared live with your team."))
                        .font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                }
                .padding(.top, 8)

                if SupabaseConfig.isConfigured {
                    Button { Task { await auth.signInWithGoogle() } } label: {
                        Label(tr("Continue with Google"), systemImage: "globe")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(.black)
                    }
                    .disabled(auth.isWorking)

                    HStack(spacing: 12) {
                        Rectangle().fill(SV.stroke).frame(height: 1)
                        Text(tr("or")).font(.caption).foregroundStyle(SV.textSecondary)
                        Rectangle().fill(SV.stroke).frame(height: 1)
                    }

                    VStack(spacing: 12) {
                        field {
                            TextField(tr("Email"), text: $email)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .textContentType(.emailAddress)
                        }
                        field {
                            SecureField(tr("Password (min. 6 characters)"), text: $password)
                                .textContentType(.password)
                        }
                        Button(tr("Sign in")) { Task { await auth.signIn(email: email, password: password) } }
                            .buttonStyle(SVPrimaryButtonStyle()).disabled(!canSubmit).padding(.top, 4)
                        Button(tr("Create account")) { Task { await auth.signUp(email: email, password: password) } }
                            .buttonStyle(SVSecondaryButtonStyle()).disabled(!canSubmit)
                    }

                    if auth.isWorking { ProgressView().tint(SV.accent) }
                    if let message = auth.errorMessage { Text(message).font(.footnote).foregroundStyle(SV.danger).multilineTextAlignment(.center) }
                    if let info = auth.infoMessage { Text(info).font(.footnote).foregroundStyle(SV.ok).multilineTextAlignment(.center) }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Online sign-in is not set up in this build", systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(SV.warn)
                        Text("Add the SUPABASE_URL and SUPABASE_ANON_KEY secrets to the GitHub repository and rebuild. You can still use the app on this device only.")
                            .font(.footnote).foregroundStyle(SV.textSecondary)
                    }
                    .svCard()
                }

                Button(tr("Continue without an account (this device only)"), action: useOffline)
                    .font(.footnote).foregroundStyle(SV.textSecondary).padding(.top, 4)
            }
            .padding(24)
        }
        .scrollDismissesKeyboard(.interactively)
        .svBackdrop()
        .sheet(isPresented: $showLanguages) {
            NavigationStack {
                LanguagePickerView(store: language, isFirstLaunch: false, onDone: { showLanguages = false })
                    .navigationBarTitleDisplayMode(.inline)
            }
            .preferredColorScheme(.dark)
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
                                    Image(systemName: "building.2").foregroundStyle(SV.accent)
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
            .svScreen()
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
