import Foundation
import CoreGraphics
import GRDB

/// Normalized Vision-style coordinates (origin convention is documented by the adapter).
struct NormalizedDetectionBox: Equatable {
    let left: CGFloat
    let top: CGFloat
    let right: CGFloat
    let bottom: CGFloat

    init(left: CGFloat, top: CGFloat, right: CGFloat, bottom: CGFloat) throws {
        guard [left, top, right, bottom].allSatisfy({ $0.isFinite && (0...1).contains($0) }), right > left, bottom > top else {
            throw DetectionContractError.invalidBoundingBox
        }
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
}

enum DetectionContractError: Error { case invalidBoundingBox, invalidConfidence, invalidProposal, reviewAlreadyCompleted }

struct CatalogReferenceForDetection: Identifiable {
    let id: String // reference-image record ID
    let variantId: String
    let productName: String
    let variantName: String
    let relativeImagePath: String
    let sha256: String
}

struct ProductDetection {
    let id: String
    let label: String
    let confidence: Double
    let box: NormalizedDetectionBox
    let matchedVariantId: String?
    let matchConfidence: Double?

    init(label: String, confidence: Double, box: NormalizedDetectionBox, matchedVariantId: String? = nil, matchConfidence: Double? = nil) throws {
        guard !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              confidence.isFinite, (0...1).contains(confidence),
              matchConfidence.map({ $0.isFinite && (0...1).contains($0) }) ?? true else {
            throw DetectionContractError.invalidConfidence
        }
        self.id = UUID().uuidString; self.label = label; self.confidence = confidence; self.box = box
        self.matchedVariantId = matchedVariantId; self.matchConfidence = matchConfidence
    }
}

enum CountReviewStatus: Equatable { case pending, accepted, corrected, rejected }

struct VariantCountProposal: Identifiable {
    let id: String
    let variantId: String
    let productLabel: String
    let detectedCount: Int
    let confidence: Double
    let status: CountReviewStatus

    init(variantId: String, productLabel: String, detectedCount: Int, confidence: Double, status: CountReviewStatus = .pending) throws {
        guard !variantId.isEmpty, !productLabel.isEmpty, detectedCount >= 0,
              confidence.isFinite, (0...1).contains(confidence) else { throw DetectionContractError.invalidProposal }
        self.id = UUID().uuidString; self.variantId = variantId; self.productLabel = productLabel
        self.detectedCount = detectedCount; self.confidence = confidence; self.status = status
    }
}

/// Adapter boundary. A real Core ML model must be supplied and licensed separately.
protocol OnDeviceProductDetector {
    func detect(imageURL: URL, references: [CatalogReferenceForDetection]) async throws -> [ProductDetection]
}

/// Converts detections into proposals only. This type intentionally has no database dependency.
enum InventoryProposalBuilder {
    static let minimumObjectConfidence = 0.45
    static let minimumProductMatchConfidence = 0.70

    static func build(_ detections: [ProductDetection], variantNames: [String: String]) throws -> [VariantCountProposal] {
        let accepted = detections.filter { detection in
            detection.confidence >= minimumObjectConfidence &&
            (detection.matchConfidence ?? 0) >= minimumProductMatchConfidence &&
            detection.matchedVariantId.map { variantNames[$0] != nil } == true
        }
        let grouped = Dictionary(grouping: accepted, by: { $0.matchedVariantId! })
        return try grouped.keys.sorted().compactMap { variantId in
            guard let group = grouped[variantId], let name = variantNames[variantId], !group.isEmpty else { return nil }
            let confidence = group.map { $0.confidence * ($0.matchConfidence ?? 0) }.reduce(0, +) / Double(group.count)
            return try VariantCountProposal(variantId: variantId, productLabel: name, detectedCount: group.count, confidence: confidence)
        }.sorted { $0.productLabel.localizedCaseInsensitiveCompare($1.productLabel) == .orderedAscending }
    }
}

enum InventoryProposalReview {
    static func accept(_ proposal: VariantCountProposal) throws -> VariantCountProposal {
        guard case .pending = proposal.status else { throw DetectionContractError.reviewAlreadyCompleted }
        return try VariantCountProposal(variantId: proposal.variantId, productLabel: proposal.productLabel, detectedCount: proposal.detectedCount, confidence: proposal.confidence, status: .accepted)
    }
    static func correct(_ proposal: VariantCountProposal, quantity: Int) throws -> VariantCountProposal {
        guard case .pending = proposal.status else { throw DetectionContractError.reviewAlreadyCompleted }
        return try VariantCountProposal(variantId: proposal.variantId, productLabel: proposal.productLabel, detectedCount: quantity, confidence: proposal.confidence, status: .corrected)
    }
    static func reject(_ proposal: VariantCountProposal) throws -> VariantCountProposal {
        guard case .pending = proposal.status else { throw DetectionContractError.reviewAlreadyCompleted }
        return try VariantCountProposal(variantId: proposal.variantId, productLabel: proposal.productLabel, detectedCount: proposal.detectedCount, confidence: proposal.confidence, status: .rejected)
    }
}

extension LocalDatabase {
    /// Commits only a human-reviewed count. Inventory and audit movement share one DB transaction.
    func confirmInventoryCount(_ proposal: VariantCountProposal, userId: String?) throws {
        guard proposal.status == .accepted || proposal.status == .corrected else {
            throw DetectionContractError.reviewAlreadyCompleted
        }
        try writer.write { db in
            guard let current = try Row.fetchOne(db, sql: "SELECT id, quantity FROM inventory WHERE variantId = ? ORDER BY lastCountedAt DESC LIMIT 1", arguments: [proposal.variantId]) else {
                throw NSError(domain: "StockVision.Inventory", code: 404, userInfo: [NSLocalizedDescriptionKey: "Create opening stock before confirming a camera count."])
            }
            let inventoryId: String = current["id"]
            let previous: Double = current["quantity"]
            let now = Date()
            let next = Double(proposal.detectedCount)
            try db.execute(sql: "UPDATE inventory SET quantity = ?, lastCountedAt = ? WHERE id = ?", arguments: [next, now, inventoryId])
            try db.execute(sql: "INSERT INTO stock_movements(id, variantId, previousQuantity, newQuantity, difference, reason, source, userId, createdAt) VALUES(?,?,?,?,?,?,?,?,?)", arguments: [UUID().uuidString, proposal.variantId, previous, next, next - previous, "Camera count reviewed by operator", "camera_ai_review", userId, now])
        }
    }
}
