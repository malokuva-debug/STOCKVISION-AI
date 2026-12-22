import SwiftUI

struct VenueRef: Identifiable, Equatable { let id: String; let name: String }

struct VenuePinResult: Decodable {
    let status: String              // ok | wrong | locked | not_set | weak | sign_in_again
    var left: Int?
    var retryAfter: Int?
    enum CodingKeys: String, CodingKey { case status, left, retryAfter = "retry_after" }
}

/// Venue PIN. Checked on the server with a pause after wrong attempts; the phone never stores it (migration 0015).
extension BackendAPI {
    func venuesWithPin() async throws -> Set<String> { Set(try JSONDecoder().decode([String].self, from: await rpc("venues_with_pin"))) }
    func verifyVenuePin(_ venueId: String, _ pin: String) async throws -> VenuePinResult {
        try JSONDecoder().decode(VenuePinResult.self, from: await rpc("verify_venue_pin", ["p_location": venueId, "p_pin": pin]))
    }
    func setVenuePin(_ venueId: String, _ pin: String, current: String?) async throws -> VenuePinResult {
        try JSONDecoder().decode(VenuePinResult.self, from: await rpc("set_venue_pin", ["p_location": venueId, "p_pin": pin, "p_current": current]))
    }
    func createVenue(name: String, address: String, timezone: String) async throws -> String {
        guard let session = await auth.session else { throw BackendError.notSignedIn }
        let id = try await createLocation(ownerId: session.userId, email: session.email, name: name)
        try await updateVenue(id: id, ["address": address, "timezone": timezone])
        return id
    }
}

// MARK: - Choose a venue (after sign-in, and from "Switch venue")

