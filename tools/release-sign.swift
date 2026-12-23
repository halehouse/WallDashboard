// Release signing for Wall Dashboard updates (Ed25519, Apple CryptoKit).
//   swift tools/release-sign.swift keygen        make the private key (once) and print the public key
//   swift tools/release-sign.swift public        print the public key
//   swift tools/release-sign.swift sign FILE     print FILE's signature (base64)
//   swift tools/release-sign.swift verify FILE SIG PUBLICKEY
// The private key lives at ~/.walldashboard-release-key, never in the repo. Back it up (it's one line of text):
// without it you can't publish updates that installed copies will accept.
import CryptoKit
import Foundation

let keyFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".walldashboard-release-key")
let args = CommandLine.arguments.dropFirst()

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

func loadKey() -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOf: keyFile, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    else { fail("No signing key at \(keyFile.path). Run: swift tools/release-sign.swift keygen") }
    return key
}

switch args.first {
case "keygen":
    if FileManager.default.fileExists(atPath: keyFile.path) { fail("A key already exists at \(keyFile.path); not replacing it.") }
    let key = Curve25519.Signing.PrivateKey()
    try! Data(key.rawRepresentation.base64EncodedString().utf8).write(to: keyFile, options: .atomic)
    try! FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    print(loadKey().publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let path = args.dropFirst().first, let data = FileManager.default.contents(atPath: path) else { fail("sign FILE") }
    print(try! loadKey().signature(for: data).base64EncodedString())
case "verify":
    let a = Array(args.dropFirst())
    guard a.count == 3, let data = FileManager.default.contents(atPath: a[0]),
          let sig = Data(base64Encoded: a[1]), let pk = Data(base64Encoded: a[2]),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pk) else { fail("verify FILE SIG PUBLICKEY") }
    if key.isValidSignature(sig, for: data) { print("good") } else { fail("BAD signature") }
default:
    fail("usage: keygen | public | sign FILE | verify FILE SIG PUBLICKEY")
}
