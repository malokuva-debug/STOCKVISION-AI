import SwiftUI

struct LoginView: View {
    @ObservedObject var auth: AuthStore
    @EnvironmentObject private var language: LanguageStore
    let useOffline: () -> Void
    @State private var email = ""
    @State private var password = ""
    @State private var showLanguages = false
    @State private var showWorkerJoin = false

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
                    Text("STOCKVISION GO")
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
                        Button("Have a JOIN CODE? Join a team") { showWorkerJoin = true }
                            .font(.footnote.weight(.semibold)).foregroundStyle(SV.accent).padding(.top, 6)
                    }

                    if auth.isWorking { ProgressView().tint(SV.accent) }
                    if let message = auth.errorMessage { Text(message).font(.footnote).foregroundStyle(SV.danger).multilineTextAlignment(.center) }
                    if let info = auth.infoMessage { Text(info).font(.footnote).foregroundStyle(SV.ok).multilineTextAlignment(.center) }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(tr("Online sign-in is not set up in this build"), systemImage: "exclamationmark.triangle").font(.headline).foregroundStyle(SV.warn)
                        Text(tr("Add the SUPABASE_URL and SUPABASE_ANON_KEY secrets to the GitHub repository and rebuild. You can still use the app on this device only."))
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
        .sheet(isPresented: $showWorkerJoin) { WorkerJoinView() }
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

    @State private var locations: [LocationInfo] = []
    @State private var loading = true
    @State private var message: String?
    @State private var showCreate = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    ProgressView()
                } else if locations.isEmpty {
                    ContentUnavailableView(tr("No venues yet"), systemImage: "building.2",
                                           description: Text(tr("Create your bar or restaurant to get started.")))
                } else {
                    Section(tr("Your venues")) {
                        ForEach(locations) { location in
                            Button { onOpen(location.id, location.name) } label: {
                                HStack {
                                    Image(systemName: "building.2").foregroundStyle(SV.accent)
                                    VStack(alignment: .leading) {
                                        Text(location.name).font(.headline)
                                        if let code = location.code { Text(code).font(.caption.monospaced()).foregroundStyle(.secondary) }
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
                    Button { showCreate = true } label: { Label(tr("Create a venue"), systemImage: "plus.circle") }
                }
                if let email = auth.session?.email {
                    Section { Button("\(tr("Sign out")) (\(email))", role: .destructive, action: onSignOut) }
                } else {
                    Section { Button(tr("Sign out"), role: .destructive, action: onSignOut) }
                }
            }
            .svScreen()
            .navigationTitle(tr("Choose venue"))
            .task { await load() }
            .refreshable { await load() }
            .alert(tr("New venue"), isPresented: $showCreate) {
                TextField(tr("Name, e.g. Harbour Bar"), text: $newName)
                Button(tr("Create")) { Task { await create() } }
                Button(tr("Cancel"), role: .cancel) { newName = "" }
            }
            .alert("STOCKVISION GO", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(tr("OK"), role: .cancel) { message = nil }
            } message: { Text(message ?? "") }
        }
    }

    private func load() async {
        guard let userId = auth.session?.userId else { return }
        do { locations = try await api.listLocations(ownerId: userId) }
        catch { message = error.localizedDescription }
        loading = false
    }

    private func create() async {
        let name = newName.trimmingCharacters(in: .whitespaces)
        newName = ""
        guard !name.isEmpty, let userId = auth.session?.userId else { return }
        do {
            let id = try await api.createLocation(ownerId: userId, email: auth.session?.email, name: name)
            onOpen(id, name)
        } catch { message = error.localizedDescription }
    }
}
