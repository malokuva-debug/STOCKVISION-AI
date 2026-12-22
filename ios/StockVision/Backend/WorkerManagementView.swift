import SwiftUI
import UIKit

private struct ManagedWorker: Decodable, Identifiable {
    let employee_id: String
    let location_id: String
    var display_name: String
    let role: String
    let permissions: [String]?
    let active: Bool
    var id: String { employee_id + ":" + location_id }
    /// nil when it is encrypted and this iPhone has no key.
    @MainActor var name: String? { PrivateData.shared.read(display_name) }
}

private struct JoinInvitation: Decodable, Identifiable {
    let id: String
    let label: String
    let scope: String
    let location_ids: [String]
    let permissions: [String]
    let expires_at: String
    let max_uses: Int
    let uses: Int
    var displayExpiry: String { ISO8601DateFormatter().date(from: expires_at).map { GoFormat.dateTime($0) } ?? expires_at }
}

enum WorkerPermission {
    static let all = ["activities.view", "activities.acknowledge", "activities.resolve", "activities.note", "camera.view", "inventory.view"]
    static func label(_ id: String) -> String {
        switch id {
        case "activities.view": return tr("View activities")
        case "activities.acknowledge": return tr("Acknowledge activities")
        case "activities.resolve": return tr("Resolve activities")
        case "activities.note": return tr("Write internal notes")
        case "camera.view": return tr("View cameras")
        case "camera.use": return tr("Use the phone scanner")
        case "inventory.view": return tr("View inventory")
        default: return id
        }
    }
}

private struct PermissionToggles: View {
    @Binding var selection: Set<String>
    var body: some View {
        ForEach(WorkerPermission.all, id: \.self) { p in
            Toggle(WorkerPermission.label(p), isOn: Binding(get: { selection.contains(p) }, set: { on in if on { selection.insert(p) } else { selection.remove(p) } }))
        }
    }
}

/// Owner-facing invitation management. The one-time plaintext code is held only in view state.
struct WorkerManagementView: View {
    let workspace: Workspace
    @State private var venues: [LocationInfo] = []
    @State private var invitations: [JoinInvitation] = []
    @State private var workers: [ManagedWorker] = []
    @State private var selectedVenueIDs: Set<String> = []
    @State private var label = ""
    @State private var maxUses = 1
    @State private var expiryDays = 7
    @State private var permissions: Set<String> = ["activities.view"]
    @State private var oneTimeCode: String?
    @State private var error: String?
    @State private var loading = false
    @State private var notice: String?

    @State private var editing: ManagedWorker?
    @State private var editPermissions: Set<String> = []
    @State private var renaming: ManagedWorker?
    @State private var newName = ""
    @ObservedObject private var privateData = PrivateData.shared
    private var api: BackendAPI? { workspace.api }
    private var ownerID: String? { api?.auth.session?.userId }

