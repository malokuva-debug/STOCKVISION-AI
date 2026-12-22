import SwiftUI

extension BackendAPI {
    /// Deletes a customer for good: files, cameras, sales, account. The email is sent along so a wrong id alone deletes nobody.
    func adminDeleteTenant(_ id: String, email: String) async throws {
        _ = try await raw("POST", "/functions/v1/platform-admin", body: try JSONSerialization.data(withJSONObject: ["action": "delete_tenant", "ownerId": id, "email": email]))
    }
}

struct DeleteTenantCard: View {
    let onTap: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "trash.fill").foregroundStyle(SV.danger).frame(width: 40, height: 40).background(SV.danger.opacity(0.15), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) { Text(tr("Delete this customer")).font(.body.weight(.semibold)).foregroundStyle(.white); Text(tr("Account, venues, cameras, employees, sales and videos. This cannot be undone.")).font(.caption).foregroundStyle(SV.textSecondary) }
            }
            Button(action: onTap) { Text(tr("Delete…")).font(.subheadline.weight(.semibold)).foregroundStyle(SV.danger).frame(maxWidth: .infinity).padding(.vertical, 12).background(SV.danger.opacity(0.13), in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
        }
        .padding(16).background(SV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(SV.danger.opacity(0.4), lineWidth: 1))
    }
}

struct DeleteTenantView: View {
    let api: BackendAPI
    let tenant: AdminTenantDetail
    let onDeleted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var error: String?
    private var name: String { let n = tenant.name.trimmingCharacters(in: .whitespaces); return n.isEmpty ? (tenant.email ?? "") : n }
    private var matches: Bool { !name.isEmpty && typed.trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Badge(icon: "trash.fill", color: SV.danger).padding(.top, 20)
                Text(tr("Delete %@?", name)).font(.title2.bold()).foregroundStyle(.white).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 13) {
                    line("person.fill", tr("The account of %@, signed out at once", tenant.email ?? name))
                    line("building.2.fill", tr("Venues: %@, cameras: %@, with their links", "\(tenant.venues.count)", "\(tenant.venues.reduce(0) { $0 + $1.cameras.count })"))
                    line("person.2.fill", tr("Employees: %@, with their access", "\(tenant.workers.count)"))
                    line("video.fill", tr("All videos, activities, products and sales"))
                }.frame(maxWidth: .infinity, alignment: .leading).svCard()
                Text(tr("Payments you already received stay in your own revenue, without the customer's name.")).font(.footnote).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 7) {
                    Text(tr("Type “%@” to confirm", name)).font(.footnote).foregroundStyle(SV.textSecondary)
                    TextField(name, text: $typed).autocorrectionDisabled().textInputAutocapitalization(.never).padding(14).background(SV.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(matches ? SV.danger : SV.stroke, lineWidth: 1))
                }
                if let error { Text(error).font(.footnote).foregroundStyle(SV.warn).multilineTextAlignment(.center) }
                Button { Task { await delete() } } label: { HStack(spacing: 8) { if busy { ProgressView().tint(.white) } else { Image(systemName: "trash.fill") }; Text(tr("Delete for ever")) }.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity).padding(.vertical, 15).background(SV.danger.opacity(matches && !busy ? 1 : 0.35), in: RoundedRectangle(cornerRadius: 14, style: .continuous)) }.buttonStyle(.plain).disabled(!matches || busy)
                Button(tr("Cancel")) { dismiss() }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy)
            }.padding(20)
        }.scrollDismissesKeyboard(.interactively).svBackdrop().interactiveDismissDisabled(busy).preferredColorScheme(.dark)
    }
    private func line(_ icon: String, _ text: String) -> some View { HStack(spacing: 12) { Image(systemName: icon).foregroundStyle(SV.danger).frame(width: 24); Text(text).font(.subheadline).foregroundStyle(.white) } }
    private func delete() async {
        busy = true; error = nil; defer { busy = false }
        do { try await api.adminDeleteTenant(tenant.id, email: tenant.email ?? ""); onDeleted(); dismiss() }
        catch BackendError.http(503, _) { error = tr("Not everything could be deleted. The account is suspended. Please try again.") }
        catch { self.error = goMessage(error) }
    }
}
