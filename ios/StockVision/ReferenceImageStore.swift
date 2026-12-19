import Foundation
import CryptoKit
import UIKit

enum ReferenceImageStore {
    static func safeURL(relativePath: String, documentsDirectory: URL) throws -> URL {
        guard relativePath.hasPrefix("ReferenceImages/"), !relativePath.contains("..") else { throw NSError(domain:"StockVision.Image",code:3) }
        let root = documentsDirectory.standardizedFileURL
        let url = root.appendingPathComponent(relativePath).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { throw NSError(domain:"StockVision.Image",code:4) }
        return url
    }
    static func delete(relativePath: String, documentsDirectory: URL) throws {
        let url = try safeURL(relativePath:relativePath,documentsDirectory:documentsDirectory)
        if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
    }
    static func save(_ data: Data, variantId: String) throws -> (path: String, sha256: String) {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0, data.count <= 20 * 1024 * 1024, image.size.width <= 12000, image.size.height <= 12000 else { throw NSError(domain:"StockVision.Image",code:1) }
        let docs = try FileManager.default.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let folder = docs.appendingPathComponent("ReferenceImages/" + variantId, isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        guard let normalized = image.jpegData(compressionQuality:0.9) else { throw NSError(domain:"StockVision.Image",code:2) }
        let filename = UUID().uuidString + ".jpg", url = folder.appendingPathComponent(filename)
        try normalized.write(to:url,options:[.atomic,.completeFileProtection])
        let hash = SHA256.hash(data:normalized).map { String(format:"%02x",$0) }.joined()
        return ("ReferenceImages/" + variantId + "/" + filename,hash)
    }
}
