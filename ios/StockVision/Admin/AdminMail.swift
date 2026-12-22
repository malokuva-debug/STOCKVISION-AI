import SwiftUI
import WebKit

// Emails to customers: the mail server they are sent through, and announcements. In English on purpose, like all Super Admin screens.

struct MailServer: Decodable, Equatable { var host: String, port: Int, username: String, fromEmail: String, fromName: String; let hasPassword: Bool; var security: String? }
struct AnnouncementText: Codable, Equatable {
    var title = "", intro = "", body = "", highlight = "", button = ""
    var isEmpty: Bool { [title, intro, body, highlight, button].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    var isComplete: Bool { ![title, body].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
}
/// Kept on the phone until it is sent, so a call in between does not lose the text.
struct AnnouncementDraft: Codable, Equatable {
    var id = UUID().uuidString.lowercased()
    var category = "news", main = "en", url = "", image = ""
    var texts: [String: AnnouncementText] = [:]

    private static let key = "announcementDraft"
    static func load() -> AnnouncementDraft { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(AnnouncementDraft.self, from: $0) } ?? AnnouncementDraft() }
    func store() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    /// What still has to be done before it can be sent, or nil.
    var problem: String? {
        if texts[main]?.isComplete != true { return "Write a title and a message in \(CustomerLanguage.name(main))." }
        for (code, t) in texts.sorted(by: { $0.key < $1.key }) where !t.isEmpty && !t.isComplete { return "\(CustomerLanguage.name(code)): title and message belong together. Complete or empty both." }
        for link in [url, image] where !link.isEmpty && (!link.hasPrefix("https://") || URL(string: link) == nil || link.contains(" ")) { return "Links have to start with https://" }
        if url.isEmpty && texts.values.contains(where: { !$0.button.trimmingCharacters(in: .whitespaces).isEmpty }) { return "The button needs a link." }
        return nil
    }
    var json: [String: Any] {
        ["category": category, "main": main, "url": url, "image": image, "texts": texts.filter { $0.value.isComplete }.mapValues { ["title": $0.title, "intro": $0.intro, "body": $0.body, "highlight": $0.highlight, "button": $0.button] }]
    }
}
struct SentAnnouncement: Decodable, Identifiable, Equatable {
    struct Failure: Decodable, Equatable { let name: String; let error: String? }
    let id: String, title: String; let createdAt: Date; let sent: Int, waiting: Int; let failed: [Failure]
}

enum CustomerLanguage {
    /// Languages the email templates exist in, the same as on the server.
    static let all = ["en", "sq", "de", "fr", "es", "it", "tr", "pt", "ar", "ru", "zh"]
    static func name(_ code: String) -> String { Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code }
}
struct CustomerLanguagePicker: View {
    @Binding var language: String
    var body: some View { Picker("Language", selection: $language) { ForEach(CustomerLanguage.all, id: \.self) { Text(CustomerLanguage.name($0)).tag($0) } }.labelsHidden().tint(SV.accent).frame(maxWidth: .infinity, alignment: .leading) }
}

func mailProblem(_ reason: String) -> String {
    switch reason {
    case "not_set_up": return "No email sender is set up yet. Open Account → Email sender."
    case "login": return "The mail server refused the user name or password. Some providers need an app password."
    case "connection": return "The mail server cannot be reached. Check the server name, port and encryption. Ports 25 and 587 are blocked."
    case "sender": return "The mail server does not allow this sender address. It has to belong to the domain of the SMTP user."
    case "account": return "The mail provider does not send for this account yet. Test accounts only reach a few recipients: get the account approved or choose a plan there."
    case "recipient": return "The mail server refused the recipient. On a trial account it often only sends to your own sign-up address."
    case "interrupted": return "Interrupted, it may have arrived."
    default: return "The mail server refused the email. Check that the sender address belongs to the account."
    }
}
func mailProblem(_ error: Error) -> String { if case BackendError.http(502, let reason) = error { return mailProblem(reason) }; return goMessage(error) }

extension BackendAPI {
    private func mailAction(_ body: [String: Any]) async throws -> Data { try await raw("POST", "/functions/v1/platform-admin", body: try JSONSerialization.data(withJSONObject: body)) }
    func adminSetMailOptions(_ owner: String, language: String, announcements: Bool) async throws { _ = try await rpc("admin_set_mail_options", ["p_owner": owner, "p_language": language, "p_announcements": announcements]) }
    func adminEmailPasswordLink(_ owner: String) async throws { _ = try await mailAction(["action": "email_password_link", "ownerId": owner]) }
    func adminMail() async throws -> MailServer { try Self.goDecoder.decode(MailServer.self, from: await rpc("admin_mail")) }
    func adminSaveMail(_ m: MailServer, password: String) async throws {
        let p: [String: Any] = ["host": m.host.trimmingCharacters(in: .whitespaces), "port": m.port, "security": m.security ?? "tls", "username": m.username.trimmingCharacters(in: .whitespaces), "from_email": m.fromEmail.trimmingCharacters(in: .whitespaces), "from_name": m.fromName, "password": password]
        _ = try await rpc("admin_save_mail", ["p": p])
    }
    /// Sends the invitation design to the Super Admin's own address and returns that address.
    func adminTestMail() async throws -> String { struct R: Decodable { let to: String }; return try JSONDecoder().decode(R.self, from: await mailAction(["action": "test_email"])).to }
    func adminAudience() async throws -> [String: Int] { try JSONDecoder().decode([String: Int].self, from: await rpc("admin_announcement_audience")) }
    func adminAnnouncements() async throws -> [SentAnnouncement] { try Self.goDecoder.decode([SentAnnouncement].self, from: await rpc("admin_announcements")) }
    func adminPreview(_ d: AnnouncementDraft, language: String) async throws -> String { struct R: Decodable { let html: String }; return try JSONDecoder().decode(R.self, from: await mailAction(["action": "preview_announcement", "content": d.json, "language": language])).html }
    func adminTestAnnouncement(_ d: AnnouncementDraft, language: String) async throws -> String { struct R: Decodable { let to: String }; return try JSONDecoder().decode(R.self, from: await mailAction(["action": "test_announcement", "content": d.json, "language": language])).to }
    func adminCreateAnnouncement(_ d: AnnouncementDraft) async throws { _ = try await rpc("admin_create_announcement", ["p_id": d.id, "p_content": d.json]) }
    func adminRetryAnnouncement(_ id: String) async throws { _ = try await rpc("admin_retry_announcement", ["p_id": id]) }
    /// The server sends a few per call. `left` is told after each one. Safe to call again at any time: nobody gets it twice.
    func adminSendAnnouncement(_ id: String, left tell: (Int) -> Void) async throws {
        struct R: Decodable { let left: Int }
        var before = Int.max
        while true {
            let left = try JSONDecoder().decode(R.self, from: await mailAction(["action": "send_announcement", "id": id])).left
            tell(left)
            if left == 0 || left >= before { return }        // the rest is being sent by another phone, or was interrupted
            before = left
        }
    }
}

// MARK: - Email sender

struct AdminMailView: View {
    let api: BackendAPI
    @State private var server: MailServer?
    @State private var saved: MailServer?
    @State private var password = ""
    @State private var port = ""
    @State private var message: String?
    @State private var good = false
    @State private var busy = false

