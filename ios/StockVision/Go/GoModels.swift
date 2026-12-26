import SwiftUI

// Data for the owner app. Everything here comes from the server functions in migration 0014.

enum ActivityClass: String, Decodable, CaseIterable, Identifiable {
    case confirmedSale = "confirmed_sale", suspicious, actionRequired = "action_required"
    var id: String { rawValue }
    var color: Color { self == .confirmedSale ? SV.ok : (self == .suspicious ? SV.warn : SV.danger) }
    var icon: String { self == .confirmedSale ? "checkmark" : (self == .suspicious ? "exclamationmark.triangle.fill" : "exclamationmark.octagon.fill") }
    var label: String { self == .confirmedSale ? tr("Confirmed Sale") : (self == .suspicious ? tr("Suspicious") : tr("Action Required")) }
}

enum ReviewStatus: String, Decodable, CaseIterable, Identifiable {
    case open, acknowledged, resolved
    var id: String { rawValue }
    var label: String { self == .open ? tr("Open") : (self == .acknowledged ? tr("Acknowledged") : tr("Resolved")) }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case unresolved, open, acknowledged, resolved
    var id: String { rawValue }
    var label: String { self == .unresolved ? tr("Unresolved") : (ReviewStatus(rawValue: rawValue)?.label ?? rawValue) }
}

/// Text for an activity in the app language. The server stores English; `kind` is what we translate.
enum ActivityText {
    static func title(kind: String, classification: ActivityClass, server: String) -> String {
        switch (classification, kind) {
        case (.confirmedSale, _): return tr("Confirmed Sale")
        case (.actionRequired, _): return tr("Action Required")
        case (_, "needs_review"): return tr("Detection needs review")
        case (_, "disappeared"), (_, "left_without_sale"): return tr("Suspicious activity — requires review")
        default: return server
        }
    }
    static func detail(kind: String, server: String) -> String {
        switch kind {
        case "confirmed_sale": return tr("The order was on the counter, complete, identified and stable.")
        case "needs_review": return tr("The system could not identify this item with enough confidence.")
        case "disappeared": return tr("An item disappeared from view in a way normal movement does not explain.")
        case "left_without_sale": return tr("A complete order left the counter and no matching sale was recorded.")
        default: return server
        }
    }
}

struct ActivityItem: Decodable, Identifiable, Equatable {
    let id: String
    let locationId: String
    let venueName: String
    let cameraName: String?
    let productName: String?
    var productId: String?
    let classification: ActivityClass
    let kind: String
    let title: String
    let occurredAt: Date
    let status: ReviewStatus
    let hasRecording: Bool
    var displayTitle: String { ActivityText.title(kind: kind, classification: classification, server: title) }
}

struct ActivityDetail: Decodable {
    struct Step: Decodable { let at: Date; let action: String; let actor: String }
    struct Note: Decodable { let at: Date; let text: String }
    struct Related: Decodable, Identifiable { let id: String; let classification: ActivityClass; let title: String; let occurredAt: Date; let status: ReviewStatus }
    let id: String
    let venueName: String
    let cameraName: String?
    let productName: String?
    var productId: String?
    let classification: ActivityClass
    let kind: String
    let title: String
    let description: String
    let occurredAt: Date
    let confidence: Double?
    let status: ReviewStatus
    let fillState: String
    let recording: String            // none | available | expired
    let recordingStartedAt: Date?
    let timeline: [Step]
    let notes: [Note]
    let related: [Related]
}

struct ActivityCounts: Decodable, Equatable {
    var confirmedSale = 0, suspicious = 0, actionRequired = 0
    func value(_ c: ActivityClass) -> Int { c == .confirmedSale ? confirmedSale : (c == .suspicious ? suspicious : actionRequired) }
}

struct DashboardSummary: Decodable, Equatable {
    let currency: String
    let salesToday: Double, salesTodayCount: Int, salesYesterday: Double
    let sales48h: Double, sales48hCount: Int, salesPrevious48h: Double
    let camerasTotal: Int, camerasOnline: Int, openRisks: Int

    enum CodingKeys: String, CodingKey {        // explicit: automatic snake_case conversion mangles "sales_48h"
        case currency, salesToday = "sales_today", salesTodayCount = "sales_today_count", salesYesterday = "sales_yesterday"
        case sales48h = "sales_48h", sales48hCount = "sales_48h_count", salesPrevious48h = "sales_previous_48h"
        case camerasTotal = "cameras_total", camerasOnline = "cameras_online", openRisks = "open_risks"
    }
}

