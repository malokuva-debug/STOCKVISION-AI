import Foundation
import GRDB

private let syncISOFractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
}()
private let syncISOPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
}()

private func isoString(_ date: Date) -> String { syncISOFractional.string(from: date) }
private func parseISO(_ text: String?) -> Date? {
    guard let text = text else { return nil }
    return syncISOFractional.date(from: text) ?? syncISOPlain.date(from: text)
}
private func orNull<T>(_ value: T?) -> Any { if let value = value { return value }; return NSNull() }

struct SyncOutboxKey: Hashable {
    let table: String
    let rowId: String
}

extension LocalDatabase {
    func outboxKeys() throws -> [SyncOutboxKey] {
        try writer.read { db in
            try Row.fetchAll(db, sql: "SELECT tbl, rowId FROM sync_outbox ORDER BY rowid").map { row in
                let table: String = row["tbl"]
                let rowId: String = row["rowId"]
                return SyncOutboxKey(table: table, rowId: rowId)
            }
        }
    }

    func clearOutbox(_ keys: [SyncOutboxKey]) throws {
        try writer.write { db in
            for key in keys {
                try db.execute(sql: "DELETE FROM sync_outbox WHERE tbl = ? AND rowId = ?", arguments: [key.table, key.rowId])
            }
        }
    }

    /// Current local rows for every pending outbox key, shaped for the Supabase tables.
    func syncPayload(keys: [SyncOutboxKey], venueId: String, userId: String) throws -> [String: [[String: Any]]] {
        try writer.read { db in
            var result: [String: [[String: Any]]] = [:]
            for key in keys {
                switch key.table {
                case "products":
                    if let r = try Row.fetchOne(db, sql: "SELECT p.name, p.brand, p.isActive, c.name AS categoryName FROM products p LEFT JOIN categories c ON c.id = p.categoryId WHERE p.id = ?", arguments: [key.rowId]) {
                        let name: String = r["name"]
                        let brand: String? = r["brand"]
                        let active: Bool = r["isActive"]
                        let category: String? = r["categoryName"]
                        result["products", default: []].append([
                            "id": key.rowId, "venue_id": venueId, "name": name, "brand": orNull(brand),
                            "category_name": orNull(category), "is_active": active])
                    }
                case "product_variants":
                    if let r = try Row.fetchOne(db, sql: "SELECT productId, name, volumeMl, unitOfMeasure, isActive FROM product_variants WHERE id = ?", arguments: [key.rowId]) {
                        let productId: String = r["productId"]
                        let name: String = r["name"]
                        let volume: Int? = r["volumeMl"]
                        let unit: String = r["unitOfMeasure"]
                        let active: Bool = r["isActive"]
                        result["product_variants", default: []].append([
                            "id": key.rowId, "venue_id": venueId, "product_id": productId, "name": name,
                            "volume_ml": orNull(volume), "unit_of_measure": unit, "is_active": active])
                    }
                case "inventory":
                    if let r = try Row.fetchOne(db, sql: "SELECT variantId, quantity, unit, minimumQuantity, lastCountedAt FROM inventory WHERE id = ?", arguments: [key.rowId]) {
                        let variantId: String = r["variantId"]
                        let quantity: Double = r["quantity"]
                        let unit: String = r["unit"]
                        let minimum: Double? = r["minimumQuantity"]
                        let counted: Date? = r["lastCountedAt"]
                        result["inventory", default: []].append([
                            "id": key.rowId, "venue_id": venueId, "variant_id": variantId, "quantity": quantity,
                            "unit": unit, "minimum_quantity": orNull(minimum),
                            "last_counted_at": orNull(counted.map { isoString($0) })])
                    }
                case "stock_movements":
                    if let r = try Row.fetchOne(db, sql: "SELECT variantId, previousQuantity, newQuantity, difference, reason, source, userId, createdAt FROM stock_movements WHERE id = ?", arguments: [key.rowId]) {
                        let variantId: String = r["variantId"]
                        let previous: Double = r["previousQuantity"]
                        let next: Double = r["newQuantity"]
                        let diff: Double = r["difference"]
                        let reason: String = r["reason"]
                        let source: String = r["source"]
                        let created: Date = r["createdAt"]
                        result["stock_movements", default: []].append([
                            "id": key.rowId, "venue_id": venueId, "variant_id": variantId, "previous_quantity": previous,
                            "new_quantity": next, "difference": diff, "reason": reason, "source": source,
                            "user_id": userId, "created_at": isoString(created)])
                    }
                default: break
                }
            }
            return result
        }
    }

