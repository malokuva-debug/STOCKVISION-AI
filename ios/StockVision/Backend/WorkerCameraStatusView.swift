import SwiftUI

private struct WorkerCameraRecord: Decodable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let status: String
    let connection_state: String?
    let last_seen_at: Date?
    let last_health_check_at: Date?
    let last_error_code: String?
    let gateway_version: String?

    var displayState: String { connection_state ?? status }
}

@MainActor
private final class WorkerCameraStatusModel: ObservableObject {
    @Published private(set) var cameras: [WorkerCameraRecord] = []
    @Published private(set) var isLoading = false
    @Published var error: String?
    private let session: WorkerSession

    init(session: WorkerSession) { self.session = session }

    func load() async {
        guard session.allows("camera.view") else { error = "Your account does not have camera viewing permission."; return }
        guard let base = SupabaseConfig.baseString, let url = URL(string: base + "/rest/v1/cameras") else {
            error = "Backend is not configured."; return
        }
        isLoading = true
        defer { isLoading = false }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "select", value: "id,name,kind,status,connection_state,last_seen_at,last_health_check_at,last_error_code,gateway_version"),
            URLQueryItem(name: "location_id", value: "eq.\(session.locationId)"),
            URLQueryItem(name: "is_active", value: "eq.true"),
            URLQueryItem(name: "order", value: "name.asc")
        ]
        guard let requestURL = components?.url else { error = "Invalid camera request."; return }
        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.setValue(session.accessToken, forHTTPHeaderField: "Authorization")
        if let anon = SupabaseConfig.anonKey { request.setValue(anon, forHTTPHeaderField: "apikey") }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw BackendError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "Unable to load venue cameras.")
            }
            let decoder = JSONDecoder()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            decoder.dateDecodingStrategy = .custom { decoder in
                let value = try decoder.singleValueContainer().decode(String.self)
                if let date = iso.date(from: value) ?? plain.date(from: value) { return date }
                throw DecodingError.dataCorruptedError(in: try decoder.singleValueContainer(), debugDescription: "Invalid timestamp")
            }
            cameras = try decoder.decode([WorkerCameraRecord].self, from: data)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct WorkerCameraStatusView: View {
    @StateObject private var model: WorkerCameraStatusModel
    init(session: WorkerSession) { _model = StateObject(wrappedValue: WorkerCameraStatusModel(session: session)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Camera monitoring").font(SV.display(24)).foregroundStyle(.white)
                    Text("Live connection health for cameras assigned to this venue.")
                        .font(.subheadline).foregroundStyle(SV.textSecondary)
                }
                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.orange).svCard()
                }
                if model.cameras.isEmpty && !model.isLoading && model.error == nil {
                    ContentUnavailableView("No cameras configured", systemImage: "video.slash",
                        description: Text("Ask the venue owner to register an RTSP or ONVIF camera with the camera gateway."))
                }
                ForEach(model.cameras) { camera in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(camera.name).font(.headline).foregroundStyle(.white)
                            Spacer()
                            Label(camera.displayState.capitalized, systemImage: camera.displayState == "online" ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(camera.displayState == "online" ? SV.accent : .orange)
                        }
                        Text("\(camera.kind.uppercased()) · \(camera.id.prefix(8))")
                            .font(.caption.monospaced()).foregroundStyle(SV.textSecondary)
                        if let last = camera.last_seen_at {
                            Text("Last online: \(last.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(SV.textSecondary)
                        } else if let check = camera.last_health_check_at {
                            Text("Last health check: \(check.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(SV.textSecondary)
                        } else {
                            Text("Waiting for the gateway heartbeat").font(.caption).foregroundStyle(SV.textSecondary)
                        }
                        if let code = camera.last_error_code, !code.isEmpty {
                            Text("Gateway error: \(code)").font(.caption).foregroundStyle(.orange)
                        }
                    }.svCard()
                }
            }.padding(18)
        }
        .background(SV.bg)
        .refreshable { await model.load() }
        .task { await model.load() }
        .overlay { if model.isLoading && model.cameras.isEmpty { ProgressView().tint(SV.accent) } }
    }
}
