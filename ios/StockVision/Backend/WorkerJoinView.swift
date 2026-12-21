import SwiftUI

/// Redeems an owner-issued invitation. PIN is sent only over HTTPS to the trusted Edge Function.
struct WorkerJoinView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var displayName = ""
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var working = false
    @State private var result: String?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Invitation") {
                    TextField("JOIN CODE", text: $code)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Your name", text: $displayName).textContentType(.name)
                }
                Section("Create your venue PIN") {
                    SecureField("4–8 digit PIN", text: $pin).keyboardType(.numberPad)
                    SecureField("Confirm PIN", text: $confirmation).keyboardType(.numberPad)
                    Text("Your PIN is used for employee access. Do not reuse your account password.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let result { Text(result).foregroundStyle(.green) }
                if let error { Text(error).foregroundStyle(.red) }
                Button {
                    Task { await redeem() }
                } label: {
                    HStack { Spacer(); if working { ProgressView() }; Text("Join business").fontWeight(.semibold); Spacer() }
                }
                .disabled(working || code.trimmingCharacters(in: .whitespaces).isEmpty || displayName.trimmingCharacters(in: .whitespaces).isEmpty || pin != confirmation || !(4...8).contains(pin.count) || !pin.allSatisfy(\.isNumber))
            }
            .navigationTitle("Join a team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }

    private func redeem() async {
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              let url = URL(string: base + "/functions/v1/join-code-redeem") else {
            error = "Online joining is not configured in this build."; return
        }
        working = true; error = nil; result = nil
        defer { working = false }
        do {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(), "displayName": displayName.trimmingCharacters(in: .whitespacesAndNewlines), "pin": pin])
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
            let payload = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            guard (200..<300).contains(http.statusCode), payload["joined"] as? Bool == true else {
                throw BackendError.http(http.statusCode, payload["error"] as? String ?? "Invitation could not be redeemed.")
            }
            result = "Invitation accepted. Your owner can now assign your access and provide your employee sign-in details."
            pin = ""; confirmation = ""
        } catch { self.error = error.localizedDescription }
    }
}
