import SwiftUI

struct GoSettingsView: View {
    @ObservedObject var store: GoStore
    @ObservedObject var sync: SyncEngine
    let workspace: Workspace
    let email: String?
    @Binding var showSchedule: Bool
    let onSwitchVenue: () -> Void
    let onSignOut: () -> Void
    @EnvironmentObject private var language: LanguageStore
    @ObservedObject private var notifier = GoNotifier.shared
    @ObservedObject private var privateData = PrivateData.shared
    @Environment(\.services) private var services
    @State private var confirmSignOut = false
    @State private var changingPin = false
    @State private var pinChanged = false

    private var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }
    private var notificationState: (String, Color) {
        if !store.prefs.enabled { return (tr("Off"), SV.textSecondary) }
        return notifier.status == .denied ? (tr("Blocked"), SV.warn) : (tr("On"), SV.textSecondary)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    GoHeader(title: tr("Settings"), subtitle: "")
                    NavigationLink { ProfileScreen(store: store, email: email) } label: { profileCard }.buttonStyle(SVPressStyle())
                    venueCard
                    SettingsGroup(title: tr("Venue")) {
                        NavigationLink { ReportView(api: store.api, kind: .owner(venues: store.venues.map { VenueRef(id: $0.id, name: $0.name) })) } label: { SettingsRow(icon: "chart.bar.fill", color: SV.accent, title: tr("Sales report"), value: "PDF") }
                        SettingsDivider()
                        NavigationLink { OwnerSubscriptionScreen(api: store.api, onChange: { await store.refresh() }) } label: { SettingsRow(icon: "banknote.fill", color: .green, title: tr("Subscription"), value: store.subscription.map { SubscriptionText.state($0) }, valueColor: (store.subscription?.openAmount ?? 0) > 0 ? SV.warn : SV.textSecondary) }
                        if services.contains("recognition") {
                        SettingsDivider()
                        Button { showSchedule = true } label: { SettingsRow(icon: "clock.fill", color: SV.accent, title: tr("Recognition hours"), value: store.venue?.recognitionEnabled == false ? tr("Off") : tr("On")) }
                        }
                        if services.contains("workers") {
                        SettingsDivider()
                        NavigationLink { WorkerManagementView(workspace: workspace) } label: { SettingsRow(icon: "person.2.fill", color: .green, title: tr("Workers and join codes")) }
                        }
                        SettingsDivider()
                        Button { changingPin = true } label: { SettingsRow(icon: "lock.fill", color: .indigo, title: tr("Venue PIN"), value: tr("Change")) }
                    }
                    SettingsGroup(title: tr("General")) {
                        NavigationLink { NotificationScreen(store: store) } label: { SettingsRow(icon: "bell.badge.fill", color: .red, title: tr("Notifications"), value: notificationState.0, valueColor: notificationState.1) }
                        SettingsDivider()
                        NavigationLink { LanguagePickerView(store: language, isFirstLaunch: false, onDone: nil).navigationBarTitleDisplayMode(.inline) } label: {
                            SettingsRow(icon: "globe", color: .teal, title: tr("Language"), value: AppLanguage.all.first { $0.code == language.effective }?.nativeName ?? language.effective)
                        }
                    }
                    SettingsGroup(title: tr("Security"), footer: tr("Recordings and activities are deleted automatically after 48 hours. This cannot be extended.")) {
                        if privateData.state != .off { NavigationLink { PrivateDataScreen(api: store.api) } label: { SettingsRow(icon: "lock.shield.fill", color: .purple, title: tr("Private data"), value: privateData.state == .open ? tr("Encrypted") : (privateData.state == .locked ? tr("Locked") : tr("Not encrypted yet")), valueColor: privateData.state == .open ? SV.ok : SV.warn) }; SettingsDivider() }
                        NavigationLink { PasswordScreen(api: store.api) } label: { SettingsRow(icon: "key.fill", color: .gray, title: tr("Change password")) }
                        SettingsDivider()
                        Button { confirmSignOut = true } label: { SettingsRow(icon: "rectangle.portrait.and.arrow.right", color: SV.danger, title: tr("Sign out"), titleColor: SV.danger, chevron: false) }
                    }
                    VStack(spacing: 3) { Text("Gastro Smart \(version)"); Text(sync.status) }.font(.caption).foregroundStyle(SV.textSecondary).frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
            }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .task { await notifier.refreshStatus() }
            .navigationDestination(isPresented: $showSchedule) { ScheduleScreen(store: store, venueId: store.venueId) }
            .confirmationDialog(tr("Sign out?"), isPresented: $confirmSignOut, titleVisibility: .visible) { Button(tr("Sign out"), role: .destructive, action: onSignOut) }
            .fullScreenCover(isPresented: $changingPin) {
                VenuePinView(api: store.api, venue: VenueRef(id: store.venueId, name: store.venue?.name ?? workspace.venueName), purpose: .change,
                             onDone: { changingPin = false; pinChanged = true }, onCancel: { changingPin = false }, onForgot: { changingPin = false; onSignOut() }).modalRoot()
            }
            .alert(tr("The venue PIN was changed."), isPresented: $pinChanged) { Button(tr("OK"), role: .cancel) {} }
        }
    }

    private var profileCard: some View {
        HStack(spacing: 15) {
            GoImage(api: store.api, name: "profile.jpg", fallbackIcon: "person.fill").frame(width: 66, height: 66).clipShape(Circle()).overlay(Circle().stroke(SV.stroke, lineWidth: 1))
            VStack(alignment: .leading, spacing: 4) {
                Text(store.profile.map { $0.displayName.isEmpty ? tr("Add your name") : $0.displayName } ?? " ").font(.title3.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if let email { Text(email).font(.footnote.weight(.light)).foregroundStyle(SV.textSecondary).lineLimit(1) }
                GoPill(text: tr("Business owner"), color: SV.accent)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(SV.textSecondary)
        }
        .padding(16).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).contentShape(Rectangle())
    }

    private var venueCard: some View {
        Button(action: onSwitchVenue) {
            HStack(spacing: 13) {
                GoImage(api: store.api, name: "\(store.venueId)/venue.jpg", fallbackIcon: "building.2").frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("Open now")).font(.caption).foregroundStyle(SV.textSecondary)
                    Text(store.venue?.name ?? workspace.venueName).font(.headline).foregroundStyle(.white).lineLimit(1)
                }
                Spacer(minLength: 6)
                Label(tr("Switch venue"), systemImage: "arrow.left.arrow.right").font(.footnote.weight(.semibold)).foregroundStyle(SV.accent).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 9).background(SV.accent.opacity(0.14), in: Capsule())
            }
            .padding(12).background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(SVPressStyle())
    }
}

