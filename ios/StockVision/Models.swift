import Foundation

struct Category: Identifiable { let id: String; var name: String; var isActive = true }
struct Product: Identifiable { let id: String; var name: String; var brand: String?; var categoryId: String; var manufacturer: String?; var barcode: String?; var notes: String?; var isActive = true; var createdAt = Date(); var updatedAt = Date() }
struct ProductVariant: Identifiable { let id: String; var productId: String; var name: String; var volumeMl: Int?; var packagingType: String?; var barcode: String?; var unitOfMeasure = "unit"; var isActive = true }
struct ProductReferenceImage: Identifiable { let id: String; var variantId: String; var relativePath: String; var viewAngle: String?; var lighting: String?; var sha256: String; var createdAt = Date() }
