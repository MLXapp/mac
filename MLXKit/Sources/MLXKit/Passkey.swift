#if os(macOS)
import AppKit
#else
import UIKit
#endif
import AuthenticationServices
import Security

/// The MLX wallet's passkey in our Apple apps (relying party mlx.app, as on wallet.mlx.app and MLX.app on iPhone): its user
/// handle IS the wallet's 32-byte seed, released only after Touch ID or the Mac's password, so signing in with it opens
/// the same keys as the 24 words. Needs the app's `webcredentials:mlx.app` entitlement (Developer ID profile for
/// app.mlx.trade, embedded by CI) and mlx.app's apple-app-site-association naming CCKXS9W488.app.mlx.trade; without
/// the entitlement `available` is false and the app offers only the recovery phrase.
@MainActor
public final class Passkey: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    public enum Problem: LocalizedError {
        case notWallet
        public var errorDescription: String? { "This passkey isn't an MLX wallet." }
    }

    public static let relyingParty = "mlx.app"

    /// Is this build signed with an associated domain for mlx.app? (checked once; a build without the profile isn't)
    public static let available: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let v = SecTaskCopyValueForEntitlement(task, "com.apple.developer.associated-domains" as CFString, nil) as? [String] else { return false }
        return v.contains("webcredentials:\(relyingParty)")
        #else
        return true // iOS apps declare it in their entitlements
        #endif
    }()

    /// Was the user cancelling? (no message for that)
    public static func cancelled(_ error: Error) -> Bool { (error as? ASAuthorizationError)?.code == .canceled }

    private var continuation: CheckedContinuation<ASAuthorization, Error>?
    private var keep: Passkey?

    private static func challenge() -> Data {
        var d = Data(count: 32)
        let ok = d.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) } == errSecSuccess
        return ok ? d : Data(UUID().uuidString.utf8.prefix(32))
    }

    /// The wallet's seed, from a passkey the user picks.
    public static func readSeed() async throws -> Data {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
        let request = provider.createCredentialAssertionRequest(challenge: challenge())
        request.userVerificationPreference = .required
        let auth = try await Passkey().perform(request)
        guard let handle = (auth.credential as? ASAuthorizationPlatformPublicKeyCredentialAssertion)?.userID, handle.count == 32 else { throw Problem.notWallet }
        return handle
    }

    /// Save a passkey for the wallet `name` holding `seed` (the same shape wallet.mlx.app makes: user id = seed).
    public static func create(seed: Data, name: String) async throws {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: relyingParty)
        let request = provider.createCredentialRegistrationRequest(challenge: challenge(), name: name, userID: seed)
        request.userVerificationPreference = .required
        request.displayName = name
        _ = try await Passkey().perform(request)
    }

    private func perform(_ request: ASAuthorizationRequest) async throws -> ASAuthorization {
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        keep = self // alive until the system answers
        defer { keep = nil }
        return try await withCheckedThrowingContinuation { k in
            continuation = k
            controller.performRequests()
        }
    }

    public nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        Task { @MainActor in
            self.continuation?.resume(returning: authorization)
            self.continuation = nil
        }
    }

    public nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        Task { @MainActor in
            self.continuation?.resume(throwing: error)
            self.continuation = nil
        }
    }

    public nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if os(macOS)
            NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
            #else
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
            #endif
        }
    }
}