// MARK: - Building blocks

struct SettingsGroup<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(SV.textSecondary).padding(.leading, 6)
            VStack(spacing: 0) { content }.background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            if let footer { Text(footer).font(.caption).foregroundStyle(SV.textSecondary).padding(.horizontal, 6) }
        }
    }
}

struct SettingsDivider: View { var body: some View { Rectangle().fill(SV.bg).frame(height: 1.5).padding(.leading, 56).padding(.trailing, 16) } }

struct SettingsRow: View {
    let icon: String
    let color: Color
    let title: String
    var value: String?
    var valueColor = SV.textSecondary
    var titleColor = Color.white
    var chevron = true
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(color == SV.danger ? SV.danger : .white.opacity(0.85)).frame(width: 26)
            Text(title).font(.body).foregroundStyle(titleColor).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let value { Text(value).font(.subheadline).foregroundStyle(valueColor).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7)) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 58).contentShape(Rectangle())
    }
}

/// A Form in the app's own colours. The system's grey rows do not belong on the navy background.
struct SVForm<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { Form { Group { content }.listRowBackground(SV.surface) }.tint(SV.accent).svScreen() }
}

private struct ProfileScreen: View {
    @ObservedObject var store: GoStore
    let email: String?
    @State private var name = ""
    @State private var currency = "EUR"
    @State private var message: String?
    @State private var busy = false
    private let currencies = ["EUR", "ALL", "MKD", "RSD", "BAM", "CHF", "GBP", "USD", "TRY", "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "RON", "BGN", "CAD", "AUD", "AED"]
    var body: some View {
        SVForm {
            Section {
                HStack { Spacer(); VStack(spacing: 10) {
                    GoImage(api: store.api, name: "profile.jpg", fallbackIcon: "person.fill").frame(width: 96, height: 96).clipShape(Circle())
                    GoImagePicker(api: store.api, name: "profile.jpg", onDone: { message = $0 ?? tr("Photo saved.") }) { Text(tr("Change photo")).font(.subheadline.weight(.semibold)) }
                }; Spacer() }
            }.listRowBackground(Color.clear)
            Section { TextField(tr("Your name or business name"), text: $name); if let email { LabeledContent(tr("Email"), value: email) } } footer: { Text(tr("This name is shown in the app and in greetings.")) }
            Section { Picker(tr("Currency"), selection: $currency) { ForEach(currencies.contains(currency) ? currencies : [currency] + currencies, id: \.self) { Text($0).tag($0) } } }
            Section { Button(tr("Save")) { Task { busy = true; message = await store.save(OwnerProfile(displayName: String(name.trimmingCharacters(in: .whitespaces).prefix(80)), currency: currency)) ?? tr("Saved."); busy = false } }.disabled(busy) }
            if let message { Text(message).font(.footnote) }
        }
        .navigationTitle(tr("Profile")).navigationBarTitleDisplayMode(.inline)
        .onAppear { if let p = store.profile { name = p.displayName; currency = p.currency } }
    }
}

struct PasswordScreen: View {
    let api: BackendAPI
    @State private var one = ""
    @State private var two = ""
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        SVForm {
            Section { SecureField(tr("New password"), text: $one).textContentType(.newPassword); SecureField(tr("Repeat the password"), text: $two).textContentType(.newPassword) }
                footer: { Text(!two.isEmpty && one != two ? tr("The passwords do not match.") : tr("At least 8 characters.")) }
            Button(tr("Change password")) { Task { busy = true; await change(); busy = false } }.disabled(busy || one.count < 8 || one != two)
            if let message { Text(message).font(.footnote) }
        }.navigationTitle(tr("Change password")).navigationBarTitleDisplayMode(.inline)
    }
    private func change() async {
        do { try await api.changePassword(one) } catch { message = goMessage(error); return }
        let new = one; one = ""; two = ""; message = tr("Password changed.")
        // the private data is locked with the password, so it gets the new one too; the Super Admin has none
        guard PrivateData.shared.state != .off else { return }
        PrivateData.shared.password = new
        do { try await PrivateData.shared.ready(api) } catch { PrivateData.shared.password = nil; message = tr("The password was changed, but your private data still opens with the old one. Sign out and in again.") }
    }
}