struct VenueOverview: Decodable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let address: String?
    let timezone: String
    let isActive: Bool
    let recognitionEnabled: Bool
    let camerasTotal: Int
    let camerasOnline: Int
    let lastActivityAt: Date?
    let openRisks: Int
}

struct VenueCamera: Decodable, Identifiable, Equatable {
    let id: String
    let name: String
    let kind: String
    let connectionState: String
    let lastSeenAt: Date?
    let lastHealthCheckAt: Date?
    let isActive: Bool
    /// Same rule as the database: the gateway says so AND reported within 3 minutes.
    var isOnline: Bool { isActive && connectionState == "online" && (lastHealthCheckAt.map { Date().timeIntervalSince($0) < 180 } ?? false) }
    var stateLabel: String {
        if isOnline { return tr("Online") }
        switch connectionState {
        case "unconfigured": return kind == "phone" ? tr("Used from the phone") : tr("Not connected yet")
        case "connecting": return tr("Connecting…")
        default: return tr("Offline")
        }
    }
    var stateColor: Color { isOnline ? SV.ok : (connectionState == "unconfigured" || connectionState == "connecting" ? SV.textSecondary : SV.danger) }
}

struct ScheduleRow: Decodable { let weekday: Int; let startTime: String; let endTime: String }

struct NotificationPrefs: Codable, Equatable {
    var enabled = true, suspicious = true, actionRequired = true, confirmedSale = false, cameraOffline = true, sound = true
    var mutedLocationIds: [String] = []
    enum CodingKeys: String, CodingKey {
        case enabled, suspicious, sound
        case actionRequired = "action_required", confirmedSale = "confirmed_sale", cameraOffline = "camera_offline", mutedLocationIds = "muted_location_ids"
    }
    func wants(_ item: ActivityItem) -> Bool {
        guard enabled, !mutedLocationIds.contains(item.locationId) else { return false }
        return item.classification == .confirmedSale ? confirmedSale : (item.classification == .suspicious ? suspicious : actionRequired)
    }
}

struct OwnerProfile: Decodable, Equatable { var displayName: String; var currency: String }

struct ActivityFilter: Equatable {
    enum Period: String, CaseIterable, Identifiable { case all, today, lastHour
        var id: String { rawValue }
        var label: String { self == .all ? tr("Last 48 hours") : (self == .today ? tr("Today") : tr("Last hour")) }
        var start: Date? { self == .all ? nil : (self == .today ? Calendar.current.startOfDay(for: Date()) : Date().addingTimeInterval(-3600)) }
    }
    var venueId: String?
    var classification: ActivityClass?
    var status: StatusFilter?
    var cameraId: String?
    var period: Period = .all
    var query = ""
}

enum GoFormat {
    /// 0.968 -> 96.8 %
    static func percent(_ x: Double) -> String { x.formatted(.percent.precision(.fractionLength(0...1)).locale(locale)) }
    static var locale: Locale { Locale(identifier: UserDefaults.standard.string(forKey: L10nKeys.language) ?? "en") }
    static func greeting(_ name: String) -> String {
        let hour = Calendar.current.component(.hour, from: Date()), clean = name.trimmingCharacters(in: .whitespaces)
        let base = hour >= 5 && hour < 12 ? tr("Good Morning") : (hour >= 12 && hour < 18 ? tr("Good Afternoon") : tr("Good Evening"))
        return clean.isEmpty ? base : "\(base), \(clean)"
    }
    static func money(_ value: Double, _ currency: String) -> String { value.formatted(.currency(code: currency).locale(locale)) }
    /// For the side of a chart: "1.200 €".
    static func short(_ value: Double, _ currency: String) -> String { value.formatted(.currency(code: currency).precision(.fractionLength(0...1)).locale(locale)) }
    static func ago(_ date: Date) -> String {
        let f = RelativeDateTimeFormatter(); f.locale = locale; f.unitsStyle = .short
        return f.localizedString(for: min(date, Date()), relativeTo: Date())
    }
    static func dateTime(_ date: Date) -> String { date.formatted(Date.FormatStyle(date: .abbreviated, time: .standard, locale: locale)) }
    /// "+12%" against a real previous value; nil when there is nothing to compare with.
    static func change(_ now: Double, _ before: Double) -> (text: String, up: Bool)? {
        guard before > 0 else { return nil }
        let p = Int(((now - before) / before * 100).rounded())
        return ((p >= 0 ? "+" : "") + "\(p)%", p >= 0)
    }
}
