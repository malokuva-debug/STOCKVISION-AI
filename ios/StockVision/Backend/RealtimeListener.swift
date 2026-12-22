import Foundation

/// Supabase Realtime (Phoenix websocket) listener. It only signals "something changed";
/// the sync engine then pulls the location's data. A periodic poll in SyncEngine is the safety net.
final class RealtimeListener {
    var onChange: (() -> Void)?
    private var socket: URLSessionWebSocketTask?
    private var runner: Task<Void, Never>?
    private var refCounter = 1

    func connect(tokenProvider: @escaping () async -> String?, locationId: String) {
        disconnect()
        guard let base = SupabaseConfig.baseString, let key = SupabaseConfig.anonKey else { return }
        runner = Task { [weak self] in
            while !Task.isCancelled {
                guard let self = self else { return }
                if let token = await tokenProvider() {
                    await self.runSession(base: base, key: key, token: token, locationId: locationId)
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    func disconnect() {
        runner?.cancel(); runner = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
    }

    private func nextRef() -> String { refCounter += 1; return String(refCounter) }

    private func send(_ object: [String: Any], on task: URLSessionWebSocketTask) async -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return false }
        do { try await task.send(.string(text)); return true } catch { return false }
    }

    private func runSession(base: String, key: String, token: String, locationId: String) async {
        var wsBase = base
        if wsBase.hasPrefix("https://") { wsBase = "wss://" + wsBase.dropFirst("https://".count) }
        else if wsBase.hasPrefix("http://") { wsBase = "ws://" + wsBase.dropFirst("http://".count) }
        guard var comps = URLComponents(string: wsBase + "/realtime/v1/websocket") else { return }
        comps.queryItems = [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "vsn", value: "1.0.0")]
        guard let url = comps.url else { return }

        let task = URLSession.shared.webSocketTask(with: url)
        socket = task
        task.resume()

        // Only tables in the supabase_realtime publication; catalogue edits are picked up by the 20 s poll.
        let tables = ["stock_levels", "inventory_events", "activity_records", "cameras"]
        let changes: [[String: String]] = tables.map { ["event": "*", "schema": "public", "table": $0, "filter": "location_id=eq." + locationId] }
        let config: [String: Any] = [
            "broadcast": ["ack": false, "self": false],
            "presence": ["key": ""],
            "postgres_changes": changes
        ]
        let payload: [String: Any] = ["config": config, "access_token": token]
        let join: [String: Any] = ["topic": "realtime:stockvision-" + locationId, "event": "phx_join",
                                   "payload": payload, "ref": "1", "join_ref": "1"]
        guard await send(join, on: task) else { task.cancel(with: .goingAway, reason: nil); return }

        // Heartbeat every 25 s; drop and reconnect after ~50 min so the JWT is refreshed.
        let beat = Task { [weak self] in
            var beats = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self = self, !Task.isCancelled else { return }
                beats += 1
                if beats >= 120 { task.cancel(with: .goingAway, reason: nil); return }
                let ping: [String: Any] = ["topic": "phoenix", "event": "heartbeat", "payload": [String: Any](), "ref": self.nextRef()]
                _ = await self.send(ping, on: task)
            }
        }
        defer { beat.cancel(); task.cancel(with: .goingAway, reason: nil) }

        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                if case .string(let text) = message,
                   let data = text.data(using: .utf8),
                   let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                   (object["event"] as? String) == "postgres_changes" {
                    onChange?()
                }
            } catch { return }
        }
    }
}
