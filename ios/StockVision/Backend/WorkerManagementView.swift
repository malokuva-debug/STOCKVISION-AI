import SwiftUI
import UIKit

private struct ManagedWorker: Decodable, Identifiable {
    let employee_id: String
    let location_id: String
    let display_name: String
    let role: String
    let permissions: [String]?
    let active: Bool
    var id: String { employee_id + ":" + location_id }
}

private struct JoinInvitation: Decodable, Identifiable {
    let id: String
    let label: String
    let scope: String
    let location_ids: [String]
    let permissions: [String]
    let expires_at: String
    let max_uses: Int
    var displayExpiry: String { ISO8601DateFormatter().date(from: expires_at)?.formatted(date: .abbreviated, time: .shortened) ?? expires_at }
}

/// Owner-facing invitation management. The one-time plaintext code is held only in view state.
struct WorkerManagementView: View {
    let workspace: Workspace
    @State private var venues: [LocationInfo] = []
    @State private var invitations: [JoinInvitation] = []
    @State private var workers: [ManagedWorker] = []
    @State private var selectedVenueIDs: Set<String> = []
    @State private var label = "Worker invitation"
    @State private var maxUses = 1
    @State private var expiryDays = 7
    @State private var permissions: Set<String> = ["activities.view"]
    @State private var oneTimeCode: String?
    @State private var error: String?
    @State private var loading = false
    @State private var notice: String?

    private let permissionOptions = ["activities.view", "activities.acknowledge", "activities.resolve", "camera.view", "camera.use", "inventory.view", "products.register"]
    private var api: BackendAPI? { workspace.api }
    private var ownerID: String? { api?.auth.session?.userId }

