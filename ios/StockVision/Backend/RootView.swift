import SwiftUI

struct RootView: View {
    @StateObject private var auth: AuthStore
    @StateObject private var language = LanguageStore()
    @StateObject private var worker = WorkerSessionStore()
    @ObservedObject private var privateData = PrivateData.shared
    private let api: BackendAPI
    @AppStorage("activeVenueId") private var activeVenueId = ""
    @AppStorage("activeVenueName") private var activeVenueName = ""
    @State private var workspace: Workspace?
    @State private var openError: String?
    @State private var pinTarget: VenueRef?
    @State private var account: AccountInfo?
    @State private var accountError: String?
    @State private var emailLink: EmailLink?
    private struct EmailLink: Equatable { let token: String; let kind: String }
    @Environment(\.scenePhase) private var phase

    init() {
        let store = AuthStore.shared
        _auth = StateObject(wrappedValue: store)
        api = BackendAPI(auth: store)
    }

    var body: some View {
        Group {
            if language.hasChosen {
                appContent.id(language.code ?? "")
            } else {
                // First launch: choose a language before anything else, including the login form.
                NavigationStack { LanguagePickerView(store: language).navigationBarTitleDisplayMode(.inline) }
            }
        }
        .environmentObject(language)
        .environment(\.layoutDirection, language.layoutDirection)
        .environment(\.locale, language.locale)
        .tint(SV.accent).toggleStyle(SwitchToggleStyle(tint: SV.ok))
        .svBackdrop()
        .onOpenURL { url in          // here, so an invitation also works when the app was never opened before
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard url.host == "account", let token = q.first(where: { $0.name == "t" })?.value, let kind = q.first(where: { $0.name == "k" })?.value, ["invite", "recovery"].contains(kind) else { return }
            // a new customer starts in the language chosen for them; whoever picked one already keeps it
            if !language.hasChosen, let code = q.first(where: { $0.name == "l" })?.value, AppLanguage.all.contains(where: { $0.code == code }) { language.select(code); language.finishOnboarding() }
            let link = EmailLink(token: token, kind: kind)
            if auth.session == nil && worker.session == nil { accept(link) } else { emailLink = link }
        }
    }

    private var appContent: some View {
        Group {
            if let workerSession = worker.session, !workerSession.isExpired {
                EmployeeShellView(session: workerSession, onSignOut: { worker.signOut() }).id(workerSession.accessToken)
            } else if auth.session != nil, auth.mustChoosePassword || account?.mustChangePassword == true {
                NewPasswordView(api: api, welcome: account?.invited == true, onDone: { auth.passwordChosen(); await loadAccount() }, onSignOut: signOut)
            } else if auth.session != nil, let account, account.role == .superAdmin {
                AdminShellView(api: api, email: auth.session?.email, onSignOut: signOut)
            } else if auth.session != nil, let account, account.status != "active" {
                AccountClosedView(status: account.status, email: auth.session?.email, onRetry: loadAccount, onSignOut: signOut)
            } else if auth.session != nil, account == nil {
                accountLoading
            } else if let workspace = workspace, let venueId = workspace.venueId, let venueApi = workspace.api {
                GoTabsView(workspace: workspace, api: venueApi, venueId: venueId, email: auth.session?.email,
                           onOpenVenue: { id, name in pinTarget = VenueRef(id: id, name: name) },
                           onSwitchVenue: switchVenue, onSignOut: signOut)
                    .id(venueId)
            } else if auth.session == nil {
                LoginView(auth: auth, worker: worker)
            } else {
                VenueGateView(auth: auth, api: api, onOpen: { pinTarget = $0 }, onSignOut: signOut)
            }
        }
        .environment(\.services, Set(account?.services ?? AccountInfo.everything))
        .fullScreenCover(item: $pinTarget) { target in
            VenuePinView(api: api, venue: target,
                         onDone: { pinTarget = nil; closeWorkspace(); open(venueId: target.id, name: target.name) },
                         onCancel: { pinTarget = nil }, onForgot: signOut)
                .environment(\.layoutDirection, language.layoutDirection).environment(\.locale, language.locale).modalRoot()
        }
        .task(id: auth.session?.userId) { await loadAccount() }
        .sheet(item: $privateData.newCode) { RecoveryCodeView(code: $0.text).environment(\.locale, language.locale) }
        .onChange(of: phase) { _, p in if p == .active { Task { await loadAccount() } } }
        .task { restore() }
        .onChange(of: worker.session) { _, newValue in
            if newValue != nil { closeWorkspace() }
        }
        .onChange(of: auth.session) { _, newValue in
            if newValue == nil { pinTarget = nil; account = nil; accountError = nil; closeWorkspace() }
        }
        .confirmationDialog(tr("Someone is signed in on this iPhone"), isPresented: Binding(get: { emailLink != nil }, set: { if !$0 { emailLink = nil } }), titleVisibility: .visible, presenting: emailLink) { link in
            Button(tr("Sign out and open the link"), role: .destructive) { worker.signOut(); signOut(); accept(link) }
        } message: { _ in Text(tr("The link from the email belongs to another sign-in.")) }
        .alert("Gastro Smart", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
            Button(tr("OK"), role: .cancel) { openError = nil }
        } message: { Text(openError ?? "") }
    }

