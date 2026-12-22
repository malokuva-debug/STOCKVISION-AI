import SwiftUI

struct RootView: View {
    @StateObject private var auth: AuthStore
    @StateObject private var language = LanguageStore()
    @StateObject private var worker = WorkerSessionStore()
    private let api: BackendAPI
    @AppStorage("offlineMode") private var offlineMode = false
    @AppStorage("activeVenueId") private var activeVenueId = ""
    @AppStorage("activeVenueName") private var activeVenueName = ""
    @State private var workspace: Workspace?
    @State private var openError: String?
    @State private var pinTarget: VenueRef?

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
        .tint(SV.accent)
        .svBackdrop()
    }

    private var appContent: some View {
        Group {
            if let workerSession = worker.session, !workerSession.isExpired {
                WorkerHomeView(session: workerSession, onSignOut: { worker.signOut() })
            } else if let workspace = workspace, let venueId = workspace.venueId, let venueApi = workspace.api {
                GoTabsView(workspace: workspace, api: venueApi, venueId: venueId, email: auth.session?.email,
                           onOpenVenue: { id, name in pinTarget = VenueRef(id: id, name: name) },
                           onSwitchVenue: switchVenue, onSignOut: signOut)
                    .id(venueId)
            } else if let workspace = workspace {
                MainTabView(workspace: workspace, userEmail: auth.session?.email, onSwitchVenue: switchVenue, onSignOut: signOut)
            } else if offlineMode {
                ProgressView(tr("Opening…"))
            } else if auth.session == nil {
                LoginView(auth: auth, worker: worker, useOffline: { offlineMode = true; openOffline() })
            } else {
                VenueGateView(auth: auth, api: api, onOpen: { pinTarget = $0 }, onSignOut: signOut)
            }
        }
        .fullScreenCover(item: $pinTarget) { target in
            VenuePinView(api: api, venue: target,
                         onDone: { pinTarget = nil; closeWorkspace(); open(venueId: target.id, name: target.name) },
                         onCancel: { pinTarget = nil }, onForgot: signOut)
                .environment(\.layoutDirection, language.layoutDirection).environment(\.locale, language.locale).preferredColorScheme(.dark)
        }
        .task { restore() }
        .onChange(of: worker.session) { _, newValue in
            if newValue != nil { closeWorkspace(); offlineMode = false }
        }
        .onChange(of: auth.session) { _, newValue in
            if newValue == nil, !offlineMode { pinTarget = nil; closeWorkspace() }
        }
        .alert("STOCKVISION GO", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
            Button(tr("OK"), role: .cancel) { openError = nil }
        } message: { Text(openError ?? "") }
    }

    private func restore() {
        guard workspace == nil else { return }
        if offlineMode { openOffline() }
        else if auth.session != nil, !activeVenueId.isEmpty { open(venueId: activeVenueId, name: activeVenueName) }
    }

    private func openOffline() {
        do { workspace = try Workspace.openOffline() }
        catch { openError = error.localizedDescription; offlineMode = false }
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
        if offlineMode { offlineMode = false }
    }

    private func signOut() {
        pinTarget = nil
        closeWorkspace()
        GoNotifier.shared.forgetAll()
        activeVenueId = ""; activeVenueName = ""
        offlineMode = false
        auth.signOut()
    }
}
