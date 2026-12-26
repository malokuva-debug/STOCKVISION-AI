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

    /// Current local rows for every pending outbox key, shaped for the Supabase tables
    /// (products / product_variants / location_products / inventory_events).
    func syncPayload(keys: [SyncOutboxKey], locationId: String, ownerId: String) throws -> [String: [[String: Any]]] {
        try writer.read { db in
            var result: [String: [[String: Any]]] = [:]
            var venueRows = Set<String>()        // variants whose price / minimum at this venue must be sent, once each
            for key in keys {
                switch key.table {
                case "products":
                    if let r = try Row.fetchOne(db, sql: "SELECT p.name, p.brand, p.isActive, c.name AS categoryName FROM products p LEFT JOIN categories c ON c.id = p.categoryId WHERE p.id = ?", arguments: [key.rowId]) {
                        let name: String = r["name"]
                        let brand: String? = r["brand"]
                        let active: Bool = r["isActive"]
                        let category: String? = r["categoryName"]
                        result["products", default: []].append([
                            "id": key.rowId, "owner_id": ownerId, "location_id": locationId, "name": name, "brand": orNull(brand),
                            "category": orNull(category), "is_active": active])
                        venueRows.formUnion(try String.fetchAll(db, sql: "SELECT id FROM product_variants WHERE productId = ? AND isActive = 1", arguments: [key.rowId]))
                    }
                case "product_variants":
                    if let r = try Row.fetchOne(db, sql: "SELECT productId, name, volumeMl, unitOfMeasure, isActive FROM product_variants WHERE id = ?", arguments: [key.rowId]) {
                        let productId: String = r["productId"]
                        let name: String = r["name"]
                        let volume: Int? = r["volumeMl"]
                        let unit: String = r["unitOfMeasure"]
                        let active: Bool = r["isActive"]
                        result["product_variants", default: []].append([
                            "id": key.rowId, "owner_id": ownerId, "product_id": productId, "name": name,
                            "volume_ml": orNull(volume), "unit_of_measure": unit, "is_active": active])
                    }
                case "inventory":
                    // Quantity travels as ledger events (see stock_movements); the inventory row only carries the minimum.
                    if let variantId = try String.fetchOne(db, sql: "SELECT variantId FROM inventory WHERE id = ?", arguments: [key.rowId]) { venueRows.insert(variantId) }
                case "stock_movements":
                    if let r = try Row.fetchOne(db, sql: "SELECT m.variantId, m.previousQuantity, m.newQuantity, m.difference, m.reason, m.source, m.createdAt, v.productId FROM stock_movements m JOIN product_variants v ON v.id = m.variantId WHERE m.id = ?", arguments: [key.rowId]) {
                        let variantId: String = r["variantId"]
                        let productId: String = r["productId"]
                        let previous: Double = r["previousQuantity"]
                        let next: Double = r["newQuantity"]
                        let diff: Double = r["difference"]
                        let reason: String = r["reason"]
                        let source: String = r["source"]
                        let created: Date = r["createdAt"]
                        // previous/new quantity and the reason are kept in the note so other devices can show the same history.
                        let noteObject: [String: Any] = ["previous": previous, "new": next, "reason": reason, "source": source]
                        let note = (try? JSONSerialization.data(withJSONObject: noteObject)).flatMap { String(data: $0, encoding: .utf8) }
                        result["inventory_events", default: []].append([
                            "id": key.rowId, "owner_id": ownerId, "location_id": locationId,
                            "product_id": productId, "variant_id": variantId,
                            "event_type": "adjustment", "quantity": diff,
                            "occurred_at": isoString(created),
                            "verification_status": "confirmed", "confirmed_by_owner": ownerId,
                            "note": orNull(note)])
                    }
                default: break
                }
            }
            for variantId in venueRows {
                guard let r = try Row.fetchOne(db, sql: """
                    SELECT v.productId, p.price, (SELECT minimumQuantity FROM inventory WHERE variantId = v.id ORDER BY lastCountedAt DESC LIMIT 1) AS minimum
                    FROM product_variants v JOIN products p ON p.id = v.productId WHERE v.id = ?
                    """, arguments: [variantId]) else { continue }
                let productId: String = r["productId"]
                let price: Double? = r["price"]
                let minimum: Double? = r["minimum"]
                result["location_products", default: []].append([
                    "owner_id": ownerId, "location_id": locationId, "product_id": productId, "variant_id": variantId,
                    "min_stock": minimum ?? 0, "selling_price": orNull(price), "is_active": true])
            }
            return result
        }
    }

    /// Replaces local data with the server's copy, except rows that still have unsent local edits.
    func applyRemote(products: [[String: Any]], variants: [[String: Any]], inventory: [[String: Any]], movements: [[String: Any]], prices: [[String: Any]] = []) throws {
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

            // The server writes ids in lower case, older versions of this app in upper case. Without this the same row would come back as a second one.
            func localIds(_ table: String) throws -> [String: String] {
                Dictionary(try String.fetchAll(db, sql: "SELECT id FROM \(table)").map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            }
            let productIds = try localIds("products"), variantIds = try localIds("product_variants"), movementIds = try localIds("stock_movements")
            func localProduct(_ value: Any?) -> String? { (value as? String).map { productIds[$0.lowercased()] ?? $0 } }
            func localVariant(_ value: Any?) -> String? { (value as? String).map { variantIds[$0.lowercased()] ?? $0 } }

            for item in products {
                guard let id = localProduct(item["id"]), let name = item["name"] as? String,
                      !pending.contains("products|" + id) else { continue }
                let categoryName = item["category"] as? String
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
            // the server knows nothing about it here: it belongs to another venue
            let here = Set(products.compactMap { localProduct($0["id"]) })
            for id in knownProducts where !here.contains(id) && !pending.contains("products|" + id) { try db.execute(sql: "UPDATE products SET isActive = 0 WHERE id = ? AND isActive = 1", arguments: [id]) }

            for item in variants {
                guard let id = localVariant(item["id"]), let productId = localProduct(item["product_id"]),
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

            var priced = Set<String>()       // one price per product: the first variant that has one
            for item in prices {
                guard let id = localProduct(item["product_id"]), let price = (item["selling_price"] as? NSNumber)?.doubleValue,
                      !pending.contains("products|" + id), priced.insert(id).inserted else { continue }
                try db.execute(sql: "UPDATE products SET price = ? WHERE id = ?", arguments: [price, id])
            }

            // Server stock comes from the `inventory` view (one row per variant at this location).
            for item in inventory {
                guard let variantId = localVariant(item["variant_id"]),
                      let quantity = (item["quantity"] as? NSNumber)?.doubleValue,
                      knownVariants.contains(variantId) else { continue }
                let unit = (item["unit"] as? String) ?? "unit"
                var minimum = (item["minimum_quantity"] as? NSNumber)?.doubleValue
                if minimum == 0 { minimum = nil }
                let counted = parseISO(item["updated_at"] as? String)
                if let existing = try String.fetchOne(db, sql: "SELECT id FROM inventory WHERE variantId = ? ORDER BY lastCountedAt DESC LIMIT 1", arguments: [variantId]) {
                    if pending.contains("inventory|" + existing) { continue }
                    try db.execute(sql: "UPDATE inventory SET quantity = ?, unit = ?, minimumQuantity = ? WHERE id = ?",
                                   arguments: [quantity, unit, minimum, existing])
                } else {
                    try db.execute(sql: "INSERT INTO inventory(id, variantId, locationId, quantity, unit, minimumQuantity, lastCountedAt) VALUES(?,?,?,?,?,?,?)",
                                   arguments: [variantId, variantId, nil, quantity, unit, minimum, counted])
                }
            }

            // Movements come from confirmed `adjustment` ledger events. Only events written by this app
            // (they carry previous/new quantity in the note) are shown as history.
            for item in movements {
                guard let id = item["id"] as? String, movementIds[id.lowercased()] == nil, let variantId = localVariant(item["variant_id"]),
                      knownVariants.contains(variantId),
                      let diff = (item["quantity"] as? NSNumber)?.doubleValue,
                      let created = parseISO(item["occurred_at"] as? String),
                      let noteText = item["note"] as? String,
                      let noteData = noteText.data(using: .utf8),
                      let note = (try? JSONSerialization.jsonObject(with: noteData)) as? [String: Any],
                      let previous = (note["previous"] as? NSNumber)?.doubleValue,
                      let next = (note["new"] as? NSNumber)?.doubleValue,
                      let reason = note["reason"] as? String, let source = note["source"] as? String else { continue }
                let user = item["confirmed_by_owner"] as? String
                try db.execute(sql: "INSERT OR IGNORE INTO stock_movements(id, variantId, previousQuantity, newQuantity, difference, reason, source, userId, createdAt) VALUES(?,?,?,?,?,?,?,?,?)",
                               arguments: [id, variantId, previous, next, diff, reason, source, user, created])
            }

            try db.execute(sql: "UPDATE sync_state SET applying = 0")
        }
    }
}
