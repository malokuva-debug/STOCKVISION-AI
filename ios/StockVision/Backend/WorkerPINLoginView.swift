import SwiftUI

/// Sign-in for a worker who joined on this phone before.
struct WorkerPINLoginView: View {
    @ObservedObject var store: WorkerSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var venueId = WorkerVenues.all.first?.id ?? ""
    @State private var pin = ""
    @State private var working = false
    @State private var error: String?

    static var installationID: String {
        let key = "stockvision-worker-device-id"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let value = UUID().uuidString.lowercased()
        UserDefaults.standard.set(value, forKey: key)
        return value
    }
    static func message(_ error: Error) -> String {
        guard case BackendError.http(let code, _) = error else { return goMessage(error) }
        switch code {
        case 400, 401: return tr("Wrong PIN.")
        case 403: return tr("Employee sign-in is switched off for this venue. Ask the owner.")
        case 429: return tr("Too many wrong attempts. Try again later.")
        case 503, 404: return tr("Worker sign-in is not switched on yet. The owner has to finish the server setup.")
        default: return goMessage(error)
        }
    }

    var body: some View {
        NavigationStack {
            SVForm {
                Section {
                    Picker(tr("Venue"), selection: $venueId) { ForEach(WorkerVenues.all) { Text($0.name).tag($0.id) } }
                    SecureField(tr("Your PIN (4 to 8 digits)"), text: $pin).keyboardType(.numberPad)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
                Button { Task { await signIn() } } label: { HStack { Spacer(); if working { ProgressView() }; Text(tr("Sign in")).fontWeight(.semibold); Spacer() } }
                    .disabled(working || venueId.isEmpty || !(4...8).contains(pin.count) || !pin.allSatisfy(\.isNumber))
            }
            .navigationTitle(tr("Employee sign-in")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } } }
        }
        .presentationDetents([.medium]).preferredColorScheme(.dark)
    }

    private func signIn() async {
        working = true; error = nil
        defer { working = false }
        do { try await store.signIn(locationId: venueId, pin: pin, deviceId: Self.installationID) } catch { pin = ""; self.error = Self.message(error) }
    }
}