    private func accept(_ link: EmailLink) {
        Task { do { try await auth.accept(kind: link.kind, link: link.token) } catch BackendError.http(let code, _) where code < 500 { openError = tr("This link was already used or has expired. Ask for a new one.") } catch { openError = goMessage(error) } }
    }

    private var accountLoading: some View {
        VStack(spacing: 16) {
            SVLogo(size: 60)
            if let accountError {
                Text(accountError).font(.footnote).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                Button(tr("Retry")) { Task { await loadAccount() } }.buttonStyle(SVPrimaryButtonStyle())
                Button(tr("Sign out"), action: signOut).buttonStyle(SVSecondaryButtonStyle())
            } else { ProgressView().tint(SV.accent) }
        }.padding(30).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity).svBackdrop()
    }

    /// Asks the server which app this person gets. The last answer is remembered, so the app also opens without a connection.
    private func loadAccount() async {
        guard let userId = auth.session?.userId else { account = nil; return }
        if account == nil { account = AccountInfo.cached(userId); restore() }
        do {
            let fresh = try await api.account()
            guard auth.session?.userId == userId else { return }
            fresh.cache(userId); account = fresh; accountError = nil
            if fresh.role == .superAdmin || fresh.status != "active" { pinTarget = nil; closeWorkspace() } else { restore() }
            if fresh.role == .owner, fresh.status == "active", !fresh.mustChangePassword, !auth.mustChoosePassword { try? await PrivateData.shared.ready(api) } else { PrivateData.shared.password = nil }
        } catch { accountError = goMessage(error) }
    }

    private func restore() {
        guard workspace == nil else { return }
        if let account, account.role == .owner, account.status == "active", auth.session != nil, !activeVenueId.isEmpty { open(venueId: activeVenueId, name: activeVenueName) }
    }

    private func open(venueId: String, name: String) {
        guard let userId = auth.session?.userId else { return }
        do {
            workspace = try Workspace.openVenue(id: venueId, name: name, api: api, userId: userId)
            activeVenueId = venueId; activeVenueName = name
        } catch { openError = error.localizedDescription }
    }

    private func closeWorkspace() {
        workspace?.close(); workspace = nil
    }

    private func switchVenue() {
        closeWorkspace()
        activeVenueId = ""; activeVenueName = ""
    }

    private func signOut() {
        pinTarget = nil; account = nil; accountError = nil
        closeWorkspace()
        GoNotifier.shared.forgetAll()
        activeVenueId = ""; activeVenueName = ""
        auth.signOut()
    }
}
