import CommonCrypto
import CryptoKit
import Foundation

/// Encryption of personal data. Exactly the formats of web/js/vault.js and _shared/seal.ts, so app, web version and server fit together:
/// "enc1:" base64(one-time public key 65 | nonce 12 | AES-256-GCM text and tag), key = HKDF-SHA256(ECDH P-256, salt: both public keys, info "gastrosmart-enc1")
/// "pw1:"  base64(salt 16 | nonce 12 | AES-256-GCM private key and tag), key = PBKDF2-SHA256(password, 600 000 rounds)
/// Uses nothing else of the app: the build checks it against fixed values with ios/Checks/main.swift.
enum PrivateText {
    struct Keys: Codable, Equatable { let pub: String; let secret: String }
    enum Problem: Error { case format }

    static func isSealed(_ text: String) -> Bool { text.hasPrefix("enc1:") }

    static func seal(_ text: String, to pub: String) throws -> String {
        let to = try P256.KeyAgreement.PublicKey(x963Representation: bytes(pub)), once = P256.KeyAgreement.PrivateKey(), mine = once.publicKey.x963Representation
        let key = textKey(try once.sharedSecretFromKeyAgreement(with: to), salt: mine + to.x963Representation)
        guard let box = try AES.GCM.seal(Data(text.utf8), using: key).combined else { throw Problem.format }
        return "enc1:" + (mine + box).base64EncodedString()
    }
    static func unseal(_ text: String, with keys: Keys) throws -> String {
        let all = try bytes(String(text.dropFirst(5)))
        guard all.count > 93 else { throw Problem.format }
        let from = Data(all.prefix(65)), mine = try P256.KeyAgreement.PrivateKey(rawRepresentation: bytes(keys.secret))
        let key = textKey(try mine.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: from)), salt: from + mine.publicKey.x963Representation)
        guard let plain = String(data: try AES.GCM.open(AES.GCM.SealedBox(combined: Data(all.dropFirst(65))), using: key), encoding: .utf8) else { throw Problem.format }
        return plain
    }
    private static func textKey(_ secret: SharedSecret, salt: Data) -> SymmetricKey { secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("gastrosmart-enc1".utf8), outputByteCount: 32) }

    static func lock(_ secret: String, password: String) throws -> String {
        var salt = Data(count: 16)
        guard salt.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }) == errSecSuccess, let box = try AES.GCM.seal(bytes(secret), using: passwordKey(password, salt)).combined else { throw Problem.format }
        return "pw1:" + (salt + box).base64EncodedString()
    }
    /// nil when the password is not the right one.
    static func unlock(_ locked: String, password: String) -> String? {
        guard let all = Data(base64Encoded: String(locked.dropFirst(4))), all.count > 44, let key = try? passwordKey(password, Data(all.prefix(16))), let box = try? AES.GCM.SealedBox(combined: Data(all.dropFirst(16))) else { return nil }
        return (try? AES.GCM.open(box, using: key))?.base64EncodedString()
    }
    private static func passwordKey(_ password: String, _ salt: Data) throws -> SymmetricKey {
        let secret = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }, saltBytes = [UInt8](salt)
        var out = [UInt8](repeating: 0, count: 32)
        guard CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.count, saltBytes, saltBytes.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &out, 32) == Int32(kCCSuccess) else { throw Problem.format }
        return SymmetricKey(data: out)
    }

    static func newKeys() -> Keys { let k = P256.KeyAgreement.PrivateKey(); return Keys(pub: k.publicKey.x963Representation.base64EncodedString(), secret: k.rawRepresentation.base64EncodedString()) }
    /// 24 characters without look-alikes: 120 bits.
    static func newCode() -> String {
        let abc = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")
        return (0..<6).map { _ in String((0..<4).map { _ in abc.randomElement()! }) }.joined(separator: "-")          // the system's secure random numbers
    }
    static func plainCode(_ code: String) -> String { String(code.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }) }
    private static func bytes(_ base64: String) throws -> Data { guard let d = Data(base64Encoded: base64) else { throw Problem.format }; return d }
}