private struct NotificationScreen: View {
    @ObservedObject var store: GoStore
    @ObservedObject private var notifier = GoNotifier.shared
    @Environment(\.scenePhase) private var phase
    @State private var error: String?

    /// The real thing: a notification at once, also with everything closed. Apple allows it for web apps; this build has no push of its own.
    @State private var web: URL?
    @ViewBuilder private var closedApp: some View {
        if store.prefs.enabled, let web {
            Section {
                VStack(alignment: .leading, spacing: 11) {
                    Label(tr("Also when the app is closed"), systemImage: "bell.and.waves.left.and.right.fill").font(.subheadline.weight(.semibold))
                    Text(tr("This app can only check from time to time in the background. For instant notifications put the web version on your Home Screen as well: open it in Safari, tap Share, then Add to Home Screen, and switch notifications on there.")).font(.footnote).foregroundStyle(SV.textSecondary)
                    Button(tr("Open the web version")) { UIApplication.shared.open(web) }.buttonStyle(SVPrimaryButtonStyle())
                }.padding(.vertical, 6)
            }
        }
    }
    private func findWeb() async {
        struct Setup: Decodable { let web: String? }
        guard let data = try? await store.api.rpc("push_setup"), let s = try? JSONDecoder().decode(Setup.self, from: data), let text = s.web, text.hasPrefix("https://") else { return }
        web = URL(string: text)
    }

