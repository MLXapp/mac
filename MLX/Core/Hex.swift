import CryptoKit
import Foundation

extension Data {
    // lowercase hex (`hex`) comes from MLXKit (0.12)
    /// base64url without padding, for links.
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

func sha256Hex(_ data: Data) -> String { Data(SHA256.hash(data: data)).hex }
func sha256Hex(_ text: String) -> String { sha256Hex(Data(text.utf8)) }