struct VenueGateView: View {
    @ObservedObject var auth: AuthStore
    let api: BackendAPI
    let onOpen: (VenueRef) -> Void
    let onSignOut: () -> Void
    @EnvironmentObject private var language: LanguageStore
    @State private var venues: [VenueOverview] = []
    @State private var subscriptions: [String: VenueSubscription] = [:]
    @State private var closed: VenueRef?
    @State private var name = ""
    @State private var loaded = false
    @State private var error: String?
    @State private var adding = false
    @State private var showLanguages = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topBar
                VStack(alignment: .leading, spacing: 5) {
                    Text(GoFormat.greeting(name)).font(.title.bold()).foregroundStyle(.white)
                    Text(tr("Choose a venue and enter its PIN")).font(.subheadline).foregroundStyle(SV.textSecondary)
                }.padding(.top, 10)
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                ForEach(venues) { v in
                    Button { choose(VenueRef(id: v.id, name: v.name)) } label: { VenueCard(api: api, venue: v, icon: isClosed(v.id) ? "banknote" : "lock.fill", notice: isClosed(v.id) ? subscriptions[v.id].map { SubscriptionText.state($0) } : nil) }.buttonStyle(SVPressStyle())
                }
                if loaded && venues.isEmpty {
                    GoEmpty(icon: "building.2", title: tr("No venues yet"), text: tr("Create your bar or restaurant to get started."))
                }
                if loaded {
                    Button { adding = true } label: {
                        Label(tr("Add venue"), systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(SV.accent)
                            .frame(maxWidth: .infinity).padding(.vertical, 18).contentShape(Rectangle())
                            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(SV.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
                    }.buttonStyle(.plain)
                }
                if !loaded && error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(60) }
            }
            .padding(18)
        }
        .refreshable { await load() }
        .svBackdrop()
        .task { await load() }
        .sheet(isPresented: $adding) {
            VenueForm(title: tr("New venue"), name: "", address: "", timezone: TimeZone.current.identifier) { name, address, zone in
                do {
                    let id = try await api.createVenue(name: name, address: address, timezone: zone)
                    await load()
                    // open it once the form has closed: two sheets cannot swap in the same moment
                    Task { try? await Task.sleep(nanoseconds: 600_000_000); choose(VenueRef(id: id, name: name)) }
                    return nil
                } catch { return goMessage(error) }
            }
        }
        .fullScreenCover(item: $closed) { v in SubscriptionClosedView(api: api, venue: v, onBack: { closed = nil }, onRecheck: load) }
        .sheet(isPresented: $showLanguages) {
            NavigationStack { LanguagePickerView(store: language, isFirstLaunch: false, onDone: { showLanguages = false }).navigationBarTitleDisplayMode(.inline) }.preferredColorScheme(.dark)
        }
    }

    private func isClosed(_ id: String) -> Bool { subscriptions[id].map { !$0.isOn } ?? false }
    private func choose(_ v: VenueRef) { if isClosed(v.id) { closed = v } else { onOpen(v) } }

    private var topBar: some View {
        HStack(spacing: 9) {
            SVLogo(size: 28)
            (Text("STOCKVISION").foregroundColor(.white) + Text(" GO").foregroundColor(SV.accent)).font(.subheadline.weight(.bold))
            Spacer()
            Menu {
                if let email = auth.session?.email { Text(email) }
                Button { showLanguages = true } label: { Label(tr("Language"), systemImage: "globe") }
                Button(role: .destructive, action: onSignOut) { Label(tr("Sign out"), systemImage: "rectangle.portrait.and.arrow.right") }
            } label: {
                GoImage(api: api, name: "profile.jpg", fallbackIcon: "person.fill").frame(width: 38, height: 38).clipShape(Circle()).overlay(Circle().stroke(SV.stroke, lineWidth: 1))
            }.accessibilityLabel(tr("Account"))
        }
    }

    private func load() async {
        do {
            async let v = api.venues()
            async let s = api.subscriptions()
            let (list, subs) = try await (v, s)
            subscriptions = Dictionary((subs?.venues ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            venues = list; loaded = true; error = nil
            if let c = closed, !isClosed(c.id) { closed = nil }
            if let p = try? await api.profile() { name = p.displayName }
        } catch { if !Task.isCancelled, (error as? URLError)?.code != .cancelled { self.error = goMessage(error) } }
    }
}

/// The venue as a picture card, used when choosing a venue and in the Venues tab.
struct VenueCard: View {
    let api: BackendAPI
    let venue: VenueOverview
    var isOpen = false
    var icon = "chevron.right"
    var notice: String?
    var body: some View {
        GoImage(api: api, name: "\(venue.id)/venue.jpg", fallbackIcon: "building.2")
            .frame(height: 168)
            .overlay(LinearGradient(colors: [.black.opacity(0.10), .black.opacity(0.82)], startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    GoPill(text: venue.isActive ? tr("Active") : tr("Inactive"), color: venue.isActive ? SV.ok : SV.textSecondary, dot: true).background(.black.opacity(0.5), in: Capsule())
                    if let notice { GoPill(text: notice, color: SV.warn).background(.black.opacity(0.5), in: Capsule()) }
                    if isOpen { GoPill(text: tr("Open now"), color: .white).background(SV.accent, in: Capsule()) }
                    if venue.openRisks > 0 { GoPill(text: tr("%d to review", venue.openRisks), color: SV.warn).background(.black.opacity(0.5), in: Capsule()) }
                }.padding(12)
            }
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(venue.name).font(.title3.bold()).foregroundStyle(.white).lineLimit(1)
                        if let a = venue.address, !a.isEmpty { Text(a).font(.footnote).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
                        HStack(spacing: 5) {
                            Image(systemName: "video").imageScale(.small)
                            Text(venue.camerasTotal == 0 ? tr("No cameras yet") : tr("%d of %d cameras online", venue.camerasOnline, venue.camerasTotal))
                            if let last = venue.lastActivityAt { Text("· " + GoFormat.ago(last)) }
                        }.font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(.white).frame(width: 38, height: 38).background(.white.opacity(0.16), in: Circle())
                }.padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(isOpen ? SV.accent.opacity(0.7) : SV.stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}

struct SVPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.98 : 1).opacity(configuration.isPressed ? 0.9 : 1).animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - PIN

struct VenuePinView: View {
    enum Purpose { case open, change }
    let api: BackendAPI
    let venue: VenueRef
    var purpose = Purpose.open
    /// PIN accepted (open) or replaced (change).
    let onDone: () -> Void
    let onCancel: () -> Void
    /// Signs the account out; after signing in again this venue asks for a new PIN.
    let onForgot: () -> Void

    static let resetKey = "pinResetVenue"
    private enum Step { case loading, unavailable, enter, create, confirm }
    @State private var step = Step.loading
    @State private var digits = ""
    @State private var first = ""
    @State private var current: String?
    @State private var note: String?
    @State private var lockedUntil: Date?
    @State private var busy = false
    @State private var shakes: CGFloat = 0
    @State private var confirmForgot = false

    private var title: String {
        switch step {
        case .loading, .unavailable: return " "
        case .enter: return purpose == .change ? tr("Enter the current PIN") : tr("Enter the venue PIN")
        case .create: return tr("Choose a 4-digit PIN")
        case .confirm: return tr("Repeat the PIN")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onCancel) { Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(.white).frame(width: 38, height: 38).background(SV.raised, in: Circle()) }.accessibilityLabel(tr("Cancel"))
                Spacer()
            }
            Spacer(minLength: 8)
            GoImage(api: api, name: "\(venue.id)/venue.jpg", fallbackIcon: "building.2").frame(width: 76, height: 76).clipShape(Circle()).overlay(Circle().stroke(SV.accent.opacity(0.6), lineWidth: 2))
            Text(venue.name).font(.title3.bold()).foregroundStyle(.white).lineLimit(1).padding(.top, 12)
            Text(title).font(.subheadline).foregroundStyle(SV.textSecondary).padding(.top, 3)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(i < digits.count ? SV.accent : .clear).frame(width: 15, height: 15).overlay(Circle().stroke(i < digits.count ? SV.accent : SV.textSecondary, lineWidth: 1.5))
                }
            }
            .modifier(Shake(amount: shakes)).padding(.top, 24)
            .accessibilityElement().accessibilityLabel(tr("PIN")).accessibilityValue("\(digits.count) / 4")
            message.font(.footnote).multilineTextAlignment(.center).frame(minHeight: 38).padding(.top, 12)
            Spacer(minLength: 8)
            if step == .unavailable { Button(tr("Retry")) { Task { await load() } }.buttonStyle(SVPrimaryButtonStyle()).padding(.bottom, 40) }
            else { keypad }
            Button(tr("Forgot PIN?")) { confirmForgot = true }.font(.subheadline.weight(.semibold)).tint(SV.accent).padding(.top, 18)
                .opacity(step == .enter ? 1 : 0).disabled(step != .enter)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .frame(maxWidth: 480).frame(maxWidth: .infinity, maxHeight: .infinity)
        .svBackdrop()
        .task { await load() }
        .confirmationDialog(tr("Forgot PIN?"), isPresented: $confirmForgot, titleVisibility: .visible) {
            Button(tr("Sign in again")) { UserDefaults.standard.set(venue.id, forKey: Self.resetKey); onForgot() }
        } message: { Text(tr("Sign in to your account again, then open this venue to choose a new PIN.")) }
    }

    @ViewBuilder private var message: some View {
        if let until = lockedUntil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = Int(until.timeIntervalSince(context.date).rounded(.up))
                if left > 0 { Text(tr("Too many wrong attempts. Try again in %@.", String(format: "%d:%02d", left / 60, left % 60))).foregroundStyle(SV.warn) } else { Text(tr("You can try again now.")).foregroundStyle(SV.textSecondary) }
            }
        } else if let note { Text(note).foregroundStyle(SV.warn) }
        else if step == .create { Text(tr("You will need it every time this venue is opened.")).foregroundStyle(SV.textSecondary) }
        else if step == .loading || busy { ProgressView().tint(SV.accent) } else { Text(" ") }
    }

    private var keypad: some View {
        Grid(horizontalSpacing: 24, verticalSpacing: 13) {
            ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in GridRow { ForEach(row, id: \.self) { key($0) } } }
            GridRow {
                Color.clear.frame(width: 74, height: 74)
                key(0)
                Button { if !digits.isEmpty { digits.removeLast() } } label: { Image(systemName: "delete.left").font(.title2).foregroundStyle(.white).frame(width: 74, height: 74).contentShape(Circle()) }.accessibilityLabel(tr("Delete"))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .disabled(busy || step == .loading).opacity(step == .loading ? 0.4 : 1)
    }

    private func key(_ n: Int) -> some View {
        Button { tap(n) } label: { Text("\(n)").font(.system(size: 30, weight: .medium, design: .rounded)) }.buttonStyle(PinKeyStyle())
    }

    private func tap(_ n: Int) {
        if let until = lockedUntil { if until > Date() { return }; lockedUntil = nil }
        guard !busy, digits.count < 4 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        note = nil; digits += "\(n)"
        if digits.count == 4 { busy = true; Task { try? await Task.sleep(nanoseconds: 120_000_000); await submit(); busy = false } }
    }

    private func go(_ next: Step, note: String? = nil) { digits = ""; step = next; self.note = note }
    private func refuse(_ text: String?) {
        digits = ""; note = text
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        withAnimation(.linear(duration: 0.35)) { shakes += 1 }
    }

    private func load() async {
        note = nil; step = .loading
        do {
            let has = try await api.venuesWithPin().contains(venue.id)
            go(has && UserDefaults.standard.string(forKey: Self.resetKey) != venue.id ? .enter : .create)
        } catch { go(.unavailable, note: goMessage(error)) }
    }

    private func submit() async {
        let pin = digits
        do {
            switch step {
            case .enter:
                let r = try await api.verifyVenuePin(venue.id, pin)
                if r.status == "ok" { if purpose == .open { succeed() } else { current = pin; go(.create) } } else { answer(r) }
            case .create:
                if VenuePinView.isWeak(pin) { refuse(tr("This PIN is too easy to guess. Choose another one.")) } else { first = pin; go(.confirm) }
            case .confirm:
                guard pin == first else { step = .create; refuse(tr("The PINs do not match. Start again.")); return }
                let r = try await api.setVenuePin(venue.id, pin, current: current)
                if r.status == "ok" { succeed() } else { answer(r) }
            case .loading, .unavailable: break
            }
        } catch { refuse(goMessage(error)) }
    }

    private func answer(_ r: VenuePinResult) {
        switch r.status {
        case "not_set": go(.create)
        case "no_subscription": step = .enter; refuse(tr("The subscription of this venue is not running."))
        case "locked": step = .enter; refuse(nil); lockedUntil = Date().addingTimeInterval(Double(r.retryAfter ?? 60))
        case "weak": step = .create; refuse(tr("This PIN is too easy to guess. Choose another one."))
        case "sign_in_again":
            UserDefaults.standard.removeObject(forKey: Self.resetKey)
            step = .enter; refuse(tr("This venue already has a PIN. Enter it, or tap Forgot PIN."))
        default: step = .enter; refuse(tr("Wrong PIN. %d attempts left.", r.left ?? 0))
        }
    }

    private func succeed() {
        if UserDefaults.standard.string(forKey: Self.resetKey) == venue.id { UserDefaults.standard.removeObject(forKey: Self.resetKey) }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onDone()
    }

    /// Same rule as the server: not one repeated digit, not a run like 1234 or 8765.
    static func isWeak(_ pin: String) -> Bool { Set(pin).count == 1 || "0123456789".contains(pin) || "9876543210".contains(pin) }
}

private struct PinKeyStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(.white).frame(width: 74, height: 74)
            .background(configuration.isPressed ? SV.accent : SV.raised, in: Circle()).overlay(Circle().stroke(SV.stroke, lineWidth: 1))
            .contentShape(Circle()).animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

private struct Shake: GeometryEffect {
    var amount: CGFloat
    var animatableData: CGFloat { get { amount } set { amount = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 9 * sin(amount * .pi * 6), y: 0)) }
}
