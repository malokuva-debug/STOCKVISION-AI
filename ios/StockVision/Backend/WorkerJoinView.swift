import SwiftUI

/// What an employee needs to say who they are: email and PIN. Nothing about venues is kept on this phone.
enum WorkerAccess {
    struct Venue: Codable, Identifiable, Hashable { let id: String; let name: String }
    static func isPIN(_ s: String) -> Bool { (4...8).contains(s.count) && s.allSatisfy { ("0"..."9").contains($0) } }

    static func message(_ error: Error) -> String {
        guard case BackendError.http(let code, _) = error else { return goMessage(error) }
        switch code {
        case 400, 401: return tr("Wrong email or PIN.")
        case 403: return tr("Employee sign-in is switched off for this venue. Ask the owner.")
        case 429: return tr("Too many wrong attempts. Try again later.")
        case 503, 404: return tr("Worker sign-in is not switched on yet. The owner has to finish the server setup.")
        default: return goMessage(error)
        }
    }
    /// Earlier versions remembered venues and names here, visible to whoever held the phone next.
    static func forgetOldVersions() { for k in ["workerVenues", "workerNames", "stockvision-worker-device-id"] { UserDefaults.standard.removeObject(forKey: k) } }

    static func call(_ function: String, _ body: [String: Any]) async throws -> Data {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey, let url = URL(string: base + "/functions/v1/" + function) else { throw BackendError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw BackendError.http(http.statusCode, ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String ?? "") }
        return data
    }
    /// Without a PIN it only asks where this email is invited to with this code. With a PIN it joins.
    static func redeem(email: String, code: String, pin: String? = nil) async throws -> [Venue] {
        struct Reply: Decodable { let venues: [Venue] }
        var body: [String: Any] = ["email": email, "code": code]
        if let pin { body["pin"] = pin }
        return try JSONDecoder().decode(Reply.self, from: await call("join-code-redeem", body)).venues
    }
}

/// An invitation that fits: the venues it is for.
struct WorkerInvite: Hashable { let email: String; let code: String; let venues: [WorkerAccess.Venue] }

/// Second step after "I have a code": the employee sees where they are invited to and chooses a PIN.
struct WorkerJoinView: View {
    @ObservedObject var store: WorkerSessionStore
    let invite: WorkerInvite
    @State private var pin = ""
    @State private var repeated = ""
    @State private var working = false
    @State private var error: String?
    private var ready: Bool { !working && WorkerAccess.isPIN(pin) && pin == repeated }

    var body: some View {
        SVForm {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Label(invite.venues.map { $0.name }.joined(separator: ", "), systemImage: "building.2.fill").font(.headline).foregroundStyle(.white)
                    Text(invite.email).font(.footnote).foregroundStyle(SV.textSecondary)
                }.padding(.vertical, 4)
            }
            Section {
                SecureField(tr("Choose a PIN (4 to 8 digits)"), text: $pin).keyboardType(.numberPad)
                SecureField(tr("Repeat the PIN"), text: $repeated).keyboardType(.numberPad)
            } footer: { Text(tr("From now on you sign in with your email and this PIN.")) }
            if repeated.count >= pin.count, !repeated.isEmpty, pin != repeated { Text(tr("The PINs do not match. Start again.")).font(.footnote).foregroundStyle(SV.warn) }
            if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
            Button { Task { await join() } } label: { HStack { Spacer(); if working { ProgressView() }; Text(tr("Join")).fontWeight(.semibold); Spacer() } }.disabled(!ready)
        }
        .navigationTitle(tr("Welcome to the team")).navigationBarTitleDisplayMode(.inline)
    }

    private func join() async {
        working = true; error = nil
        defer { working = false }
        do { _ = try await WorkerAccess.redeem(email: invite.email, code: invite.code, pin: pin) }
        catch BackendError.http(400, _) { error = tr("This PIN is too easy to guess. Choose another one."); return }
        catch BackendError.http(401, _) { error = tr("This code does not fit this email, or it is no longer valid."); return }
        catch { self.error = WorkerAccess.message(error); return }
        do { _ = try await store.signIn(email: invite.email, pin: pin, venueId: invite.venues.first?.id) } catch { self.error = WorkerAccess.message(error) }
    }
}
