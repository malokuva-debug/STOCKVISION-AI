import SwiftUI
import UIKit
import PhotosUI

struct GoBanner: Identifiable, Equatable {
    let id: String
    let title: String
    let text: String
    let color: Color
    let icon: String
    let activityId: String?
}

/// Shared state of the owner app for one open venue. Refreshes on realtime messages, and every 30 s as a safety net.
@MainActor
final class GoStore: ObservableObject {
    let api: BackendAPI
    let venueId: String
    @Published private(set) var venues: [VenueOverview] = []
    @Published private(set) var summary: DashboardSummary?
    @Published private(set) var recent: [ActivityItem] = []
    @Published private(set) var cameras: [VenueCamera] = []
    @Published private(set) var profile: OwnerProfile?
    @Published private(set) var subscription: VenueSubscription?
    @Published private(set) var loaded = false
    @Published private(set) var error: String?
    /// Goes up when activities changed, so open lists reload.
    @Published private(set) var activityVersion = 0
    @Published var prefs = NotificationPrefs()
    @Published var banner: GoBanner?

    private var known: Set<String>?                 // nil until the first load: old activities never pop up
    private var onlineBefore: Set<String>?
    private var loading = false
    private var again = false
    private var bannerTask: Task<Void, Never>?

    init(api: BackendAPI, venueId: String) { self.api = api; self.venueId = venueId }

    var venue: VenueOverview? { venues.first { $0.id == venueId } }

    func run() async {
        profile = try? await api.profile()
        if let p = try? await api.notificationPrefs() { prefs = p }
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(nanoseconds: 30_000_000_000)
        }
    }

    func refresh() async {
        if loading { again = true; return }
        loading = true
        repeat {
            again = false
            do {
                if let all = try await api.subscriptions() {
                    subscription = all.venues.first { $0.id == venueId }
                    if let s = subscription, !s.isOn { loaded = true; error = nil; continue }       // closed: the server answers nothing else for this venue
                }
                async let v = api.venues()
                async let s = api.dashboard(venueId: venueId)
                async let c = api.cameras(venueId: venueId)
                async let r = api.activities(ActivityFilter(), limit: 20)       // all venues: banners cover every venue
                let (newVenues, newSummary, newCameras, newRecent) = try await (v, s, c, r)
                venues = newVenues; summary = newSummary; cameras = newCameras
                if newRecent != recent { recent = newRecent; activityVersion += 1 }
                notify()
                loaded = true; error = nil
            } catch is CancellationError {
            } catch let e as URLError where e.code == .cancelled {
            } catch { self.error = goMessage(error) }
        } while again && !Task.isCancelled
        loading = false
    }

    // MARK: Temporary notifications (10 seconds, the activity itself stays in the list)

    private func notify() {
        let fresh = known.map { k in recent.filter { !k.contains($0.id) } } ?? []
        known = (known ?? []).union(recent.map { $0.id })
        GoNotifier.shared.remember(recent.map { $0.id })
        let online = Set(cameras.filter { $0.isOnline }.map { $0.id })
        let lost = (onlineBefore ?? []).subtracting(online)
        onlineBefore = online
        let wanted = fresh.filter { prefs.wants($0) }
        if let item = wanted.first(where: { $0.classification == .actionRequired }) ?? wanted.first {
            show(GoBanner(id: item.id, title: item.displayTitle, text: [item.productName, item.venueName].compactMap { $0 }.joined(separator: " · "),
                          color: item.classification.color, icon: item.classification.icon, activityId: item.id))
        } else if prefs.enabled, prefs.cameraOffline, !prefs.mutedLocationIds.contains(venueId), let camera = cameras.first(where: { lost.contains($0.id) }) {
            show(GoBanner(id: "offline-" + camera.id, title: tr("Camera offline"), text: [camera.name, venue?.name].compactMap { $0 }.joined(separator: " · "),
                          color: SV.danger, icon: "video.slash.fill", activityId: nil))
        }
    }

    private func show(_ new: GoBanner) {
        bannerTask?.cancel()
        withAnimation(.snappy) { banner = new }
        if prefs.sound { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { self?.hideBanner() }
        }
    }
    func hideBanner() { withAnimation(.snappy) { banner = nil } }

    func save(_ new: NotificationPrefs) async -> String? {
        let old = prefs
        prefs = new
        do { try await api.save(new); return nil } catch { prefs = old; return goMessage(error) }
    }
    func save(_ new: OwnerProfile) async -> String? {
        do { try await api.updateProfile(new); profile = new; await refresh(); return nil } catch { return goMessage(error) }
    }
}

// MARK: - Shared pieces