    var body: some View {
        List {
            Section {
                TextField("Invitation label", text: $label)
                Picker("Maximum uses", selection: $maxUses) { ForEach([1, 3, 5, 10, 25, 50, 100], id: \.self) { Text("\($0)").tag($0) } }
                Picker("Expires after", selection: $expiryDays) { ForEach([1, 3, 7, 14, 30, 60, 90], id: \.self) { Text("\($0) days").tag($0) } }
            } header: { Text("New invitation") }
            Section("Venue access") {
                if venues.isEmpty { Text("No additional venues found. Load venue access when connected as the business owner.").foregroundStyle(.secondary) }
                ForEach(venues) { venue in
                    Toggle(venue.name, isOn: Binding(get: { selectedVenueIDs.contains(venue.id) }, set: { enabled in if enabled { selectedVenueIDs.insert(venue.id) } else { selectedVenueIDs.remove(venue.id) } }))
                }
            }
            Section("Worker permissions") {
                ForEach(permissionOptions, id: \.self) { permission in
                    Toggle(permission, isOn: Binding(get: { permissions.contains(permission) }, set: { enabled in if enabled { permissions.insert(permission) } else { permissions.remove(permission) } }))
                }
                Text("Effective access is restricted by both the venue allow-list and the worker's grants.").font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button { Task { await createInvitation() } } label: {
                    HStack { if loading { ProgressView() }; Text("Generate JOIN CODE").fontWeight(.semibold) }
                }.disabled(loading || selectedVenueIDs.isEmpty || permissions.isEmpty || workspace.isOffline)
                if let code = oneTimeCode {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Copy this code now. It will not be shown again.").font(.caption).foregroundStyle(.secondary)
                        Text(code).font(.title2.monospaced().bold()).textSelection(.enabled)
                        ShareLink(item: code) { Label("Share code", systemImage: "square.and.arrow.up") }
                        Button { UIPasteboard.general.string = code; notice = "Code copied" } label: { Label("Copy code", systemImage: "doc.on.doc") }
                    }.padding(.vertical, 5)
                }
            }
            Section("Team members") {
                if workers.isEmpty { Text("No registered workers yet.").foregroundStyle(.secondary) }
                ForEach(workers) { worker in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(worker.display_name).font(.headline); Spacer(); Text(worker.active ? "ACTIVE" : "DISABLED").font(.caption2.bold()).foregroundStyle(worker.active ? .green : .secondary) }
                        Text(venues.first(where: { $0.id == worker.location_id })?.name ?? "Assigned venue")
                            .font(.caption).foregroundStyle(.secondary)
                        Text((worker.permissions ?? []).sorted().joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                        HStack {
                            Button(worker.active ? "Remove access" : "Restore access", role: worker.active ? .destructive : .none) {
                                Task { await setWorker(worker, active: !worker.active) }
                            }
                        }
                    }.padding(.vertical, 4)
                }
            }
            Section("Active invitations") {
                if invitations.isEmpty { Text("No invitations available.").foregroundStyle(.secondary) }
                ForEach(invitations) { invite in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { Text(invite.label).font(.headline); Spacer(); Text(invite.scope.uppercased()).font(.caption2.bold()).foregroundStyle(SV.accent) }
                        Text("\(invite.location_ids.count) venue(s) · up to \(invite.max_uses) uses").font(.caption).foregroundStyle(.secondary)
                        Text("Expires \(invite.displayExpiry)").font(.caption).foregroundStyle(.secondary)
                        Button("Revoke invitation", role: .destructive) { Task { await revoke(invite) } }
                    }.padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Workers & JOIN CODE")
        .task { await load() }
        .alert("Worker management", isPresented: Binding(get: { error != nil || notice != nil }, set: { if !$0 { error = nil; notice = nil } })) {
            Button("OK", role: .cancel) { error = nil; notice = nil }
        } message: { Text(error ?? notice ?? "") }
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
            throw NSError(domain: "WorkerManagement", code: (response as? HTTPURLResponse)?.statusCode ?? -1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        return data
    }

    @MainActor private func load() async {
        guard let api, let ownerID else { return }
        loading = true; defer { loading = false }
        do {
            venues = try await api.listLocations(ownerId: ownerID)
            let data = try await api.send(method: "GET", path: "join_codes", query: [
                URLQueryItem(name: "select", value: "id,label,scope,location_ids,permissions,expires_at,max_uses"),
                URLQueryItem(name: "owner_id", value: "eq.\(ownerID)"),
                URLQueryItem(name: "revoked_at", value: "is.null"),
                URLQueryItem(name: "expires_at", value: "gt.\(ISO8601DateFormatter().string(from: Date()))"),
                URLQueryItem(name: "order", value: "created_at.desc")
            ])
            invitations = try JSONDecoder().decode([JoinInvitation].self, from: data)
            let workerData = try await api.send(method: "POST", path: "rpc/owner_list_workers", body: Data("{}".utf8))
            workers = try JSONDecoder().decode([ManagedWorker].self, from: workerData)
            if selectedVenueIDs.isEmpty, let current = workspace.venueId { selectedVenueIDs.insert(current) }
        } catch { self.error = error.localizedDescription }
    }

    @MainActor private func setWorker(_ worker: ManagedWorker, active: Bool) async {
        do {
            let data = try await api?.send(method: "POST", path: "rpc/owner_set_worker_active", body: try JSONSerialization.data(withJSONObject: ["p_employee_id": worker.employee_id, "p_active": active]))
            _ = data
            notice = active ? "Worker access restored. They must sign in again." : "Worker removed and active sessions revoked."
            await load()
        } catch { self.error = error.localizedDescription }
    }

    @MainActor private func createInvitation() async {
        loading = true; defer { loading = false }
        do {
            let expiry = ISO8601DateFormatter().string(from: Calendar.current.date(byAdding: .day, value: expiryDays, to: Date())!)
            let data = try await invoke("join-code-create", body: ["label": label, "locationIds": Array(selectedVenueIDs), "permissions": Array(permissions), "expiresAt": expiry, "maxUses": maxUses])
            let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            oneTimeCode = result?["code"] as? String
            await load()
        } catch { self.error = error.localizedDescription }
    }

    @MainActor private func revoke(_ invitation: JoinInvitation) async {
        do { _ = try await invoke("join-code-revoke", body: ["id": invitation.id]); notice = "Invitation revoked"; await load() }
        catch { self.error = error.localizedDescription }
    }
}
