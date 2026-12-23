import SwiftUI
import AVKit

struct GoActivitiesView: View {
    @ObservedObject var store: GoStore
    @Binding var filter: ActivityFilter
    let onBack: () -> Void
    @State private var items: [ActivityItem] = []
    @State private var counts = ActivityCounts()
    @State private var cameras: [VenueCamera] = []
    @State private var state = LoadState.loading
    @State private var reachedEnd = false
    @State private var loadingMore = false

    private enum LoadState: Equatable { case loading, ready, failed(String) }
    private struct Key: Equatable { let filter: ActivityFilter; let version: Int }

    private var isFiltered: Bool { filter != ActivityFilter() }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Button(action: onBack) { Label(tr("Dashboard"), systemImage: "chevron.left").font(.subheadline.weight(.semibold)).foregroundStyle(SV.accent).padding(.vertical, 4).contentShape(Rectangle()) }.buttonStyle(.plain)
                    GoHeader(title: tr("Activities"), subtitle: tr("Everything your cameras reported in the last 48 hours"))
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(SV.textSecondary)
                        TextField(tr("Search activities, products, cameras…"), text: $filter.query).autocorrectionDisabled().submitLabel(.search)
                        if !filter.query.isEmpty { Button { filter.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(SV.textSecondary) }.accessibilityLabel(tr("Clear search")) }
                    }
                    .padding(11).background(SV.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    filterBar
                    HStack(spacing: 8) { ForEach(ActivityClass.allCases) { classChip($0) } }
                    content
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await store.refresh(); await load() }
            .svBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .task(id: Key(filter: filter, version: store.activityVersion)) {
                if !filter.query.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }     // wait until typing pauses
                if !Task.isCancelled { await load() }
            }
            .task(id: filter.venueId) {
                cameras = []
                if let id = filter.venueId { cameras = (try? await store.api.cameras(venueId: id)) ?? [] }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading where items.isEmpty: ProgressView().frame(maxWidth: .infinity).padding(40)
        case .failed(let message): GoErrorBar(message: message) { Task { await load() } }
        default:
            if items.isEmpty {
                if isFiltered { GoEmpty(icon: "line.3.horizontal.decrease.circle", title: tr("Nothing matches these filters"), text: tr("Try fewer filters."), action: (tr("Reset filters"), { filter = ActivityFilter() })) }
                else { GoEmpty(icon: "waveform.path.ecg", title: tr("No activities in the last 48 hours"), text: tr("Sales and events your cameras detect will appear here.")) }
            }
        }
        ForEach(items) { item in
            NavigationLink { ActivityDetailScreen(api: store.api, id: item.id, onChange: { Task { await store.refresh(); await load() } }) } label: { ActivityRowView(item: item, api: store.api).svCard(padding: 13) }
                .buttonStyle(.plain)
                .onAppear { if item.id == items.last?.id { Task { await more() } } }
        }
        if loadingMore { ProgressView().frame(maxWidth: .infinity) }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                menu(store.venues.first { $0.id == filter.venueId }?.name ?? tr("All venues"), active: filter.venueId != nil) {
                    Button(tr("All venues")) { filter.venueId = nil; filter.cameraId = nil }
                    ForEach(store.venues) { v in Button(v.name) { filter.venueId = v.id; filter.cameraId = nil } }
                }
                menu(filter.period.label, active: filter.period != .all) { ForEach(ActivityFilter.Period.allCases) { p in Button(p.label) { filter.period = p } } }
                menu(filter.status?.label ?? tr("Any status"), active: filter.status != nil) {
                    Button(tr("Any status")) { filter.status = nil }
                    ForEach(StatusFilter.allCases) { s in Button(s.label) { filter.status = s } }
                }
                if !cameras.isEmpty {
                    menu(cameras.first { $0.id == filter.cameraId }?.name ?? tr("All cameras"), active: filter.cameraId != nil) {
                        Button(tr("All cameras")) { filter.cameraId = nil }
                        ForEach(cameras) { c in Button(c.name) { filter.cameraId = c.id } }
                    }
                }
                if isFiltered { Button(tr("Reset")) { filter = ActivityFilter() }.font(.footnote.weight(.semibold)).tint(SV.accent).padding(.horizontal, 6) }
            }
        }
    }

    private func menu<C: View>(_ title: String, active: Bool, @ViewBuilder _ content: () -> C) -> some View {
        Menu(content: content) {
            HStack(spacing: 5) { Text(title).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                .font(.footnote.weight(.medium)).foregroundStyle(active ? .white : SV.textSecondary)
                .padding(.horizontal, 12).padding(.vertical, 8).background(active ? SV.accent.opacity(0.35) : SV.surface, in: Capsule())
        }
    }

    private func classChip(_ c: ActivityClass) -> some View {
        let on = filter.classification == c
        return Button { filter.classification = on ? nil : c } label: {
            Text("\(c == .confirmedSale ? tr("Sales") : c.label) \(counts.value(c))").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? Color.black : c.color).padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity)
                .background(on ? c.color : c.color.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async {
        if items.isEmpty { state = .loading }
        do {
            async let page = store.api.activities(filter)
            async let count = store.api.counts(venueId: filter.venueId)
            let (p, c) = try await (page, count)
            items = p; counts = c; reachedEnd = p.count < 30; state = .ready
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            state = .failed(goMessage(error))
        }
    }

    private func more() async {
        guard !reachedEnd, !loadingMore, let last = items.last else { return }
        loadingMore = true; defer { loadingMore = false }
        let asked = filter
        guard let page = try? await store.api.activities(asked, after: last), asked == filter else { return }
        let have = Set(items.map { $0.id })
        let new = page.filter { !have.contains($0.id) }
        items += new
        reachedEnd = new.isEmpty || page.count < 30
    }
}

// MARK: - Detail

struct ActivityDetailScreen: View {
    let api: BackendAPI
    let id: String
    let onChange: () -> Void
    /// What the person may do here. An owner may do everything; the server checks it again.
    var can: (String) -> Bool = { _ in true }
    @State private var detail: ActivityDetail?
    @State private var error: String?
    @State private var note = ""
    @State private var busy = false
    @State private var player: AVPlayer?
    @State private var playbackError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let error { GoErrorBar(message: error) { Task { await load() } } }
                if let d = detail { loaded(d) } else if error == nil { ProgressView().frame(maxWidth: .infinity).padding(60) }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .svBackdrop()
        .navigationTitle(tr("Activity details")).navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(SV.bg, for: .navigationBar)
        .task(id: id) { await load() }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder private func loaded(_ d: ActivityDetail) -> some View {
        if let name = d.productName {
            HStack(spacing: 16) {
                ProductArt(api: api, id: d.productId, name: name, symbol: 40).frame(width: 104, height: 104).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(name).font(.title3.bold()).foregroundStyle(.white)
                Spacer(minLength: 0)
            }.svCard(padding: 12)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack { GoPill(text: d.classification.label, color: d.classification.color, dot: true); if d.classification != .confirmedSale { GoPill(text: d.status.label, color: SV.textSecondary) } }
            Text(ActivityText.title(kind: d.kind, classification: d.classification, server: d.title)).font(.title3.bold()).foregroundStyle(.white)
            Text(ActivityText.detail(kind: d.kind, server: d.description)).font(.subheadline).foregroundStyle(SV.textSecondary)
            if d.classification == .actionRequired { Text(tr("The same behaviour was detected more than three times on this camera within 24 hours.")).font(.subheadline).foregroundStyle(SV.danger) }
        }
        evidence(d)
        VStack(spacing: 11) {
            row(tr("Venue"), d.venueName)
            row(tr("Camera"), d.cameraName ?? "—")
            row(tr("Product"), d.productName ?? tr("Not recognised"))
            row(tr("Time"), GoFormat.dateTime(d.occurredAt))
            row(tr("AI confidence"), d.confidence.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
            row(tr("Order state"), d.fillState == "full" ? tr("Complete") : (d.fillState == "unknown" ? tr("Not determined") : tr("Not complete")))
        }
        .svCard()
        if d.classification != .confirmedSale {
            Text(tr("This is an automatic observation, not proof of wrongdoing. A person needs to review it.")).font(.caption).foregroundStyle(SV.textSecondary)
        }
        if !d.related.isEmpty {
            section(tr("Previous occurrences")) {
                ForEach(d.related) { r in
                    NavigationLink { ActivityDetailScreen(api: api, id: r.id, onChange: onChange, can: can) } label: {
                        HStack { Circle().fill(r.classification.color).frame(width: 8, height: 8); Text(GoFormat.dateTime(r.occurredAt)).foregroundStyle(.white); Spacer(); Text(r.status.label).foregroundStyle(SV.textSecondary); Image(systemName: "chevron.right").font(.caption2).foregroundStyle(SV.textSecondary) }.font(.footnote)
                    }.buttonStyle(.plain)
                }
            }
        }
        section(tr("Timeline")) {
            ForEach(Array(d.timeline.enumerated()), id: \.offset) { _, s in
                HStack(alignment: .firstTextBaseline) { Circle().fill(SV.accent).frame(width: 7, height: 7); Text(stepLabel(s)).foregroundStyle(.white); Spacer(); Text(GoFormat.dateTime(s.at)).foregroundStyle(SV.textSecondary) }.font(.footnote)
            }
        }
        if !d.notes.isEmpty {
            section(tr("Internal notes")) {
                ForEach(Array(d.notes.enumerated()), id: \.offset) { _, n in
                    VStack(alignment: .leading, spacing: 2) {
                        if let text = PrivateData.shared.read(n.text) { Text(text).font(.footnote).foregroundStyle(.white) } else { Label(tr("Encrypted. Only the owner can read it."), systemImage: "lock.fill").font(.footnote).foregroundStyle(SV.textSecondary) }
                        Text(GoFormat.dateTime(n.at)).font(.caption2).foregroundStyle(SV.textSecondary) }
                }
            }
        }
        review(d)
    }

    @ViewBuilder private func evidence(_ d: ActivityDetail) -> some View {
        if let player {
            VStack(alignment: .leading, spacing: 6) {
                VideoPlayer(player: player).frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text([d.cameraName, d.venueName, d.recordingStartedAt.map { GoFormat.dateTime($0) }].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(SV.textSecondary)
            }
        } else if d.recording == "available" {
            VStack(alignment: .leading, spacing: 8) {
                Button { Task { await play() } } label: { Label(tr("Play recording"), systemImage: "play.fill") }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy)
                if let playbackError { Text(playbackError).font(.footnote).foregroundStyle(SV.warn) }
            }
        } else {
            Label(d.recording == "expired" ? tr("This recording has expired. Recordings are deleted after 48 hours.") : tr("No recording was captured for this activity."), systemImage: "video.slash")
                .font(.footnote).foregroundStyle(SV.textSecondary).svCard(padding: 13)
        }
    }

    @ViewBuilder private func review(_ d: ActivityDetail) -> some View {
        let resolve = can("activities.resolve"), acknowledge = can("activities.acknowledge"), write = can("activities.note")
        let open = d.classification != .confirmedSale && d.status != .resolved
        if write || (open && (resolve || acknowledge)) {
            section(tr("Review")) {
                let hasNote = !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if write || (open && resolve) { TextField(tr("Add a note"), text: $note, axis: .vertical).lineLimit(2...6).padding(11).background(SV.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
                if open && resolve {
                    Button(tr("Mark as resolved")) { Task { await act("resolved") } }.buttonStyle(SVPrimaryButtonStyle()).disabled(busy || !hasNote)
                    if !hasNote { Text(tr("Write a short note to resolve this activity.")).font(.caption).foregroundStyle(SV.textSecondary) }
                }
                if open && acknowledge && d.status == .open { Button(tr("Acknowledge")) { Task { await act("acknowledged") } }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy) }
                if write { Button(tr("Save note")) { Task { await act("note_added") } }.buttonStyle(SVSecondaryButtonStyle()).disabled(busy || !hasNote) }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 11) { Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white); content() }.svCard()
    }
    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(title).foregroundStyle(SV.textSecondary); Spacer(); Text(value).foregroundStyle(.white).multilineTextAlignment(.trailing) }.font(.footnote)
    }
    private func stepLabel(_ s: ActivityDetail.Step) -> String {
        switch s.action {
        case "created": return tr("Detected")
        case "acknowledged": return tr("Acknowledged")
        case "resolved": return tr("Resolved")
        default: return tr("Note added")
        }
    }

    private func load() async {
        do { detail = try await api.activity(id: id); error = nil } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            if case BackendError.http(_, let text) = error, text.contains("unavailable") { self.error = tr("This activity is no longer available. Activities are kept for 48 hours.") } else { self.error = goMessage(error) }
        }
    }
    private func act(_ action: String) async {
        busy = true; defer { busy = false }
        do { try await api.review(id: id, action: action, note: note); note = ""; await load(); onChange() } catch { self.error = goMessage(error) }
    }
    private func play() async {
        busy = true; defer { busy = false }
        do { let p = AVPlayer(url: try await api.recordingURL(activityId: id)); player = p; p.play(); playbackError = nil } catch { playbackError = goMessage(error) }
    }
}
