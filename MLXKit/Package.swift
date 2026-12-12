// swift-tools-version:5.9
import PackageDescription

// MLXKit: what every MLX Apple app shares (plan: "MLX Node as the hub", phase 0). Keys from the 24-word phrase, the
// Secure Enclave vault, the wallet shared between MLX Node and MLX Trader, passkeys, mlx.app's canonical JSON, signed
// transactions and signed requests. Vectors come from mlx.app's own TypeScript and the libraries wallets use.
let package = Package(
    name: "MLXKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "MLXKit", targets: ["MLXKit"])],
    dependencies: [
        // secp256k1 for the EVM keys (bitcoin-core/libsecp256k1 0.7.1 inside; RFC 6979, low-S). Same pin as the apps.
        .package(url: "https://github.com/21-DOT-DEV/swift-secp256k1", exact: "0.24.0"),
    ],
    targets: [
        .target(
            name: "MLXKit",
            dependencies: [.product(name: "P256K", package: "swift-secp256k1")],
            resources: [.copy("Resources/bip39-english.txt")]
        ),
        .testTarget(name: "MLXKitTests", dependencies: ["MLXKit"]),
    ]
)
