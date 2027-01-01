import Foundation
import LocalAuthentication

// Only a local maintainer can request a new manifest. There is no model-facing tool API.
guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "manifest",
      CommandLine.arguments[2].range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
      isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else { exit(77) }
let context = LAContext()
context.touchIDAuthenticationAllowableReuseDuration = 0
guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { exit(77) }
let fingerprint = String(CommandLine.arguments[2].prefix(16))
context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Autorizar la nueva versión del piloto de voz con huella " + fingerprint) { success, _ in
    exit(success ? 0 : 77)
}
dispatchMain()
