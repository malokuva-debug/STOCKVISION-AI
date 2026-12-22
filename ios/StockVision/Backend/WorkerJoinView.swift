import SwiftUI

/// Venues this phone joined as a worker, so the worker can sign in again with just a PIN.
enum WorkerVenues {
    struct Venue: Codable, Identifiable, Hashable { let id: String; let name: String }
    private static let key = "workerVenues"
    static var all: [Venue] { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Venue].self, from: $0) } ?? [] }
    static func add(_ new: [Venue]) {
        let ids = Set(new.map { $0.id })
        if let data = try? JSONEncoder().encode(all.filter { !ids.contains($0.id) } + new) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// The own name of an employee. The server only has it encrypted for the owner, so this phone remembers it.
enum WorkerNames {
    private static let key = "workerNames"
    static func name(_ employeeId: String) -> String? { (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[employeeId] }
    static func remember(_ name: String, for ids: [String]) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        for id in ids { all[id] = name }
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// Redeems an owner-issued invitation and signs the worker in. The PIN goes only over HTTPS to the trusted Edge Function.
struct WorkerJoinView: View {
    @ObservedObject var store: WorkerSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var name = ""
    @State private var pin = ""
    @State private var repeated = ""
    @State private var working = false
    @State private var error: String?

    private var ready: Bool {
        !working && !code.trimmingCharacters(in: .whitespaces).isEmpty && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (4...8).contains(pin.count) && pin.allSatisfy(\.isNumber) && pin == repeated
    }

    var body: some View {
        NavigationStack {
            SVForm {
                Section {
                    TextField(tr("Join code"), text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.body.monospaced())
                    TextField(tr("Your name"), text: $name).textContentType(.name)
                } footer: { Text(tr("The owner of the venue sends you this code.")) }
                Section {
                    SecureField(tr("Your PIN (4 to 8 digits)"), text: $pin).keyboardType(.numberPad)
                    SecureField(tr("Repeat the PIN"), text: $repeated).keyboardType(.numberPad)
                } footer: { Text(tr("You sign in with this PIN from now on.")) }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                Button { Task { await join() } } label: { HStack { Spacer(); if working { ProgressView() }; Text(tr("Join")).fontWeight(.semibold); Spacer() } }.disabled(!ready)
            }
            .navigationTitle(tr("Join a team")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    private func join() async {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey, let url = URL(string: base + "/functions/v1/join-code-redeem") else { error = goMessage(BackendError.notConfigured); return }
        working = true; error = nil
        defer { working = false }
        struct Reply: Decodable { let venues: [WorkerVenues.Venue]?; let employeeIds: [String]? }
        do {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "displayName": name.trimmingCharacters(in: .whitespacesAndNewlines), "pin": pin])
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200..<300: break
            case 401: error = tr("This code is wrong, expired or already used. Ask the owner for a new one."); return
            case 400: error = tr("This PIN is too easy to guess. Choose another one."); return
            case 409: error = tr("This PIN is already used at this venue. Choose another one."); return
            case 503, 404: error = tr("Worker sign-in is not switched on yet. The owner has to finish the server setup."); return
            default: throw BackendError.invalidResponse
            }
            let reply = try JSONDecoder().decode(Reply.self, from: data), venues = reply.venues ?? []
            WorkerNames.remember(name.trimmingCharacters(in: .whitespacesAndNewlines), for: reply.employeeIds ?? [])
            WorkerVenues.add(venues)
            guard let venue = venues.first else { throw BackendError.invalidResponse }
            try await store.signIn(locationId: venue.id, pin: pin, deviceId: WorkerPINLoginView.installationID)
        } catch { self.error = WorkerPINLoginView.message(error) }
    }
}
