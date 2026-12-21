import SwiftUI

struct WorkerPINLoginView: View {
    let locationId: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = WorkerSessionStore()
    @State private var pin = ""
    @State private var working = false
    @State private var message: String?
    @State private var deviceId = WorkerPINLoginView.installationID

    private static var installationID: String {
        let key = "stockvision-worker-device-id"
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let value = UUID().uuidString.lowercased()
        UserDefaults.standard.set(value, forKey: key)
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Employee access") {
                    SecureField("Venue PIN", text: $pin).keyboardType(.numberPad)
                    Text("Your owner provides the PIN for this venue. Access is limited to the permissions assigned to your account.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message { Text(message).foregroundStyle(.red) }
                Button {
                    Task { await login() }
                } label: {
                    HStack { Spacer(); if working { ProgressView() }; Text("Sign in").fontWeight(.semibold); Spacer() }
                }
                .disabled(working || !(4...8).contains(pin.count) || !pin.allSatisfy(\.isNumber))
            }
            .navigationTitle("Employee sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    private func login() async {
        working = true; message = nil
        defer { working = false }
        do {
            try await store.signIn(locationId: locationId, pin: pin, deviceId: deviceId)
            // Session is securely stored; this screen intentionally does not claim the main app
            // has switched to worker mode until the app shell consumes WorkerSessionStore.
            message = "Signed in for \(store.session?.locationName ?? "this venue"). Close this screen to return."
            pin = ""
        } catch { message = error.localizedDescription }
    }
}