    private var needsPassword: Bool { guard let s = server, let o = saved else { return true }; return !o.hasPassword || s.host != o.host || s.username != o.username }
    private var complete: Bool { guard let s = server else { return false }; return (1...65535).contains(Int(port) ?? 0) && s.host.contains(".") && !s.username.isEmpty && s.fromEmail.contains("@") && !s.fromName.isEmpty && (!needsPassword || !password.isEmpty) }

    var body: some View {
        SVForm {
            if server != nil {
                Section {
                    line("Server", \.host, "smtp.example.com").keyboardType(.URL)
                    LabeledContent("Port") { TextField("465", text: $port).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    Picker("Encryption", selection: Binding(get: { server?.security ?? "tls" }, set: { server?.security = $0 })) { Text("SSL/TLS").tag("tls"); Text("STARTTLS").tag("starttls") }
                } header: { Text("Mail server") } footer: {
                    if port == "25" || port == "587" { Text("Supabase, where our server runs, blocks ports 25 and 587. Ask your provider for another one, usually 465 or 2525.").foregroundStyle(SV.warn) }
                    else { Text("Usually 465 with SSL/TLS, or 2525 with STARTTLS. Your email provider lists it under SMTP.") }
                }
                Section {
                    line("User name", \.username, "name@example.com").keyboardType(.emailAddress)
                    SecureField(needsPassword ? "Password" : "Password (unchanged)", text: $password).textContentType(.oneTimeCode)      // not offered to the keychain
                } header: { Text("Sign-in") } footer: { Text("Some providers need an app password instead of the normal one. The password is stored encrypted and never shown again.") }
                Section {
                    line("Name", \.fromName, "Gastro Smart", plain: true)
                    line("Address", \.fromEmail, "name@example.com").keyboardType(.emailAddress)
                } header: { Text("Sender the customer sees") }
                if let message { Text(message).font(.footnote).foregroundStyle(good ? SV.ok : SV.warn) }
                Button(busy ? "Please wait…" : "Save and send me a test") { save() }.disabled(busy || !complete)
            } else if let message { Text(message).foregroundStyle(SV.warn); Button("Retry") { Task { await load() } } } else { ProgressView() }
        }
        .navigationTitle("Email sender").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: port) { old, p in if !old.isEmpty, let n = Int(p), n != server?.port { server?.security = n == 465 || n == 2465 ? "tls" : "starttls" } }     // the usual one, can be changed
    }
    private func field<V>(_ path: WritableKeyPath<MailServer, V>) -> Binding<V> where V: Equatable { Binding(get: { (server ?? empty)[keyPath: path] }, set: { server?[keyPath: path] = $0 }) }
    private var empty: MailServer { MailServer(host: "", port: 465, username: "", fromEmail: "", fromName: "", hasPassword: false) }
    private func line(_ title: String, _ path: WritableKeyPath<MailServer, String>, _ example: String, plain: Bool = false) -> some View {
        LabeledContent(title) { TextField(example, text: field(path)).multilineTextAlignment(.trailing).textInputAutocapitalization(plain ? .words : .never).autocorrectionDisabled() }
    }
    private func load() async { do { let m = try await api.adminMail(); server = m; saved = m; port = String(m.port); message = nil } catch { if !Task.isCancelled { good = false; message = goMessage(error) } } }
    private func save() {
        guard let number = Int(port) else { return }
        server?.port = number
        guard let s = server else { return }
        Task {
            busy = true; message = nil; defer { busy = false }
            do { try await api.adminSaveMail(s, password: password); password = ""; let m = try await api.adminMail(); server = m; saved = m }
            catch BackendError.http(400, let why) { good = false; message = "Not saved: \(why)."; return } catch { good = false; message = goMessage(error); return }
            do { let to = try await api.adminTestMail(); good = true; message = "Saved. A test is on its way to \(to). Look in the spam folder too." } catch { good = false; message = "Saved, but the test failed. " + mailProblem(error) }
        }
    }
}

// MARK: - Announcements

struct AdminAnnouncementsView: View {
    let api: BackendAPI
    @State private var list: [SentAnnouncement] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var writing = false
    @State private var sending: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Button { writing = true } label: { Label("Write an announcement", systemImage: "square.and.pencil") }.buttonStyle(SVPrimaryButtonStyle())
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                ForEach(list) { card($0) }
                if loaded && list.isEmpty { GoEmpty(icon: "megaphone", title: "Nothing sent yet", text: "An announcement goes by email to every customer, in their language.") }
                if !loaded && error == nil { ProgressView().tint(SV.accent).frame(maxWidth: .infinity).padding(40) }
            }.padding(16)
        }
        .refreshable { await load() }
        .svBackdrop().navigationTitle("Announcements").navigationBarTitleDisplayMode(.inline).toolbarBackground(SV.bg, for: .navigationBar)
        .task { await load() }
        .fullScreenCover(isPresented: $writing) { AnnouncementEditor(api: api) { writing = false; Task { await load() } } }
    }
    private func card(_ a: SentAnnouncement) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) { Text(a.title).font(.headline).foregroundStyle(.white); Spacer(); Text(GoFormat.ago(a.createdAt)).font(.caption).foregroundStyle(SV.textSecondary) }
            HStack(spacing: 7) { GoPill(text: "\(a.sent) sent", color: SV.ok); if a.waiting > 0 { GoPill(text: "\(a.waiting) waiting", color: SV.warn) }; if !a.failed.isEmpty { GoPill(text: "\(a.failed.count) failed", color: SV.danger) } }
            ForEach(Array(a.failed.enumerated()), id: \.offset) { _, f in Text("\(f.name): \(mailProblem(f.error ?? ""))").font(.caption).foregroundStyle(SV.textSecondary) }
            if a.waiting > 0 { Button(sending == a.id ? "Sending…" : "Continue sending") { go(a, retry: false) }.buttonStyle(SVSecondaryButtonStyle()).disabled(sending != nil) }
            else if !a.failed.isEmpty { Button(sending == a.id ? "Sending…" : "Try the failed ones again") { go(a, retry: true) }.buttonStyle(SVSecondaryButtonStyle()).disabled(sending != nil) }
        }.svCard()
    }
    private func go(_ a: SentAnnouncement, retry: Bool) {
        Task {
            sending = a.id
            do { if retry { try await api.adminRetryAnnouncement(a.id) }; try await api.adminSendAnnouncement(a.id) { _ in }; await load() } catch { await load(); self.error = mailProblem(error) }
            sending = nil
        }
    }
    private func load() async { do { list = try await api.adminAnnouncements(); loaded = true; error = nil } catch { if !Task.isCancelled { self.error = goMessage(error) } } }
}