    @ViewBuilder private var permission: some View {
        if store.prefs.enabled {
            Section {
                switch notifier.status {
                case .denied:
                    VStack(alignment: .leading, spacing: 11) {
                        Label(tr("Notifications are blocked on this iPhone"), systemImage: "bell.slash.fill").font(.subheadline.weight(.semibold)).foregroundStyle(SV.warn)
                        Text(tr("Open the iPhone settings, tap Notifications and switch them on for Gastro Smart.")).font(.footnote).foregroundStyle(SV.textSecondary)
                        Button(tr("Open iPhone settings")) { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) } }.buttonStyle(SVPrimaryButtonStyle())
                    }.padding(.vertical, 6)
                case .notDetermined:
                    VStack(alignment: .leading, spacing: 11) {
                        Label(tr("Allow notifications on this iPhone"), systemImage: "bell.badge.fill").font(.subheadline.weight(.semibold))
                        Button(tr("Allow notifications")) { Task { await notifier.ask() } }.buttonStyle(SVPrimaryButtonStyle())
                    }.padding(.vertical, 6)
                default:
                    HStack { Label(tr("Allowed on this iPhone"), systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(SV.ok); Spacer(); Button(tr("Send a test")) { notifier.sendTest() }.font(.subheadline.weight(.semibold)).buttonStyle(.borderless) }
                }
            }
        }
    }

    var body: some View {
        SVForm {
            closedApp
            permission
            Section { toggle(tr("Notifications"), \.enabled) } footer: { Text(tr("While the app is open they show for 10 seconds. When it is closed, the iPhone checks for new activities from time to time, so they can arrive with a delay.")) }
            Section {
                toggle(tr("Action Required"), \.actionRequired); toggle(tr("Suspicious"), \.suspicious)
                toggle(tr("Confirmed Sale"), \.confirmedSale); toggle(tr("Camera offline"), \.cameraOffline); toggle(tr("Vibration"), \.sound)
            }.disabled(!store.prefs.enabled)
            Section(tr("Venues")) {
                ForEach(store.venues) { v in
                    Toggle(v.name, isOn: Binding(get: { !store.prefs.mutedLocationIds.contains(v.id) }, set: { on in var p = store.prefs; p.mutedLocationIds.removeAll { $0 == v.id }; if !on { p.mutedLocationIds.append(v.id) }; save(p) }))
                }
            }.disabled(!store.prefs.enabled)
            if let error { Text(error).font(.footnote).foregroundStyle(SV.danger) }
        }.tint(SV.accent).navigationTitle(tr("Notifications")).navigationBarTitleDisplayMode(.inline)
        .task { await notifier.refreshStatus(); await findWeb() }
        .onChange(of: phase) { _, p in if p == .active { Task { await notifier.refreshStatus() } } }
        .onChange(of: store.prefs.enabled) { _, on in if on { Task { await notifier.ask() } } }
    }
    private func toggle(_ title: String, _ key: WritableKeyPath<NotificationPrefs, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { store.prefs[keyPath: key] }, set: { var p = store.prefs; p[keyPath: key] = $0; save(p) }))
    }
    private func save(_ p: NotificationPrefs) { Task { error = await store.save(p) } }
}

