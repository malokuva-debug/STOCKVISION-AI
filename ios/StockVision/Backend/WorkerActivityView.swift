import SwiftUI

struct WorkerActivity: Decodable, Identifiable {
    let id: String
    let camera_name: String?
    let product_name: String?
    let classification: String
    let title: String
    let description: String
    let occurred_at: Date
    let confidence: Double?
    let resolution_status: String
    let evidence_recording_id: String?
}

@MainActor
private final class WorkerActivityModel: ObservableObject {
    @Published var rows: [WorkerActivity] = []
    @Published var loading = false
    @Published var error: String?
    private let session: WorkerSession

    init(session: WorkerSession) { self.session = session }

    var sessionForDetail: WorkerSession { session }

    func load() async {
        guard !loading else { return }
        loading = true; defer { loading = false }
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              var components = URLComponents(string: base + "/rest/v1/activity_records") else {
            error = "Backend is not configured."; return
        }
        components.queryItems = [
            URLQueryItem(name: "select", value: "id,camera_name,product_name,classification,title,description,occurred_at,confidence,resolution_status,evidence_recording_id"),
            URLQueryItem(name: "location_id", value: "eq." + session.locationId),
            URLQueryItem(name: "occurred_at", value: "gte." + ISO8601DateFormatter().string(from: Date().addingTimeInterval(-48 * 3600))),
            URLQueryItem(name: "order", value: "occurred_at.desc"),
            URLQueryItem(name: "limit", value: "100")
        ]
        guard let url = components.url else { error = "Invalid activity request."; return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw BackendError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "Activities could not be loaded. Check your access permissions.")
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            rows = try decoder.decode([WorkerActivity].self, from: data)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct WorkerActivityView: View {
    @StateObject private var model: WorkerActivityModel
    @State private var filter = "all"
    init(session: WorkerSession) { _model = StateObject(wrappedValue: WorkerActivityModel(session: session)) }
    private var filtered: [WorkerActivity] { filter == "all" ? model.rows : model.rows.filter { $0.classification == filter } }

    var body: some View {
        VStack(spacing: 12) {
            Picker("Activity type", selection: $filter) {
                Text("All").tag("all")
                Text("Sales").tag("confirmed_sale")
                Text("Suspicious").tag("suspicious")
                Text("Action required").tag("action_required")
            }.pickerStyle(.menu).tint(SV.accent).padding(.horizontal)
            if model.loading && model.rows.isEmpty { ProgressView().tint(.white).frame(maxHeight: .infinity) }
            else if let error = model.error {
                ContentUnavailableView("Activities unavailable", systemImage: "wifi.exclamationmark", description: Text(error))
                Button("Retry") { Task { await model.load() } }.buttonStyle(.borderedProminent)
            } else if filtered.isEmpty {
                ContentUnavailableView("No recent activities", systemImage: "list.bullet.rectangle", description: Text("Activity from the last 48 hours will appear here when available."))
            } else {
                List(filtered) { item in
                    NavigationLink {
                        WorkerActivityDetailView(activity: item, session: model.sessionForDetail)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Circle().fill(color(item.classification)).frame(width: 9, height: 9).padding(.top, 6)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.headline).foregroundStyle(.white)
                                if let product = item.product_name { Text(product).font(.subheadline).foregroundStyle(SV.accent) }
                                Text(item.description).font(.caption).foregroundStyle(SV.textSecondary).lineLimit(3)
                                HStack {
                                    Text(item.occurred_at, style: .date)
                                    Text(item.occurred_at, style: .time)
                                    if let camera = item.camera_name { Text("· \(camera)") }
                                }.font(.caption2).foregroundStyle(SV.textSecondary)
                            }
                        }
                    }.listRowBackground(SV.surface)
                }.scrollContentBackground(.hidden).refreshable { await model.load() }
            }
        }.task { await model.load() }.background(SV.bg)
    }
    private func color(_ classification: String) -> Color {
        switch classification { case "confirmed_sale": return .green; case "action_required": return .red; default: return .yellow }
    }
}