struct AnnouncementEditor: View {
    let api: BackendAPI
    let onClose: () -> Void
    @State private var draft: AnnouncementDraft
    @State private var language: String
    @State private var audience: [String: Int]?
    @State private var preview: Page?
    @State private var confirm = false
    @State private var busy = false
    @State private var left: Int?
    @State private var message: String?
    @State private var done = false
    private struct Page: Identifiable { let id = UUID(); let html: String }

    init(api: BackendAPI, draft: AnnouncementDraft = .load(), onClose: @escaping () -> Void) { self.api = api; self.onClose = onClose; _draft = State(initialValue: draft); _language = State(initialValue: draft.main) }

    private var total: Int { (audience ?? [:]).values.reduce(0, +) }
    /// The main language first, then the languages customers really have, and whatever is already written.
    private var languages: [String] { [draft.main] + CustomerLanguage.all.filter { $0 != draft.main && ((audience?[$0] ?? 0) > 0 || draft.texts[$0]?.isEmpty == false) } }
    private func text(_ path: WritableKeyPath<AnnouncementText, String>) -> Binding<String> { Binding(get: { (draft.texts[language] ?? AnnouncementText())[keyPath: path] }, set: { v in var t = draft.texts[language] ?? AnnouncementText(); t[keyPath: path] = v; draft.texts[language] = t }) }

