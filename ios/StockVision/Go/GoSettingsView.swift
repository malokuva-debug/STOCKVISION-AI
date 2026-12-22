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
    @State private var confirmSignOut = false

    private var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { ProfileScreen(store: store, email: email) } label: {
                        HStack(spacing: 14) {
                            GoImage(api: store.api, name: "profile.jpg", fallbackIcon: "person.fill").frame(width: 60, height: 60).clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.profile.map { $0.displayName.isEmpty ? tr("Add your name") : $0.displayName } ?? " ").font(.title3.weight(.semibold))
                                if let email { Text(email).font(.footnote).foregroundStyle(SV.textSecondary).lineLimit(1) }
                                GoPill(text: tr("Business owner"), color: SV.accent)
                            }
                        }.padding(.vertical, 4)
                    }
                }
                Section(tr("General")) {
                    NavigationLink { LanguagePickerView(store: language, isFirstLaunch: false, onDone: nil).navigationBarTitleDisplayMode(.inline) } label: {
                        LabeledContent { Text(AppLanguage.all.first { $0.code == language.effective }?.nativeName ?? language.effective) } label: { Label(tr("Language"), systemImage: "globe") }
                    }
                    NavigationLink { NotificationScreen(store: store) } label: { LabeledContent { Text(store.prefs.enabled ? tr("On") : tr("Off")) } label: { Label(tr("Notifications"), systemImage: "bell") } }
                }
                Section(store.venue?.name ?? tr("Venue")) {
                    Button { showSchedule = true } label: { LabeledContent { Text(store.venue?.recognitionEnabled == false ? tr("Off") : tr("On")) } label: { Label(tr("Recognition hours"), systemImage: "clock") } }
                    LabeledContent { Text(sync.status).lineLimit(1) } label: { Label(tr("Sync"), systemImage: "arrow.triangle.2.circlepath") }
                    Button(action: onSwitchVenue) { Label(tr("Switch venue"), systemImage: "arrow.left.arrow.right") }
                }
                Section(tr("Venue access")) { NavigationLink { WorkerManagementView(workspace: workspace) } label: { Label(tr("Workers and join codes"), systemImage: "person.2.badge.key") } }
                Section(tr("Security")) {
                    NavigationLink { PasswordScreen(api: store.api) } label: { Label(tr("Change password"), systemImage: "lock") }
                    Button(role: .destructive) { confirmSignOut = true } label: { Label(tr("Sign out"), systemImage: "rectangle.portrait.and.arrow.right").foregroundStyle(SV.danger) }
                }
                Section(tr("About")) {
                    Text(tr("Recordings and activities are deleted automatically after 48 hours. This cannot be extended.")).font(.footnote).foregroundStyle(SV.textSecondary)
                    LabeledContent(tr("Version"), value: version)
                }
            }
            .tint(SV.accent).foregroundStyle(.white)
            .svScreen()
            .navigationTitle(tr("Settings"))
            .navigationDestination(isPresented: $showSchedule) { ScheduleScreen(store: store, venueId: store.venueId) }
            .confirmationDialog(tr("Sign out?"), isPresented: $confirmSignOut, titleVisibility: .visible) { Button(tr("Sign out"), role: .destructive, action: onSignOut) }
        }
    }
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
        Form {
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
        .svScreen().navigationTitle(tr("Profile")).navigationBarTitleDisplayMode(.inline)
        .onAppear { if let p = store.profile { name = p.displayName; currency = p.currency } }
    }
}

private struct PasswordScreen: View {
    let api: BackendAPI
    @State private var one = ""
    @State private var two = ""
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        Form {
            Section { SecureField(tr("New password"), text: $one).textContentType(.newPassword); SecureField(tr("Repeat the password"), text: $two).textContentType(.newPassword) }
                footer: { Text(!two.isEmpty && one != two ? tr("The passwords do not match.") : tr("At least 8 characters.")) }
            Button(tr("Change password")) { Task { busy = true; do { try await api.changePassword(one); one = ""; two = ""; message = tr("Password changed.") } catch { message = goMessage(error) }; busy = false } }.disabled(busy || one.count < 8 || one != two)
            if let message { Text(message).font(.footnote) }
        }.svScreen().navigationTitle(tr("Change password")).navigationBarTitleDisplayMode(.inline)
    }
}

private struct NotificationScreen: View {
    @ObservedObject var store: GoStore
    @State private var error: String?
    var body: some View {
        Form {
            Section { toggle(tr("Notifications"), \.enabled) } footer: { Text(tr("Shown inside the app for 10 seconds while it is open. The activity stays in the list for 48 hours.")) }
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
        }.tint(SV.accent).svScreen().navigationTitle(tr("Notifications")).navigationBarTitleDisplayMode(.inline)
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
        Form {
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
        .tint(SV.accent).svScreen().navigationTitle(tr("Recognition hours")).navigationBarTitleDisplayMode(.inline)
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
