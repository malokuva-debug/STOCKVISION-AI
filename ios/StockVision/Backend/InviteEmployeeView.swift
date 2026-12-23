import SwiftUI
import UIKit

/// One invitation is for one person: name, email, code. The code is held only in this view and works only with that email.
struct InviteEmployeeView: View {
    let api: BackendAPI
    let venues: [LocationInfo]
    @State var name: String
    @State var email: String
    @State var chosen: Set<String>
    @State var permissions: Set<String>
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var days = 7
    @State private var code: String?
    @State private var working = false
    @State private var copied = false
    @State private var error: String?

    private var who: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var address: String { email.trimmingCharacters(in: .whitespaces).lowercased() }
    private var ready: Bool { !working && !who.isEmpty && who.count <= 80 && address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil && !chosen.isEmpty && !permissions.isEmpty }
    private var message: String { "Gastro Smart\n\n\(tr("Open the app, press “I have a code” and enter:"))\n\n\(tr("Email")): \(address)\n\(tr("Code")): \(code ?? "")" }

    var body: some View {
        NavigationStack {
            Group { if let code { done(code) } else { form } }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(code == nil ? tr("Cancel") : tr("Done")) { dismiss() } } }
        }.modalRoot()
    }

    private var form: some View {
        SVForm {
            Section {
                TextField(tr("Name"), text: $name).textInputAutocapitalization(.words)
                TextField(tr("Email"), text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            } footer: { Text(tr("Only this email can use the code.")) }
            Section(tr("Venue access")) {
                ForEach(venues) { v in Toggle(v.name, isOn: Binding(get: { chosen.contains(v.id) }, set: { on in if on { chosen.insert(v.id) } else { chosen.remove(v.id) } })) }
            }
            Section(tr("Worker permissions")) { PermissionToggles(selection: $permissions) }
            Section { Picker(tr("Code expires after"), selection: $days) { ForEach([1, 3, 7, 14, 30], id: \.self) { Text($0 == 1 ? tr("1 day") : tr("%d days", $0)).tag($0) } } }
            if let error { Text(error).font(.footnote).foregroundStyle(SV.warn) }
            Button { Task { await create() } } label: { HStack { Spacer(); if working { ProgressView() }; Text(tr("Create code")).fontWeight(.semibold); Spacer() } }.disabled(!ready)
        }
        .navigationTitle(tr("Invite employee")).navigationBarTitleDisplayMode(.inline)
    }

    private func done(_ code: String) -> some View {
        SVForm {
            Section {
                LabeledContent(tr("Name"), value: who)
                LabeledContent(tr("Email"), value: address)
                Text(code).font(.system(size: 34, weight: .bold, design: .monospaced)).foregroundStyle(.white).textSelection(.enabled).minimumScaleFactor(0.6).lineLimit(1).frame(maxWidth: .infinity).padding(.vertical, 12)
            } footer: { Text(tr("The code is shown only once. It works once, only with this email.")) }
            Section {
                ShareLink(item: message) { Label(tr("Send to the employee"), systemImage: "square.and.arrow.up").fontWeight(.semibold) }
                Button { UIPasteboard.general.string = code; copied = true } label: { Label(copied ? tr("Copied") : tr("Copy code"), systemImage: copied ? "checkmark" : "doc.on.doc") }
            }
        }
        .navigationTitle(tr("Invitation for %@", who)).navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled()
    }

    private func create() async {
        working = true; error = nil
        defer { working = false }
        struct Reply: Decodable { let code: String }
        let expiry = ISO8601DateFormatter().string(from: Date().addingTimeInterval(Double(days) * 86_400))
        do {
            let body: [String: Any] = ["name": who, "email": address, "locationIds": Array(chosen), "permissions": Array(permissions), "expiresAt": expiry]
            code = try JSONDecoder().decode(Reply.self, from: await api.raw("POST", "/functions/v1/join-code-create", body: try JSONSerialization.data(withJSONObject: body))).code
            onDone()
        } catch { self.error = goMessage(error) }
    }
}