    var body: some View {
        NavigationStack {
            SVForm {
                Section {
                    Picker("Type", selection: $draft.category) { Text("News").tag("news"); Text("New feature").tag("feature"); Text("Maintenance").tag("maintenance"); Text("Important").tag("important"); Text("Offer").tag("offer") }
                    Picker("Main language", selection: $draft.main) { ForEach(CustomerLanguage.all, id: \.self) { Text(CustomerLanguage.name($0)).tag($0) } }
                } footer: { Text("Your text is not translated automatically. Customers whose language you leave empty get the main language.") }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(languages, id: \.self) { chip($0) } }
                    }
                    TextField("Title", text: text(\.title), axis: .vertical).font(.headline)
                    TextField("Introduction (optional)", text: text(\.intro), axis: .vertical).lineLimit(1...4)
                    TextField("Message", text: text(\.body), axis: .vertical).lineLimit(5...20)
                    TextField("Highlighted box (optional)", text: text(\.highlight), axis: .vertical).lineLimit(1...4)
                    TextField("Button text (optional)", text: text(\.button))
                } header: { Text("Text in \(CustomerLanguage.name(language))") }
                Section {
                    TextField("Button link, https://…", text: $draft.url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Picture link, https://…", text: $draft.image).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("Optional, for all languages") }
                Section {
                    Button("Preview in \(CustomerLanguage.name(language))") { act { preview = Page(html: try await api.adminPreview(draft, language: language)) } }
                    Button("Send a test to me") { act { message = "Test sent to \(try await api.adminTestAnnouncement(draft, language: language))." } }
                }.disabled(busy || done || draft.problem != nil)
                Section {
                    if let p = draft.problem { Text(p).font(.footnote).foregroundStyle(SV.textSecondary) }
                    if let message { Text(message).font(.footnote).foregroundStyle(done ? SV.ok : SV.warn) }
                    if let left, busy { HStack(spacing: 10) { ProgressView(); Text("Sending, \(left) left. Keep the app open.").font(.footnote) } }
                    Button(done ? "Done" : (audience == nil ? "Send to all tenants" : "Send to all tenants (\(total))")) { if done { onClose() } else { confirm = true } }.fontWeight(.semibold).disabled(busy || (!done && (draft.problem != nil || total == 0)))
                } footer: { Text(total == 0 && audience != nil ? "There is no customer yet who accepted the invitation." : "Goes to every customer who accepted the invitation and has announcements switched on.") }
            }
            .navigationTitle("New announcement").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: onClose).disabled(busy) } }
        }
        .preferredColorScheme(.dark).interactiveDismissDisabled()
        .onChange(of: draft) { _, d in if !done { d.store() } }
        .onChange(of: draft.main) { _, m in language = m }
        .task { do { audience = try await api.adminAudience() } catch { message = goMessage(error) } }
        .sheet(item: $preview) { p in NavigationStack { MailPreview(html: p.html).ignoresSafeArea(edges: .bottom).navigationTitle("Preview").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = nil } } } } }
        .confirmationDialog("Send this email to \(total) customer\(total == 1 ? "" : "s")?", isPresented: $confirm, titleVisibility: .visible) { Button("Send now") { send() } } message: { Text("It cannot be taken back.") }
    }
    private func chip(_ code: String) -> some View {
        Button { language = code } label: {
            HStack(spacing: 5) { if draft.texts[code]?.isComplete == true { Image(systemName: "checkmark.circle.fill") }; Text(CustomerLanguage.name(code) + (audience?[code].map { " · \($0)" } ?? "")) }.font(.footnote.weight(.semibold)).foregroundStyle(language == code ? SV.onAccent : .white)
                .padding(.horizontal, 12).padding(.vertical, 7).background(language == code ? SV.accent : SV.raised, in: Capsule())
        }.buttonStyle(.plain)
    }
    private func act(_ work: @escaping () async throws -> Void) { Task { busy = true; message = nil; do { try await work() } catch { message = mailProblem(error) }; busy = false } }
    private func send() {
        Task {
            busy = true; message = nil; left = total
            do {
                try await api.adminCreateAnnouncement(draft)
                var rest = 0
                try await api.adminSendAnnouncement(draft.id) { left = $0; rest = $0 }
                done = true; AnnouncementDraft.clear()
                message = rest == 0 ? "Finished. The list shows who got it." : "\(rest) are still waiting. Continue from the list in a few minutes."
            } catch { message = mailProblem(error) + " Nothing is lost, press Send again." }
            busy = false; left = nil
        }
    }
}

private struct MailPreview: UIViewRepresentable {
    let html: String
    func makeUIView(context: Context) -> WKWebView { let c = WKWebViewConfiguration(); c.defaultWebpagePreferences.allowsContentJavaScript = false; let v = WKWebView(frame: .zero, configuration: c); v.loadHTMLString(html, baseURL: nil); return v }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
