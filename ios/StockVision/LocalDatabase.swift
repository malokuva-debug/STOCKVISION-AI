import Foundation
import CryptoKit
import GRDB

final class LocalDatabase {
    let writer: DatabaseQueue
    init(appSupport: URL, fileName: String = "stockvision.sqlite") throws {
        try FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        let key = try DatabaseKeyStore.getOrCreate()
        var config = Configuration()
        config.prepareDatabase { db in
            let hex = key.map { String(format: "%02x", $0) }.joined()
            try db.execute(sql: "PRAGMA key = \"x'\(hex)'\"")
            try db.execute(sql: "PRAGMA cipher_memory_security = ON")
        }
        writer = try DatabaseQueue(path: appSupport.appendingPathComponent(fileName).path, configuration: config)
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "categories") { t in t.column("id", .text).primaryKey(); t.column("name", .text).notNull().unique(); t.column("isActive", .boolean).notNull().defaults(to: true) }
            try db.create(table: "products") { t in t.column("id", .text).primaryKey(); t.column("name", .text).notNull(); t.column("brand", .text); t.column("categoryId", .text).notNull().references("categories"); t.column("manufacturer", .text); t.column("barcode", .text); t.column("notes", .text); t.column("isActive", .boolean).notNull().defaults(to: true); t.column("createdAt", .datetime).notNull(); t.column("updatedAt", .datetime).notNull() }
            try db.create(table: "product_variants") { t in t.column("id", .text).primaryKey(); t.column("productId", .text).notNull().references("products"); t.column("name", .text).notNull(); t.column("volumeMl", .integer); t.column("packagingType", .text); t.column("barcode", .text).unique(); t.column("unitOfMeasure", .text).notNull(); t.column("isActive", .boolean).notNull().defaults(to: true) }
            try db.create(table: "reference_images") { t in t.column("id", .text).primaryKey(); t.column("variantId", .text).notNull().references("product_variants"); t.column("relativePath", .text).notNull(); t.column("viewAngle", .text); t.column("lighting", .text); t.column("sha256", .text).notNull(); t.column("createdAt", .datetime).notNull() }
            try db.create(table: "inventory") { t in t.column("id", .text).primaryKey(); t.column("variantId", .text).notNull().references("product_variants"); t.column("locationId", .text); t.column("quantity", .double).notNull(); t.column("unit", .text).notNull(); t.column("minimumQuantity", .double); t.column("maximumQuantity", .double); t.column("purchaseCost", .double); t.column("sellingPrice", .double); t.column("expirationDate", .datetime); t.column("lastCountedAt", .datetime) }
            try db.create(table: "stock_movements") { t in t.column("id", .text).primaryKey(); t.column("variantId", .text).notNull().references("product_variants"); t.column("previousQuantity", .double).notNull(); t.column("newQuantity", .double).notNull(); t.column("difference", .double).notNull(); t.column("reason", .text).notNull(); t.column("source", .text).notNull(); t.column("userId", .text); t.column("createdAt", .datetime).notNull() }
        }
        migrator.registerMigration("v2_product_barcode_unique") { db in
            try db.create(index: "products_barcode_unique", on: "products", columns: ["barcode"], unique: true)
        }
        migrator.registerMigration("v3_sync_outbox") { db in
            try db.execute(sql: "CREATE TABLE sync_outbox(tbl TEXT NOT NULL, rowId TEXT NOT NULL, PRIMARY KEY(tbl, rowId))")
            try db.execute(sql: "CREATE TABLE sync_state(id INTEGER PRIMARY KEY CHECK(id = 1), applying INTEGER NOT NULL DEFAULT 0)")
            try db.execute(sql: "INSERT INTO sync_state(id, applying) VALUES(1, 0)")
            for table in ["products", "product_variants", "inventory"] {
                try db.execute(sql: "CREATE TRIGGER sync_\(table)_ins AFTER INSERT ON \(table) WHEN (SELECT applying FROM sync_state) = 0 BEGIN INSERT OR REPLACE INTO sync_outbox(tbl, rowId) VALUES('\(table)', NEW.id); END")
                try db.execute(sql: "CREATE TRIGGER sync_\(table)_upd AFTER UPDATE ON \(table) WHEN (SELECT applying FROM sync_state) = 0 BEGIN INSERT OR REPLACE INTO sync_outbox(tbl, rowId) VALUES('\(table)', NEW.id); END")
            }
            try db.execute(sql: "CREATE TRIGGER sync_stock_movements_ins AFTER INSERT ON stock_movements WHEN (SELECT applying FROM sync_state) = 0 BEGIN INSERT OR REPLACE INTO sync_outbox(tbl, rowId) VALUES('stock_movements', NEW.id); END")
        }
        try migrator.migrate(writer)
    }
    func seedCategories() throws {
        let names = ["Drinks & Beverages", "Coffee & Hot Drinks", "Milk & Dairy", "Food", "Bar Supplies", "Cleaning & Consumables", "General Supplies"]
        try writer.write { db in for n in names { try db.execute(sql: "INSERT OR IGNORE INTO categories(id,name,isActive) VALUES(?,?,1)", arguments: [UUID().uuidString,n]) } }
    }
    func categories() throws -> [Category] { try writer.read { db in try Row.fetchAll(db, sql: "SELECT id,name,isActive FROM categories WHERE isActive=1 ORDER BY name").map { Category(id:$0["id"], name:$0["name"], isActive:$0["isActive"]) } } }
    func products() throws -> [Product] { try writer.read { db in try Row.fetchAll(db, sql: "SELECT * FROM products WHERE isActive=1 ORDER BY name").map { Product(id:$0["id"], name:$0["name"], brand:$0["brand"], categoryId:$0["categoryId"], manufacturer:$0["manufacturer"], barcode:$0["barcode"], notes:$0["notes"], isActive:$0["isActive"], createdAt:$0["createdAt"], updatedAt:$0["updatedAt"]) } } }
    func updateProduct(id: String, name: String, brand: String?) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw NSError(domain:"StockVision",code:1) }
        try writer.write { db in try db.execute(sql:"UPDATE products SET name=?,brand=?,updatedAt=? WHERE id=? AND isActive=1", arguments:[n,brand,Date(),id]) }
    }
    func archiveProduct(id: String) throws {
        try writer.write { db in try db.execute(sql:"UPDATE products SET isActive=0,updatedAt=? WHERE id=?", arguments:[Date(),id]) }
    }
    func variants(productId: String) throws -> [ProductVariant] {
        try writer.read { db in try Row.fetchAll(db,sql:"SELECT * FROM product_variants WHERE productId=? AND isActive=1 ORDER BY name",arguments:[productId]).map { ProductVariant(id:$0["id"],productId:$0["productId"],name:$0["name"],volumeMl:$0["volumeMl"],packagingType:$0["packagingType"],barcode:$0["barcode"],unitOfMeasure:$0["unitOfMeasure"],isActive:$0["isActive"]) } }
    }
    func addVariant(productId: String, name: String, volumeMl: Int?) throws {
        let n=name.trimmingCharacters(in:.whitespacesAndNewlines); guard !n.isEmpty else { throw NSError(domain:"StockVision",code:2) }
        try writer.write { db in try db.execute(sql:"INSERT INTO product_variants(id,productId,name,volumeMl,unitOfMeasure,isActive) VALUES(?,?,?,?,?,1)",arguments:[UUID().uuidString,productId,n,volumeMl,"unit"]) }
    }
    func addReferenceImage(variantId: String, path: String, sha256: String, viewAngle: String? = nil, lighting: String? = nil) throws {
        try writer.write { db in try db.execute(sql:"INSERT INTO reference_images(id,variantId,relativePath,viewAngle,lighting,sha256,createdAt) VALUES(?,?,?,?,?,?,?)",arguments:[UUID().uuidString,variantId,path,viewAngle,lighting,sha256,Date()]) }
    }
    func referenceImages(variantId: String) throws -> [ProductReferenceImage] {
        try writer.read { db in try Row.fetchAll(db, sql:"SELECT * FROM reference_images WHERE variantId=? ORDER BY createdAt DESC", arguments:[variantId]).map { ProductReferenceImage(id:$0["id"],variantId:$0["variantId"],relativePath:$0["relativePath"],viewAngle:$0["viewAngle"],lighting:$0["lighting"],sha256:$0["sha256"],createdAt:$0["createdAt"]) } }
    }
    func deleteReferenceImage(id: String) throws -> String? {
        try writer.write { db in
            let path = try String.fetchOne(db, sql:"SELECT relativePath FROM reference_images WHERE id=?", arguments:[id])
            try db.execute(sql:"DELETE FROM reference_images WHERE id=?", arguments:[id])
            return path
        }
    }
    func updateVariant(id: String, name: String, volumeMl: Int?) throws {
        let clean = name.trimmingCharacters(in:.whitespacesAndNewlines); guard !clean.isEmpty else { throw NSError(domain:"StockVision",code:3) }
        try writer.write { db in try db.execute(sql:"UPDATE product_variants SET name=?,volumeMl=? WHERE id=? AND isActive=1", arguments:[clean,volumeMl,id]) }
    }
    func archiveVariant(id: String) throws {
        try writer.write { db in try db.execute(sql:"UPDATE product_variants SET isActive=0 WHERE id=?", arguments:[id]) }
    }
    func verifyReferenceImage(_ image: ProductReferenceImage, documentsDirectory: URL) throws -> Bool {
        let url = try ReferenceImageStore.safeURL(relativePath:image.relativePath, documentsDirectory:documentsDirectory)
        guard FileManager.default.fileExists(atPath:url.path), let data = try? Data(contentsOf:url) else { return false }
        let digest = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        return digest.caseInsensitiveCompare(image.sha256) == .orderedSame
    }
    func cleanupOrphanReferenceImages(appSupport: URL) throws -> Int {
        let known = try writer.read { db in Set(try String.fetchAll(db, sql:"SELECT relativePath FROM reference_images")) }
        let documents = try FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder = documents.appendingPathComponent("ReferenceImages", isDirectory:true)
        guard FileManager.default.fileExists(atPath:folder.path) else { return 0 }
        let files = FileManager.default.enumerator(at:folder, includingPropertiesForKeys:nil)
        var removed = 0
        while let url = files?.nextObject() as? URL {
            guard url.hasDirectoryPath == false else { continue }
            let relative = "ReferenceImages/" + url.path.replacingOccurrences(of:folder.path + "/", with:"")
            if !known.contains(relative) { try FileManager.default.removeItem(at:url); removed += 1 }
        }
        return removed
    }
    func imageCount(variantId: String) throws -> Int {
        try writer.read { db in try Int.fetchOne(db,sql:"SELECT COUNT(*) FROM reference_images WHERE variantId=?",arguments:[variantId]) ?? 0 }
    }

    func addProduct(name: String, brand: String?, categoryId: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !n.isEmpty else { throw NSError(domain:"StockVision",code:1) }
        try writer.write { db in try db.execute(sql:"INSERT INTO products(id,name,brand,categoryId,isActive,createdAt,updatedAt) VALUES(?,?,?,?,1,?,?)", arguments:[UUID().uuidString,n,brand,categoryId,Date(),Date()]) }
    }
}


