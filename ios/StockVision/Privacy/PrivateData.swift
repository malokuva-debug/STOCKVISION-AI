import Foundation
import SwiftUI

/// The owner's key for employee names, notes and labels. The open key only exists in the keychain of this iPhone.
@MainActor
final class PrivateData: ObservableObject {
    static let shared = PrivateData()
    /// off: the server does not know this yet, none: no key yet
    enum State { case off, none, locked, open }
    @Published private(set) var state = State.off
    @Published var newCode: Code?                     // still has to be shown, once
    struct Code: Identifiable { let text: String; var id: String { text } }
    /// Of the sign-in a moment ago. Forgotten as soon as it was used.
    var password: String?
    private var keys: PrivateText.Keys?
    private var running = false
    private let account = "private-data-key"

    private struct Server: Decodable { struct Locked: Decodable { let publicKey: String, byPassword: String, byRecovery: String }; let keys: Locked?; let readable: Int }
    private struct Readable: Decodable { let kind: String, id: String, text: String }

    private init() { keys = KeychainStore.load(account: account).flatMap { try? JSONDecoder().decode(PrivateText.Keys.self, from: $0) } }

    func forget() { keys = nil; password = nil; newCode = nil; state = .off; KeychainStore.delete(account: account) }
    private func open(_ k: PrivateText.Keys) { keys = k; state = .open; if let d = try? JSONEncoder().encode(k) { KeychainStore.save(d, account: account) } }

    /// After signing in, after a new password, and when the app is opened again.
    func ready(_ api: BackendAPI) async throws {
        guard !running else { return }
        running = true; defer { running = false }
        repeat { try await check(api) } while password != nil && state != .off
    }
    private func server(_ api: BackendAPI) async throws -> Server { try BackendAPI.goDecoder.decode(Server.self, from: await api.rpc("my_keys")) }
    private func check(_ api: BackendAPI) async throws {
        let given = password; password = nil
        let s = try await server(api)
        guard let k = s.keys else {
            keys = nil; KeychainStore.delete(account: account); state = .none
            if let given { try await create(api, password: given) }
            return
        }
        if let mine = keys, mine.pub == k.publicKey {
            state = .open
            if let given, await Self.unlock(k.byPassword, given) == nil {          // the password was changed
                _ = try await api.rpc("save_my_keys", ["p_public": mine.pub, "p_by_password": try await Self.lock(mine.secret, given)])
            }
        } else {
            guard let given, let secret = await Self.unlock(k.byPassword, given) else { state = .locked; return }
            open(PrivateText.Keys(pub: k.publicKey, secret: secret))
        }
        if s.readable > 0 { try await sealOld(api) }
    }
    func create(_ api: BackendAPI, password: String, replace: Bool = false) async throws {
        let k = PrivateText.newKeys(), code = PrivateText.newCode()
        _ = try await api.rpc("save_my_keys", ["p_public": k.pub, "p_by_password": try await Self.lock(k.secret, password), "p_by_recovery": try await Self.lock(k.secret, PrivateText.plainCode(code)), "p_replace": replace])
        open(k); newCode = Code(text: code)
        try await sealOld(api)
    }
    /// With the recovery code, after a forgotten password. False when the code is wrong.
    func recover(_ api: BackendAPI, code: String, password: String) async throws -> Bool {
        guard let k = try await server(api).keys, let secret = await Self.unlock(k.byRecovery, PrivateText.plainCode(code)) else { return false }
        _ = try await api.rpc("save_my_keys", ["p_public": k.publicKey, "p_by_password": try await Self.lock(secret, password)])
        open(PrivateText.Keys(pub: k.publicKey, secret: secret))
        return true
    }
    func makeNewCode(_ api: BackendAPI) async throws {
        guard let mine = keys, let k = try await server(api).keys else { return }
        let code = PrivateText.newCode()
        _ = try await api.rpc("save_my_keys", ["p_public": mine.pub, "p_by_password": k.byPassword, "p_by_recovery": try await Self.lock(mine.secret, PrivateText.plainCode(code))])
        newCode = Code(text: code)
    }
    /// What was written before there was a key.
    private func sealOld(_ api: BackendAPI) async throws {
        guard let pub = keys?.pub else { return }
        for _ in 0..<20 {
            let list = try JSONDecoder().decode([Readable].self, from: await api.rpc("my_readable_texts"))
            if list.isEmpty { return }
            let sealed: [[String: Any]] = try list.map { ["kind": $0.kind, "id": $0.id, "text": try PrivateText.seal($0.text, to: pub)] }
            _ = try await api.rpc("seal_my_texts", ["p": sealed])
        }
    }
    func rename(_ api: BackendAPI, employee id: String, to name: String) async throws {
        guard let pub = keys?.pub else { return }
        let row: [String: Any] = ["kind": "employee", "id": id, "text": try PrivateText.seal(name, to: pub)]
        _ = try await api.rpc("seal_my_texts", ["p": [row]])
    }
    /// The text, or nil when this iPhone cannot read it.
    func read(_ text: String) -> String? {
        guard PrivateText.isSealed(text) else { return text }
        return keys.flatMap { try? PrivateText.unseal(text, with: $0) }
    }