    var body: some View {
        SVForm {
            if privateData.state == .locked, let api { Section { NavigationLink { PrivateDataScreen(api: api) } label: { Label { VStack(alignment: .leading, spacing: 2) { Text(tr("Names are locked")); Text(tr("Open them with your recovery code")).font(.caption).foregroundStyle(SV.textSecondary) } } icon: { Image(systemName: "lock.fill").foregroundStyle(SV.warn) } } } }
            Section(tr("New invitation")) {
                TextField(tr("Invitation label"), text: $label)
                Picker(tr("Maximum uses"), selection: $maxUses) { ForEach([1, 3, 5, 10, 25, 50, 100], id: \.self) { Text("\($0)").tag($0) } }
                Picker(tr("Expires after"), selection: $expiryDays) { ForEach([1, 3, 7, 14, 30, 60, 90], id: \.self) { Text(tr("%d days", $0)).tag($0) } }
            }
            Section(tr("Venue access")) {
                ForEach(venues) { venue in
                    Toggle(venue.name, isOn: Binding(get: { selectedVenueIDs.contains(venue.id) }, set: { on in if on { selectedVenueIDs.insert(venue.id) } else { selectedVenueIDs.remove(venue.id) } }))
                }
            }
            Section(tr("Worker permissions")) { PermissionToggles(selection: $permissions) }
            Section {
                Button { Task { await createInvitation() } } label: {
                    HStack { if loading { ProgressView() }; Text(tr("Create join code")).fontWeight(.semibold) }
                }.disabled(loading || selectedVenueIDs.isEmpty || permissions.isEmpty)
                if let code = oneTimeCode {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(tr("Copy this code now. It will not be shown again.")).font(.caption).foregroundStyle(SV.textSecondary)
                        Text(code).font(.title3.monospaced().bold()).textSelection(.enabled)
                    }.padding(.vertical, 5)
                    ShareLink(item: code) { Label(tr("Share code"), systemImage: "square.and.arrow.up") }
                    Button { UIPasteboard.general.string = code; notice = tr("Code copied") } label: { Label(tr("Copy code"), systemImage: "doc.on.doc") }
                }
            }
            Section(tr("Active invitations")) {
                if invitations.isEmpty { Text(tr("No active invitations.")).foregroundStyle(SV.textSecondary) }
                ForEach(invitations) { invite in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(PrivateData.shared.read(invite.label) ?? tr("Encrypted")).font(.headline)
                        Text(invite.location_ids.map(venueName).joined(separator: ", ")).font(.caption).foregroundStyle(SV.textSecondary)
                        Text("\(tr("%d of %d used", invite.uses, invite.max_uses)) · \(tr("Expires %@", invite.displayExpiry))").font(.caption).foregroundStyle(SV.textSecondary)
                    }
                    .swipeActions { Button(tr("Revoke"), role: .destructive) { Task { await revoke(invite) } } }
                    .contextMenu { Button(tr("Revoke"), role: .destructive) { Task { await revoke(invite) } } }
                    Button(tr("Revoke"), role: .destructive) { Task { await revoke(invite) } }.font(.footnote)
                }
            }
            Section(tr("Team members")) {
                if workers.isEmpty { Text(tr("No workers yet.")).foregroundStyle(SV.textSecondary) }
                ForEach(workers) { worker in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(worker.name ?? tr("Encrypted")).font(.headline); Spacer(); GoPill(text: worker.active ? tr("Active") : tr("Access removed"), color: worker.active ? SV.ok : SV.textSecondary) }
                        Text(venueName(worker.location_id)).font(.caption).foregroundStyle(SV.textSecondary)
                        Text((worker.permissions ?? []).map(WorkerPermission.label).joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary)
                    }.padding(.vertical, 2)
                    if privateData.state == .open { Button(tr("Change name")) { newName = worker.name ?? ""; renaming = worker }.font(.footnote) }
                    if worker.active { Button(tr("Change permissions")) { editPermissions = Set(worker.permissions ?? []); editing = worker }.font(.footnote) }
                    Button(worker.active ? tr("Remove access") : tr("Restore access"), role: worker.active ? .destructive : nil) { Task { await setWorker(worker, active: !worker.active) } }.font(.footnote)
                }
            }
        }
        .svScreen()
        .navigationTitle(tr("Workers and join codes")).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $editing) { worker in
            NavigationStack {
                SVForm { Section { PermissionToggles(selection: $editPermissions) } footer: { Text(tr("The worker signs in again after a change.")) } }
                    .svScreen().navigationTitle(worker.name ?? tr("Encrypted")).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { editing = nil } }
                        ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { Task { await savePermissions(worker) } } }
                    }
            }.preferredColorScheme(.dark)
        }
        .alert(tr("Change name"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { worker in
            TextField(tr("Name"), text: $newName)
            Button(tr("Save")) { Task { await rename(worker) } }
            Button(tr("Cancel"), role: .cancel) {}
        }
        .alert(tr("Workers and join codes"), isPresented: Binding(get: { error != nil || notice != nil }, set: { if !$0 { error = nil; notice = nil } })) {
            Button(tr("OK"), role: .cancel) { error = nil; notice = nil }
        } message: { Text(error ?? notice ?? "") }
    }

    private func venueName(_ id: String) -> String { venues.first { $0.id == id }?.name ?? "—" }

    @MainActor private func rename(_ worker: ManagedWorker) async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, !name.isEmpty else { return }
        do { try await privateData.rename(api, employee: worker.employee_id, to: String(name.prefix(80))); await load() } catch { self.error = goMessage(error) }
    }

    @MainActor private func savePermissions(_ worker: ManagedWorker) async {
        do {
            _ = try await api?.rpc("owner_update_worker_permissions", ["p_employee_id": worker.employee_id, "p_location_id": worker.location_id, "p_permissions": Array(editPermissions).sorted()])
            editing = nil; await load()
        } catch { editing = nil; self.error = goMessage(error) }
    }

    private func invoke(_ function: String, body: [String: Any]) async throws -> Data {
        guard let api, let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey else { throw BackendError.notConfigured }
        let token = try await api.auth.validAccessToken()
        var request = URLRequest(url: URL(string: "\(base)/functions/v1/\(function)")!)
        request.httpMethod = "POST"; request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: String])?["error"] ?? "Request failed."
            throw BackendError.http((response as? HTTPURLResponse)?.statusCode ?? 0, message)
        }
        return data
    }

    @MainActor private func load() async {
        guard let api, let ownerID else { return }
        loading = true; defer { loading = false }
        do {
            venues = try await api.listLocations(ownerId: ownerID)
            let data = try await api.send(method: "GET", path: "join_codes", query: [
                URLQueryItem(name: "select", value: "id,label,scope,location_ids,permissions,expires_at,max_uses,uses"),
                URLQueryItem(name: "owner_id", value: "eq.\(ownerID)"),
                URLQueryItem(name: "revoked_at", value: "is.null"),
                URLQueryItem(name: "expires_at", value: "gt.\(ISO8601DateFormatter().string(from: Date()))"),
                URLQueryItem(name: "order", value: "created_at.desc")
            ])
            invitations = try JSONDecoder().decode([JoinInvitation].self, from: data)
            let workerData = try await api.send(method: "POST", path: "rpc/owner_list_workers", body: Data("{}".utf8))
            workers = try JSONDecoder().decode([ManagedWorker].self, from: workerData)
            if selectedVenueIDs.isEmpty, let current = workspace.venueId { selectedVenueIDs.insert(current) }
        } catch { self.error = goMessage(error) }
    }

    @MainActor private func setWorker(_ worker: ManagedWorker, active: Bool) async {
        do {
            let data = try await api?.send(method: "POST", path: "rpc/owner_set_worker_active", body: try JSONSerialization.data(withJSONObject: ["p_employee_id": worker.employee_id, "p_active": active]))
            _ = data
                        await load()
        } catch { self.error = goMessage(error) }
    }

    @MainActor private func createInvitation() async {
        loading = true; defer { loading = false }
        do {
            let expiry = ISO8601DateFormatter().string(from: Calendar.current.date(byAdding: .day, value: expiryDays, to: Date())!)
            let data = try await invoke("join-code-create", body: ["label": label.isEmpty ? "Worker invitation" : label, "locationIds": Array(selectedVenueIDs), "permissions": Array(permissions), "expiresAt": expiry, "maxUses": maxUses])
            let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            oneTimeCode = result?["code"] as? String
            await load()
        } catch { self.error = goMessage(error) }
    }

    @MainActor private func revoke(_ invitation: JoinInvitation) async {
        do { _ = try await invoke("join-code-revoke", body: ["id": invitation.id]); notice = tr("Invitation revoked"); await load() }
        catch { self.error = goMessage(error) }
    }
}