struct CatalogDetectionSnapshot {
    let activeVariantIds: Set<String>
    let variantNames: [String: String]
    let references: [CatalogReferenceForDetection]
}

extension LocalDatabase {
    /// Reads the live active catalogue and verified reference-photo metadata for the inference session.
    func catalogDetectionSnapshot() throws -> CatalogDetectionSnapshot {
        try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT v.id AS variantId, p.name AS productName, v.name AS variantName,
                       r.id AS referenceId, r.relativePath AS relativePath, r.sha256 AS sha256
                FROM product_variants v
                JOIN products p ON p.id = v.productId
                LEFT JOIN reference_images r ON r.variantId = v.id
                WHERE v.isActive = 1 AND p.isActive = 1
                ORDER BY p.name, v.name, r.createdAt DESC
                """)
            var names: [String: String] = [:]
            var references: [CatalogReferenceForDetection] = []
            var active: Set<String> = []
            let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            for row in rows {
                let variantId: String = row["variantId"]
                let productName: String = row["productName"]
                let variantName: String = row["variantName"]
                active.insert(variantId)
                names[variantId] = "\(productName) — \(variantName)"
                if let refId = row["referenceId"] as String?,
                   let path = row["relativePath"] as String?,
                   let hash = row["sha256"] as String? {
                    let record = CatalogReferenceForDetection(id: refId, variantId: variantId, productName: productName,
                        variantName: variantName, relativeImagePath: path, sha256: hash)
                    if try verifyCatalogReference(record, documentsDirectory: documents) { references.append(record) }
                }
            }
            return CatalogDetectionSnapshot(activeVariantIds: active, variantNames: names, references: references)
        }
    }

    private func verifyCatalogReference(_ reference: CatalogReferenceForDetection, documentsDirectory: URL) throws -> Bool {
        let url = try ReferenceImageStore.safeURL(relativePath: reference.relativeImagePath, documentsDirectory: documentsDirectory)
        guard let data = try? Data(contentsOf: url) else { return false }
        return ModelArtifactVerifier.verify(data, expectedSHA256: reference.sha256)
    }
}