/// The top of a page: title in the middle, one button on the right. On pages with an arrow back the title stands in the bar; then it is empty here.
struct GoHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing
    private var plain: Bool { Trailing.self == EmptyView.self }
    var body: some View {
        if title.isEmpty {
            HStack { if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(SV.textSecondary) }; Spacer(minLength: 8); trailing }.frame(maxWidth: .infinity).accessibilityElement(children: .contain)
        } else {
            ZStack {
                VStack(spacing: 3) {
                    Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(SV.textSecondary).lineLimit(3) }
                }.multilineTextAlignment(.center).padding(.horizontal, plain ? 0 : 84)
                HStack { Spacer(); trailing }
            }.frame(maxWidth: .infinity, minHeight: 44).accessibilityElement(children: .contain)
        }
    }
}
extension GoHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

struct GoPill: View {
    let text: String
    let color: Color
    var dot = false
    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text).lineLimit(1)
        }
        .font(.caption2.weight(.semibold)).foregroundStyle(color == SV.ok ? .white : color)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color == SV.ok ? SV.ok : color.opacity(0.14), in: Capsule())
    }
}

struct GoEmpty: View {
    let icon: String
    let title: String
    let text: String
    var action: (label: String, run: () -> Void)?
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.title2).foregroundStyle(SV.textSecondary)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text(text).font(.footnote).foregroundStyle(SV.textSecondary).multilineTextAlignment(.center)
            if let action { Button(action.label, action: action.run).font(.subheadline.weight(.semibold)).tint(SV.accent).padding(.top, 4) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 26).padding(.horizontal, 16)
        .background(SV.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

struct GoErrorBar: View {
    let message: String
    let retry: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").foregroundStyle(SV.warn)
            Text(message).font(.footnote).foregroundStyle(.white)
            Spacer()
            Button(tr("Retry"), action: retry).font(.footnote.weight(.semibold)).tint(SV.accent)
        }
        .padding(12).background(SV.warn.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Every row shows what it is about: the photo of the product, with a small sign for sale or problem.
struct ActivityRowView: View {
    let item: ActivityItem
    let api: BackendAPI
    var body: some View {
        HStack(spacing: 12) {
            if let name = item.productName {
                ProductArt(api: api, id: item.productId, name: name).frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: item.classification.icon).font(.system(size: 9, weight: .heavy)).foregroundStyle(.white).frame(width: 19, height: 19)
                            .background(item.classification.color, in: Circle()).overlay(Circle().stroke(SV.surface, lineWidth: 2)).offset(x: 5, y: 5)
                    }
            } else {
                Image(systemName: item.classification.icon).font(.system(size: 15, weight: .bold)).foregroundStyle(item.classification.color)
                    .frame(width: 46, height: 46).background(item.classification.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.productName ?? item.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text([item.productName == nil ? nil : item.displayTitle, item.venueName, item.cameraName].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(SV.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 5) {
                Text(GoFormat.ago(item.occurredAt)).font(.caption2).foregroundStyle(SV.textSecondary)
                if item.classification != .confirmedSale { GoPill(text: item.status.label, color: item.status == .resolved ? SV.ok : item.classification.color) }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.classification.label), \(item.productName ?? item.displayTitle), \(item.venueName), \(GoFormat.ago(item.occurredAt)), \(item.status.label)")
    }
}

/// A private image from the owner's storage folder, with a drawn fallback. Never a stock photo of somebody else's venue.
struct GoImage: View {
    let api: BackendAPI
    let name: String
    let fallbackIcon: String
    private static let cache = NSCache<NSString, UIImage>()
    private static var missing: Set<String> = []
    @State private var image: UIImage?

    static func put(_ image: UIImage, name: String) { cache.setObject(image, forKey: name as NSString); missing.remove(name) }

    var body: some View {
        Color.clear.overlay {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                ZStack {
                    LinearGradient(colors: [SV.accent.opacity(0.45), SV.raised], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: fallbackIcon).font(.system(size: 30, weight: .light)).foregroundStyle(.white.opacity(0.35))
                }
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: name) {
            image = Self.cache.object(forKey: name as NSString)
            guard image == nil, !Self.missing.contains(name) else { return }
            do {
                let data = try await api.image(name)
                if let ui = UIImage(data: data) { Self.put(ui, name: name); image = ui }
            } catch BackendError.http(let code, _) where code == 400 || code == 404 { Self.missing.insert(name) } catch {}
        }
    }
}

/// Pick a photo, shrink it, upload it.
struct GoImagePicker<Label: View>: View {
    let api: BackendAPI
    let name: String
    let onDone: (String?) -> Void
    @ViewBuilder var label: Label
    @State private var item: PhotosPickerItem?
    var body: some View {
        PhotosPicker(selection: $item, matching: .images) { label }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    defer { item = nil }
                    guard let data = try? await new.loadTransferable(type: Data.self), let image = UIImage(data: data)?.svDownscaled(maxDimension: 1400),
                          let jpeg = image.jpegData(compressionQuality: 0.8) else { onDone(tr("This image could not be read.")); return }
                    do { try await api.uploadImage(name, jpeg: jpeg); GoImage.put(image, name: name); onDone(nil) } catch { onDone(goMessage(error)) }
                }
            }
    }
}
