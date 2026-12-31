import CryptoKit
import Foundation

// Verify the final bytes with the key embedded in the release app.
let args = CommandLine.arguments
guard args.count == 4,
      let bundle = Bundle(path: URL(fileURLWithPath: args[1]).path),
      let encodedKey = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
      let publicBytes = Data(base64Encoded: encodedKey),
      let signature = Data(base64Encoded: args[3]) else {
  fputs("Expected an app containing SUPublicEDKey, an archive path and a signature.\n", stderr)
  exit(2)
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicBytes)
let archive = try Data(contentsOf: URL(fileURLWithPath: args[2]), options: .mappedIfSafe)
guard key.isValidSignature(signature, for: archive) else {
  fputs("The archive signature does not match the app's Sparkle key.\n", stderr)
  exit(1)
}
