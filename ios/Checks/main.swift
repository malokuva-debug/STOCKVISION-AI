import Foundation

// Run on the build machine, not part of the app: opens what the web version encrypted (vectors.json, made by backend/supabase/tests/private_and_reports.test.ts).
struct Vectors: Decodable { let pub: String, secret: String, password: String, text: String, sealed: String, locked: String, note: String }
func check(_ ok: Bool, _ what: String) { if !ok { print("::error::Encryption: \(what)"); exit(1) } }
let v = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let keys = PrivateText.Keys(pub: v.pub, secret: v.secret)
check(try PrivateText.unseal(v.sealed, with: keys) == v.text, "a text of the web version")
check(PrivateText.unlock(v.locked, password: v.password) == v.secret, "a key locked by the web version")
check(PrivateText.unlock(v.locked, password: v.password + " ") == nil, "a wrong password")
check(try PrivateText.unseal(PrivateText.seal(v.text, to: v.pub), with: keys) == v.text, "an own text")
let mine = PrivateText.newKeys(), code = PrivateText.newCode()
check(mine.pub.count == 88 && Data(base64Encoded: mine.secret)?.count == 32, "a new key")
check((try? PrivateText.unseal(v.sealed, with: mine)) == nil, "a foreign key opens nothing")
check(PrivateText.unlock(try PrivateText.lock(mine.secret, password: PrivateText.plainCode(code)), password: PrivateText.plainCode(code.lowercased())) == mine.secret, "the recovery code")
print("Encryption fits the web version.")
