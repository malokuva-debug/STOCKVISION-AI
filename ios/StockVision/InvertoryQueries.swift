import Foundation
import GRDB

struct InventoryItem: Identifiable, Hashable {
    let id: String            // product variant id
    let productName: String
    let variantName: String
    let quantity: Double?     // nil = no opening stock recorded yet
    let minimumQuantity: Double?
    let lastCountedAt: Date?
    var productId: String?

    var isSetUp: Bool { quantity != nil }
    var isLow: Bool {
        if let quantity = quantity, let minimum = minimumQuantity { return quantity <= minimum }
        return false
    }
}

struct StockMovementItem: Identifiable {
    let id: String
    let productName: String
    let variantName: String
    let previousQuantity: Double
    let newQuantity: Double
    let difference: Double
    let reason: String
    let source: String
    let createdAt: Date
}

extension LocalDatabase {
    /// Every active variant with its latest stock record (if any).
    func inventoryOverview() throws -> [InventoryItem] {
        try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT v.id AS vid, p.id AS pid, p.name AS pname, v.name AS vname,
                       i.quantity AS qty, i.minimumQuantity AS minq, i.lastCountedAt AS counted
                FROM product_variants v
                JOIN products p ON p.id = v.productId
                LEFT JOIN inventory i ON i.id = (
                    SELECT id FROM inventory WHERE variantId = v.id ORDER BY lastCountedAt DESC LIMIT 1)
                WHERE v.isActive = 1 AND p.isActive = 1 AND (p.price IS NOT NULL OR i.id IS NOT NULL)
                ORDER BY p.name COLLATE NOCASE, v.name COLLATE NOCASE
                """)
            return rows.map { row in
                let id: String = row["vid"]
                let productName: String = row["pname"]
                let rawVariant: String = row["vname"]
                let variantName = rawVariant == plainVariantName ? productName : rawVariant
                let quantity: Double? = row["qty"]
                let minimum: Double? = row["minq"]
                let counted: Date? = row["counted"]
                return InventoryItem(id: id, productName: productName, variantName: variantName,
                                     quantity: quantity, minimumQuantity: minimum, lastCountedAt: counted, productId: row["pid"])
            }
        }
    }

    /// Creates opening stock, or manually corrects it. Always writes an audit movement in the same transaction.
    func setStock(variantId: String, quantity: Double, minimum: Double?) throws {
        try writer.write { db in
            let now = Date()
            if let current = try Row.fetchOne(db, sql: "SELECT id, quantity FROM inventory WHERE variantId = ? ORDER BY lastCountedAt DESC LIMIT 1", arguments: [variantId]) {
                let inventoryId: String = current["id"]
                let previous: Double = current["quantity"]
                try db.execute(sql: "UPDATE inventory SET quantity = ?, minimumQuantity = ?, lastCountedAt = ? WHERE id = ?",
                               arguments: [quantity, minimum, now, inventoryId])
                if previous != quantity {
                    try db.execute(sql: "INSERT INTO stock_movements(id, variantId, previousQuantity, newQuantity, difference, reason, source, userId, createdAt) VALUES(?,?,?,?,?,?,?,?,?)",
                                   arguments: [UUID().uuidString, variantId, previous, quantity, quantity - previous, "Manual stock correction", "manual_adjustment", nil, now])
                }
            } else {
                try db.execute(sql: "INSERT INTO inventory(id, variantId, locationId, quantity, unit, minimumQuantity, lastCountedAt) VALUES(?,?,?,?,?,?,?)",
                               arguments: [UUID().uuidString, variantId, nil, quantity, "unit", minimum, now])
                try db.execute(sql: "INSERT INTO stock_movements(id, variantId, previousQuantity, newQuantity, difference, reason, source, userId, createdAt) VALUES(?,?,?,?,?,?,?,?,?)",
                               arguments: [UUID().uuidString, variantId, 0.0, quantity, quantity, "Opening stock", "opening_stock", nil, now])
            }
        }
    }

    func recentMovements(limit: Int) throws -> [StockMovementItem] {
        try writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT m.id AS mid, p.name AS pname, v.name AS vname,
                       m.previousQuantity AS prev, m.newQuantity AS next, m.difference AS diff,
                       m.reason AS reason, m.source AS source, m.createdAt AS created
                FROM stock_movements m
                JOIN product_variants v ON v.id = m.variantId
                JOIN products p ON p.id = v.productId
                ORDER BY m.createdAt DESC
                LIMIT ?
                """, arguments: [limit])
            return rows.map { row in
                let id: String = row["mid"]
                let productName: String = row["pname"]
                let rawVariant: String = row["vname"]
                let variantName = rawVariant == plainVariantName ? productName : rawVariant
                let previous: Double = row["prev"]
                let next: Double = row["next"]
                let diff: Double = row["diff"]
                let reason: String = row["reason"]
                let source: String = row["source"]
                let created: Date = row["created"]
                return StockMovementItem(id: id, productName: productName, variantName: variantName,
                                         previousQuantity: previous, newQuantity: next, difference: diff,
                                         reason: reason, source: source, createdAt: created)
            }
        }
    }
}