    /// Replaces local data with the server's copy, except rows that still have unsent local edits.
    func applyRemote(products: [[String: Any]], variants: [[String: Any]], inventory: [[String: Any]], movements: [[String: Any]]) throws {
        try writer.write { db in
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON")
            try db.execute(sql: "UPDATE sync_state SET applying = 1")

            var pending = Set<String>()
            for row in try Row.fetchAll(db, sql: "SELECT tbl, rowId FROM sync_outbox") {
                let table: String = row["tbl"]
                let rowId: String = row["rowId"]
                pending.insert(table + "|" + rowId)
            }

            var categoryByName: [String: String] = [:]
            var fallbackCategory: String? = nil
            for row in try Row.fetchAll(db, sql: "SELECT id, name FROM categories ORDER BY name") {
                let id: String = row["id"]
                let name: String = row["name"]
                categoryByName[name] = id
                if fallbackCategory == nil { fallbackCategory = id }
            }

            var knownProducts = Set(try String.fetchAll(db, sql: "SELECT id FROM products"))
            var knownVariants = Set(try String.fetchAll(db, sql: "SELECT id FROM product_variants"))
            let now = Date()

            for item in products {
                guard let id = item["id"] as? String, let name = item["name"] as? String,
                      !pending.contains("products|" + id) else { continue }
                let categoryName = item["category_name"] as? String
                guard let categoryId = (categoryName.flatMap { categoryByName[$0] }) ?? fallbackCategory else { continue }
                let brand = item["brand"] as? String
                let active = (item["is_active"] as? NSNumber)?.boolValue ?? true
                try db.execute(sql: """
                    INSERT INTO products(id, name, brand, categoryId, isActive, createdAt, updatedAt) VALUES(?,?,?,?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, brand = excluded.brand, categoryId = excluded.categoryId,
                        isActive = excluded.isActive, updatedAt = excluded.updatedAt
                    """, arguments: [id, name, brand, categoryId, active, now, parseISO(item["updated_at"] as? String) ?? now])
                knownProducts.insert(id)
            }

            for item in variants {
                guard let id = item["id"] as? String, let productId = item["product_id"] as? String,
                      let name = item["name"] as? String, knownProducts.contains(productId),
                      !pending.contains("product_variants|" + id) else { continue }
                let volume = (item["volume_ml"] as? NSNumber)?.intValue
                let unit = (item["unit_of_measure"] as? String) ?? "unit"
                let active = (item["is_active"] as? NSNumber)?.boolValue ?? true
                try db.execute(sql: """
                    INSERT INTO product_variants(id, productId, name, volumeMl, unitOfMeasure, isActive) VALUES(?,?,?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET productId = excluded.productId, name = excluded.name, volumeMl = excluded.volumeMl,
                        unitOfMeasure = excluded.unitOfMeasure, isActive = excluded.isActive
                    """, arguments: [id, productId, name, volume, unit, active])
                knownVariants.insert(id)
            }

            for item in inventory {
                guard let id = item["id"] as? String, let variantId = item["variant_id"] as? String,
                      let quantity = (item["quantity"] as? NSNumber)?.doubleValue, knownVariants.contains(variantId),
                      !pending.contains("inventory|" + id) else { continue }
                let unit = (item["unit"] as? String) ?? "unit"
                let minimum = (item["minimum_quantity"] as? NSNumber)?.doubleValue
                let counted = parseISO(item["last_counted_at"] as? String)
                try db.execute(sql: """
                    INSERT INTO inventory(id, variantId, locationId, quantity, unit, minimumQuantity, lastCountedAt) VALUES(?,?,?,?,?,?,?)
                    ON CONFLICT(id) DO UPDATE SET quantity = excluded.quantity, unit = excluded.unit,
                        minimumQuantity = excluded.minimumQuantity, lastCountedAt = excluded.lastCountedAt
                    """, arguments: [id, variantId, nil, quantity, unit, minimum, counted])
            }

            for item in movements {
                guard let id = item["id"] as? String, let variantId = item["variant_id"] as? String,
                      knownVariants.contains(variantId),
                      let previous = (item["previous_quantity"] as? NSNumber)?.doubleValue,
                      let next = (item["new_quantity"] as? NSNumber)?.doubleValue,
                      let diff = (item["difference"] as? NSNumber)?.doubleValue,
                      let reason = item["reason"] as? String, let source = item["source"] as? String,
                      let created = parseISO(item["created_at"] as? String) else { continue }
                let user = item["user_id"] as? String
                try db.execute(sql: "INSERT OR IGNORE INTO stock_movements(id, variantId, previousQuantity, newQuantity, difference, reason, source, userId, createdAt) VALUES(?,?,?,?,?,?,?,?,?)",
                               arguments: [id, variantId, previous, next, diff, reason, source, user, created])
            }

            try db.execute(sql: "UPDATE sync_state SET applying = 0")
        }
    }
}
