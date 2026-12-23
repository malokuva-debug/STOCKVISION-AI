import SwiftUI
import UIKit

private struct ManagedWorker: Decodable, Identifiable {
    let employee_id: String
    let location_id: String
    var display_name: String
    let role: String
    let permissions: [String]?
    let active: Bool
    var email: String?
    var id: String { employee_id + ":" + location_id }
    /// nil when it is encrypted and this iPhone has no key.
    @MainActor var name: String? { PrivateData.shared.read(display_name) }
    @MainActor var address: String? { email.flatMap { PrivateData.shared.read($0) } }
}

private struct JoinInvitation: Decodable, Identifiable {
    let id: String
    let label: String
    let email: String?
    let location_ids: [String]
    let permissions: [String]
    let expires_at: String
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

struct PermissionToggles: View {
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
    @State private var inviting: InviteTarget?
    private struct InviteTarget: Identifiable { let id = UUID(); let worker: ManagedWorker? }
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
            Section { Button { inviting = InviteTarget(worker: nil) } label: { Label(tr("Invite employee"), systemImage: "person.badge.plus").fontWeight(.semibold) }.disabled(venues.isEmpty) }
            Section(tr("Active invitations")) {
                if invitations.isEmpty { Text(tr("No active invitations.")).foregroundStyle(SV.textSecondary) }
                ForEach(invitations) { invite in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(PrivateData.shared.read(invite.label) ?? tr("Encrypted")).font(.headline)
                        Text(invite.location_ids.map(venueName).joined(separator: ", ")).font(.caption).foregroundStyle(SV.textSecondary)
                        if let email = invite.email { Text(PrivateData.shared.read(email) ?? tr("Encrypted")).font(.caption).foregroundStyle(SV.textSecondary) }
                        Text(tr("Expires %@", invite.displayExpiry)).font(.caption).foregroundStyle(SV.textSecondary)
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
                        if worker.email == nil { Text(tr("No email yet. Invite this person again, so they can sign in.")).font(.caption).foregroundStyle(SV.warn) } else { Text(worker.address ?? tr("Encrypted")).font(.caption).foregroundStyle(SV.textSecondary) }
                        Text(venueName(worker.location_id)).font(.caption).foregroundStyle(SV.textSecondary)
                        Text((worker.permissions ?? []).map(WorkerPermission.label).joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary)
                    }.padding(.vertical, 2)
                    if privateData.state == .open { Button(tr("Change name")) { newName = worker.name ?? ""; renaming = worker }.font(.footnote) }
                    if worker.active, worker.address != nil { Button(tr("New code")) { inviting = InviteTarget(worker: worker) }.font(.footnote) }
                    if worker.active { Button(tr("Change permissions")) { editPermissions = Set(worker.permissions ?? []); editing = worker }.font(.footnote) }
                    Button(worker.active ? tr("Remove access") : tr("Restore access"), role: worker.active ? .destructive : nil) { Task { await setWorker(worker, active: !worker.active) } }.font(.footnote)
                }
            }
        }
        .navigationTitle(tr("Employees")).navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $inviting) { target in
            if let api { InviteEmployeeView(api: api, venues: venues, name: target.worker?.name ?? "", email: target.worker?.address ?? "", chosen: Set([target.worker?.location_id ?? workspace.venueId].compactMap { $0 }), permissions: Set(target.worker?.permissions ?? ["activities.view"])) { Task { await load() } } }
        }
        .sheet(item: $editing) { worker in
            NavigationStack {
                SVForm { Section { PermissionToggles(selection: $editPermissions) } footer: { Text(tr("The worker signs in again after a change.")) } }
                    .navigationTitle(worker.name ?? tr("Encrypted")).navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { editing = nil } }
                        ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { Task { await savePermissions(worker) } } }
                    }
            }.modalRoot()
        }
        .alert(tr("Change name"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { worker in
            TextField(tr("Name"), text: $newName)
            Button(tr("Save")) { Task { await rename(worker) } }
            Button(tr("Cancel"), role: .cancel) {}
        }
        .alert(tr("Employees"), isPresented: Binding(get: { error != nil || notice != nil }, set: { if !$0 { error = nil; notice = nil } })) {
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

    @MainActor private func load() async {
        guard let api, let ownerID else { return }
        loading = true; defer { loading = false }
        do {
            venues = try await api.listLocations(ownerId: ownerID)
            let data = try await api.send(method: "GET", path: "join_codes", query: [
                URLQueryItem(name: "select", value: "id,label,email,location_ids,permissions,expires_at"),
                URLQueryItem(name: "owner_id", value: "eq.\(ownerID)"),
                URLQueryItem(name: "revoked_at", value: "is.null"),
                URLQueryItem(name: "uses", value: "eq.0"),
                URLQueryItem(name: "expires_at", value: "gt.\(ISO8601DateFormatter().string(from: Date()))"),
                URLQueryItem(name: "order", value: "created_at.desc")
            ])
            invitations = try JSONDecoder().decode([JoinInvitation].self, from: data)
            let workerData = try await api.send(method: "POST", path: "rpc/owner_list_workers", body: Data("{}".utf8))
            workers = try JSONDecoder().decode([ManagedWorker].self, from: workerData)
        } catch { self.error = goMessage(error) }
    }

    @MainActor private func setWorker(_ worker: ManagedWorker, active: Bool) async {
        do {
            let data = try await api?.send(method: "POST", path: "rpc/owner_set_worker_active", body: try JSONSerialization.data(withJSONObject: ["p_employee_id": worker.employee_id, "p_active": active]))
            _ = data
                        await load()
        } catch { self.error = goMessage(error) }
    }

    @MainActor private func revoke(_ invitation: JoinInvitation) async {
        do { _ = try await api?.raw("POST", "/functions/v1/join-code-revoke", body: try JSONSerialization.data(withJSONObject: ["id": invitation.id])); notice = tr("Invitation revoked"); await load() }
        catch { self.error = goMessage(error) }
    }
}
