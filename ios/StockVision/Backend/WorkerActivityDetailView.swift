import SwiftUI
import AVKit

private struct ActivityNote: Decodable, Identifiable {
    let id: String
    let note: String
    let created_at: Date
}

@MainActor
private final class WorkerActivityDetailModel: ObservableObject {
    @Published var note = ""
    @Published var busy = false
    @Published var message: String?
    @Published var notes: [ActivityNote] = []
    @Published var playbackURL: URL?
    @Published var evidenceLoading = false
    @Published var evidenceMessage: String?
    let activity: WorkerActivityDetailView.Activity
    private let session: WorkerSession
    init(activity: WorkerActivityDetailView.Activity, session: WorkerSession) { self.activity = activity; self.session = session }

    func loadEvidence() async {
        guard !evidenceLoading else { return }
        evidenceLoading = true; defer { evidenceLoading = false }
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              let url = URL(string: base + "/functions/v1/recording-url") else { evidenceMessage = "Backend is not configured."; return }
        var request = URLRequest(url: url); request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["activityId": activity.id])
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawURL = payload["url"] as? String, let signed = URL(string: rawURL),
                  signed.scheme == "https" else { throw BackendError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "Evidence is unavailable or your access has expired.") }
            playbackURL = signed; evidenceMessage = nil
        } catch { evidenceMessage = error.localizedDescription }
    }

    func perform(_ action: String) async {
        guard !busy else { return }
        if action == "resolved" && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { message = "Add a resolution note before resolving this activity."; return }
        busy = true; defer { busy = false }
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey,
              let url = URL(string: base + "/rest/v1/rpc/review_activity") else { message = "Backend is not configured."; return }
        var request = URLRequest(url: url); request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = ["p_activity_id": activity.id, "p_action": action, "p_note": note.isEmpty ? NSNull() : note as Any]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw BackendError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "You are not authorized to perform this action, or the activity is no longer available.") }
            message = action == "resolved" ? "Activity resolved and recorded in the audit log." : "Activity acknowledged."
        } catch { message = error.localizedDescription }
    }
}

struct WorkerActivityDetailView: View {
    struct Activity {
        let id: String; let title: String; let description: String; let classification: String
        let cameraName: String?; let productName: String?; let occurredAt: Date
        let confidence: Double?; let status: String; let evidenceRecordingId: String?
    }
    @StateObject private var model: WorkerActivityDetailModel
    init(activity: WorkerActivity, session: WorkerSession) {
        let detail = Activity(id: activity.id, title: activity.title, description: activity.description,
            classification: activity.classification, cameraName: activity.camera_name, productName: activity.product_name,
            occurredAt: activity.occurred_at, confidence: activity.confidence, status: activity.resolution_status, evidenceRecordingId: activity.evidence_recording_id)
        _model = StateObject(wrappedValue: WorkerActivityDetailModel(activity: detail, session: session))
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack { Circle().fill(statusColor).frame(width: 11, height: 11); Text(model.activity.classification.replacingOccurrences(of: "_", with: " ").capitalized).font(.headline) }
                Text(model.activity.title).font(.title2.bold()).foregroundStyle(.white)
                Text(model.activity.description).foregroundStyle(SV.textSecondary)
                Group {
                    detailRow("Venue", model.sessionLocation)
                    detailRow("Camera", model.activity.cameraName ?? "Not available")
                    detailRow("Product", model.activity.productName ?? "Not recognized")
                    detailRow("Occurred", model.activity.occurredAt.formatted(date: .complete, time: .standard))
                    detailRow("AI confidence", model.activity.confidence.map { "\(Int($0 * 100))%" } ?? "Not available")
                    detailRow("Status", model.activity.status.capitalized)
                }
                Text("Evidence").font(.headline).foregroundStyle(.white)
                if model.activity.evidenceRecordingId != nil {
                    if let playbackURL = model.playbackURL {
                        VideoPlayer(player: AVPlayer(url: playbackURL)).frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 12))
                        Text("Private evidence link expires shortly. Request a new link if playback stops.").font(.caption).foregroundStyle(SV.textSecondary)
                    } else {
                        Button { Task { await model.loadEvidence() } } label: {
                            if model.evidenceLoading { ProgressView() } else { Label("Load secure recording", systemImage: "play.rectangle") }
                        }.buttonStyle(.borderedProminent).disabled(model.evidenceLoading)
                        if let message = model.evidenceMessage { Text(message).font(.caption).foregroundStyle(.red) }
                    }
                } else {
                    Label("No recording is linked to this activity.", systemImage: "video.slash").font(.subheadline).foregroundStyle(SV.textSecondary)
                    Text("Recording playback appears only after the camera gateway stores evidence and links it to this activity.").font(.caption).foregroundStyle(SV.textSecondary)
                }
                if model.activity.status != "resolved" {
                    if model.activity.status == "open" && model.session.allows("activities.acknowledge") {
                        Button("Acknowledge") { Task { await model.perform("acknowledged") } }.buttonStyle(.borderedProminent)
                    }
                    if model.session.allows("activities.note") || model.session.allows("activities.resolve") {
                        TextField("Internal note", text: $model.note, axis: .vertical).lineLimit(3...6).textFieldStyle(.roundedBorder)
                    }
                    if model.session.allows("activities.resolve") {
                        Button("Resolve activity") { Task { await model.perform("resolved") } }.buttonStyle(.bordered).tint(.green)
                    }
                    if model.session.allows("activities.note") {
                        Button("Add note") { Task { await model.perform("note_added") } }.buttonStyle(.bordered)
                    }
                }
                if let message = model.message { Text(message).font(.footnote).foregroundStyle(SV.textSecondary) }
            }.padding()
        }.background(SV.bg).navigationTitle("Activity details").navigationBarTitleDisplayMode(.inline)
    }
    private var statusColor: Color { model.activity.classification == "confirmed_sale" ? .green : (model.activity.classification == "action_required" ? .red : .yellow) }
    private func detailRow(_ title: String, _ value: String) -> some View { HStack { Text(title).foregroundStyle(SV.textSecondary); Spacer(); Text(value).foregroundStyle(.white).multilineTextAlignment(.trailing) }.font(.subheadline) }
}

private extension WorkerActivityDetailModel {
    var sessionLocation: String { "Assigned venue" }
}