    // 600 000 rounds take a moment: not on the main thread
    private static func lock(_ secret: String, _ password: String) async throws -> String { try await Task.detached { try PrivateText.lock(secret, password: password) }.value }
    private static func unlock(_ locked: String, _ password: String) async -> String? { await Task.detached { PrivateText.unlock(locked, password: password) }.value }
}

extension BackendAPI {
    /// Encrypts something new for the owner. Employees can write this way, but not read it afterwards.
    func sealed(_ text: String) async throws -> String {
        do { if let pub = try JSONDecoder().decode(String?.self, from: await rpc("my_public_key")) { return try PrivateText.seal(text, to: pub) } }
        catch BackendError.http(404, _) { }          // server without migration 0025
        return text
    }
}

/// The only moment the recovery code can be seen.
struct RecoveryCodeView: View {
    let code: String
    @Environment(\.dismiss) private var dismiss
    @State private var saved = false
    @State private var copied = false
    private var note: String { "Gastro Smart\n\(AuthStore.shared.session?.email ?? "")\n\n\(tr("Recovery code")): \(code)\n\n\(tr("You need it when you forget your password. Nobody else has it, not even Gastro Smart."))" }
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Badge(icon: "lock.shield.fill", color: SV.ok).padding(.top, 18)
                Text(tr("Your recovery code")).font(.title2.bold()).foregroundStyle(.white)
                Text(tr("Employee names and notes are now encrypted. Only you can read them. You need this code when you forget your password. Nobody else has it, not even Gastro Smart.")).font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                Text(code).font(.title3.monospaced().bold()).foregroundStyle(.white).multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: .infinity).svCard(padding: 18)
                HStack(spacing: 10) {
                    Button { UIPasteboard.general.string = code; copied = true } label: { Label(copied ? tr("Copied") : tr("Copy code"), systemImage: copied ? "checkmark" : "doc.on.doc") }.buttonStyle(SVSecondaryButtonStyle())
                    ShareLink(item: note) { Label(tr("Save or share"), systemImage: "square.and.arrow.up") }.buttonStyle(SVSecondaryButtonStyle())
                }
                Toggle(tr("I have written it down or saved it."), isOn: $saved).foregroundStyle(.white).tint(SV.accent).svCard(padding: 14)
                Button(tr("Done")) { dismiss() }.buttonStyle(SVPrimaryButtonStyle()).disabled(!saved)
            }.padding(22)
        }.svBackdrop().interactiveDismissDisabled().preferredColorScheme(.dark)
    }
}

/// A round sign above a title.
struct Badge: View {
    let icon: String
    let color: Color
    var body: some View { Image(systemName: icon).font(.system(size: 30, weight: .semibold)).foregroundStyle(color).frame(width: 78, height: 78).background(color.opacity(0.15), in: Circle()) }
}

