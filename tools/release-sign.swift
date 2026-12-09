// Release signing for Monitor Pilot updates. Compiled and run by release.sh.
//
//   release-sign keygen         makes a new Ed25519 key, stores it in the login Keychain, prints the public key
//   release-sign pubkey         prints the public key of the stored key
//   release-sign sign <file>    writes <file>.sig (base64 Ed25519 signature)
//   release-sign export         prints the private key, only to pipe it straight into
//                               `gh secret set MP_RELEASE_KEY` so GitHub Actions can sign releases
//
// With MP_RELEASE_KEY set (base64 private key, as in the GitHub secret) the Keychain is not used.
// That is how the Release workflow signs on GitHub's Macs.
//
// The private key never touches the repo. Lose it and existing installs can no longer
// auto-update (they would need one manual install of a build with a new public key).
import CryptoKit
import Foundation

let service = "Monitor Pilot release signing key"
let account = "monitorpilot"

func security(_ args: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    try! p.run()
    p.waitUntilExit()
    let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return (p.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
}

func storedKey() -> Curve25519.Signing.PrivateKey? {
    if let env = ProcessInfo.processInfo.environment["MP_RELEASE_KEY"], !env.isEmpty {
        guard let raw = Data(base64Encoded: env.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
    }
    let (code, text) = security(["find-generic-password", "-a", account, "-s", service, "-w"])
    guard code == 0, let raw = Data(base64Encoded: text) else { return nil }
    return try? Curve25519.Signing.PrivateKey(rawRepresentation: raw)
}

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "keygen":
    if storedKey() != nil { fail("A release key already exists in the Keychain. Refusing to replace it.") }
    let key = Curve25519.Signing.PrivateKey()
    let (code, _) = security(["add-generic-password", "-a", account, "-s", service, "-w", key.rawRepresentation.base64EncodedString()])
    guard code == 0 else { fail("Could not save the key to the Keychain.") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "pubkey":
    guard let key = storedKey() else { fail("No release key in the Keychain. Run: release-sign keygen") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "sign" where args.count == 2:
    guard let key = storedKey() else { fail("No release key in the Keychain. Run: release-sign keygen") }
    let url = URL(fileURLWithPath: args[1])
    guard let data = try? Data(contentsOf: url) else { fail("Can't read \(args[1])") }
    let sig = try! key.signature(for: data)
    guard key.publicKey.isValidSignature(sig, for: data) else { fail("Signature self-check failed") }
    try! (sig.base64EncodedString() + "\n").write(to: URL(fileURLWithPath: args[1] + ".sig"), atomically: true, encoding: .utf8)
    print("Signed \(url.lastPathComponent)")
case "export":
    guard let key = storedKey() else { fail("No release key in the Keychain. Run: release-sign keygen") }
    // Refuse to show the key on a screen: it may only go into a pipe.
    if isatty(STDOUT_FILENO) != 0 { fail("Pipe this into gh: release-sign export | gh secret set MP_RELEASE_KEY --repo hsznzas/monitor-pilot") }
    print(key.rawRepresentation.base64EncodedString())
default:
    fail("usage: release-sign keygen | pubkey | sign <file> | export")
}