struct ScheduleScreen: View {
    @ObservedObject var store: GoStore
    let venueId: String
    struct Day: Identifiable, Equatable { let id: Int; var on: Bool; var start: Date; var end: Date }
    @State private var enabled = true
    @State private var always = true
    @State private var perDay = false
    @State private var days: [Day] = (0..<7).map { Day(id: $0, on: true, start: Self.time("08:00"), end: Self.time("23:00")) }
    @State private var loaded = false
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        SVForm {
            if loaded {
                Section { Toggle(tr("Recognition"), isOn: $enabled) } footer: { Text(tr("Cameras stay connected. Outside these hours nothing is analysed and no activities are created.")) }
                if enabled {
                    Section { Toggle(tr("All day, every day"), isOn: $always) }
                    if !always {
                        Section {
                            Toggle(tr("Different hours per day"), isOn: $perDay)
                            if !perDay { DatePicker(tr("Start time"), selection: all(\.start), displayedComponents: .hourAndMinute); DatePicker(tr("End time"), selection: all(\.end), displayedComponents: .hourAndMinute) }
                        } footer: { Text(tr("An end time before the start time runs past midnight.")) }
                        Section(tr("Active days")) {
                            ForEach($days) { $day in
                                Toggle(Self.dayName(day.id), isOn: $day.on)
                                if perDay && day.on { HStack { DatePicker("", selection: $day.start, displayedComponents: .hourAndMinute).labelsHidden(); Text("–"); DatePicker("", selection: $day.end, displayedComponents: .hourAndMinute).labelsHidden(); Spacer() } }
                            }
                        }
                    }
                }
                Section { Button(tr("Save")) { Task { await save() } }.disabled(busy || (enabled && !always && !days.contains { $0.on })) }
            } else if message == nil { ProgressView() }
            if let message { Text(message).font(.footnote) }
        }
        .tint(SV.accent).navigationTitle(tr("Recognition hours")).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func all(_ key: WritableKeyPath<Day, Date>) -> Binding<Date> {
        Binding(get: { (days.first { $0.on } ?? days[0])[keyPath: key] }, set: { v in for i in days.indices { days[i][keyPath: key] = v } })
    }
    private static func dayName(_ i: Int) -> String {       // 0 = Monday
        var c = Calendar(identifier: .gregorian); c.locale = GoFormat.locale
        return c.standaloneWeekdaySymbols[(i + 1) % 7].capitalized(with: GoFormat.locale)
    }
    private static func time(_ s: String) -> Date {
        let p = s.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(bySettingHour: p.first ?? 0, minute: p.count > 1 ? p[1] : 0, second: 0, of: Date()) ?? Date()
    }
    private static func text(_ d: Date) -> String { let c = Calendar.current.dateComponents([.hour, .minute], from: d); return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0) }

    private func load() async {
        guard !loaded else { return }
        do {
            let rows = try await store.api.schedule(venueId: venueId)
            enabled = store.venues.first { $0.id == venueId }?.recognitionEnabled ?? true
            always = rows.isEmpty
            if !rows.isEmpty {
                for i in days.indices { days[i].on = false }
                for r in rows where days.indices.contains(r.weekday) { days[r.weekday] = Day(id: r.weekday, on: true, start: Self.time(r.startTime), end: Self.time(r.endTime)) }
                perDay = Set(rows.map { $0.startTime + $0.endTime }).count > 1
            }
            loaded = true; message = nil
        } catch { message = goMessage(error) }
    }
    private func save() async {
        busy = true; defer { busy = false }
        let rows: [[String: Any]]? = always ? nil : days.filter { $0.on }.map { ["weekday": $0.id, "start": Self.text($0.start), "end": Self.text($0.end)] }
        do { try await store.api.setSchedule(venueId: venueId, enabled: enabled, days: rows); await store.refresh(); message = tr("Saved.") } catch { message = goMessage(error) }
    }
}