struct PrivateDataScreen: View {
    let api: BackendAPI
    @ObservedObject private var data = PrivateData.shared
    @State private var code = ""
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false
    @State private var askNewCode = false
    @State private var askStartAgain = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 12) {
                    Badge(icon: data.state == .open ? "lock.shield.fill" : "lock.fill", color: data.state == .open ? SV.ok : SV.warn)
                    Text(data.state == .open ? tr("Only you can read it") : (data.state == .locked ? tr("Locked on this device") : tr("Not encrypted yet"))).font(.title3.bold()).foregroundStyle(.white)
                    Text(tr("Names of employees, internal notes and labels of join codes are encrypted with your own key. Gastro Smart stores them, but cannot open them.")).font(.subheadline).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).svCard(padding: 20)
                switch data.state {
                case .open:
                    SettingsGroup(title: tr("Recovery code"), footer: tr("It opens your private data when you forget your password. A new code replaces the old one.")) {
                        Button { askNewCode = true } label: { SettingsRow(icon: "key.fill", color: .orange, title: tr("Make a new recovery code"), chevron: false) }.buttonStyle(.plain).disabled(busy)
                    }
                case .locked:
                    VStack(alignment: .leading, spacing: 12) {
                        Text(tr("Open with the recovery code")).font(.headline).foregroundStyle(.white)
                        Text(tr("Your password was reset, so it no longer opens the encrypted names and notes.")).font(.footnote).foregroundStyle(SV.textSecondary)
                        TextField("XXXX-XXXX-XXXX-XXXX-XXXX-XXXX", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced()).entry()
                        SecureField(tr("Your password"), text: $password).textContentType(.password).entry()
                        Button(tr("Open")) { run { if try await !data.recover(api, code: code, password: password) { error = tr("This recovery code is wrong.") } else { code = "" } } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy || code.isEmpty || password.isEmpty)
                    }.svCard()
                    Button(tr("I no longer have the code")) { if password.isEmpty { error = tr("Enter your password first.") } else { askStartAgain = true } }.font(.footnote.weight(.semibold)).tint(SV.accent)
                case .none:
                    VStack(alignment: .leading, spacing: 12) {
                        SecureField(tr("Your password"), text: $password).textContentType(.password).entry()
                        Button(tr("Encrypt now")) { run { data.password = password; try await data.ready(api) } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy || password.isEmpty)
                    }.svCard()
                case .off: Text(tr("The server needs the latest Gastro Smart database update.")).font(.footnote).foregroundStyle(SV.textSecondary)
                }
                if busy { ProgressView().tint(SV.accent).frame(maxWidth: .infinity) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
            }.padding(16)
        }
        .scrollDismissesKeyboard(.interactively).svBackdrop().navigationTitle(tr("Private data")).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(tr("Make a new recovery code?"), isPresented: $askNewCode, titleVisibility: .visible) { Button(tr("New code")) { run(checked: false) { try await data.makeNewCode(api) } } } message: { Text(tr("The old one stops working.")) }
        .confirmationDialog(tr("Start again without the code?"), isPresented: $askStartAgain, titleVisibility: .visible) { Button(tr("Start again"), role: .destructive) { run { try await data.create(api, password: password, replace: true) } } } message: { Text(tr("The old names and notes can never be read again, by nobody. You give your employees their names again. Everything else stays.")) }
    }
    /// Asks the server whether the password is right before anything is locked with it.
    private func run(checked: Bool = true, _ work: @escaping () async throws -> Void) {
        Task {
            busy = true; error = nil; defer { busy = false }
            do { if checked { try await api.auth.check(password: password) }; try await work(); if data.state == .open { password = "" } }
            catch BackendError.http(400, _) where checked { error = tr("Wrong password.") } catch { self.error = goMessage(error) }
        }
    }
}
private extension View {
    func entry() -> some View { padding(13).background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SV.stroke, lineWidth: 1)) }
}
