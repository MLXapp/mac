# MLX Node

MLX Node is the Mac menu bar app for [MLX](https://mlx.app), the Apple Silicon Supercomputer: a small miner that puts your Mac to work on AI jobs for the network and mines MLX for the work. Every answer is checked against other Macs.

[Download](https://mlx.app/download) · [Live map](https://world.mlx.app) · [Explorer](https://explorer.mlx.app) · [Docs](https://docs.mlx.app)

This is the source of the app that ships on mlx.app as `MLX-Node-<version>.dmg`, signed with Developer ID and notarized by Apple. **Current version: 0.22.4** (see [WHATS-NEW.txt](WHATS-NEW.txt)). It's published so you can read exactly what runs on your Mac, build it yourself, and help make it better.

Contributing, or pointing a coding agent at this repo? Start with [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md).

## What it does

- **Mines while you let it.** Pause and Start are one button at the top. With "Pause while I use the Mac" on (Settings → Mining), work stops the moment you touch the Mac. Limits cover power, heat, Low Power Mode and hours of the day (`MLX/Core/Policy.swift`).
- **Runs AI jobs with Apple's MLX.** Jobs are language-model prompts, run with greedy decoding through [`mlx-swift-lm`](https://github.com/ml-explore/mlx-swift-lm) on a model from Hugging Face's `mlx-community` (`MLX/Core/Worker.swift`). Each result goes back as a hash of the generated token ids, so answers from different Macs can be compared, plus a commitment to the model's work that the network can ask to open (`MLX/Core/Commit.swift`).
- **Shows what it mined.** The home page shows whether the Mac is mining, tokens a second, the MLX it mined today counting up live, the seat, and the wallet. Rewards are recorded on the public ledger ([explorer](https://explorer.mlx.app)).
- **Has the wallet built in.** MLX, Locked MLX and USDC, Top Up · Swap · Send · Receive, seats, invites and recent activity, natively in the panel (`MLX/Wallet/`).
- **Can't see your files.** The app runs in the App Sandbox with network access, plus Downloads for updates.

## How it works

- **Identity:** a P-256 key created in the Secure Enclave (`MLX/Core/DeviceKey.swift`). The private key can't leave the Mac. Every request carries `x-mlx-device: <key>|<ms>|<sig>`, signed over the canonical JSON of method, path, body hash and time.
- **Wallet:** built on [MLXKit](MLXKit) (keys from the 24 words, canonical signing). The seed is sealed in this Mac's keychain; sending and showing the 24 words ask for Touch ID or the Mac's password.
- **Linking:** the wallet records this Mac on the ledger (`bind_device`) with a request the Mac's key signed.
- **Updates:** when a newer notarized build is available, the installer service (`MLXUpdater/`, an XPC service only MLX Node can reach) mounts the disk image read-only, checks that the app inside is signed by MLX's Developer ID (team `CCKXS9W488`, bundle `app.mlx.mac`) and is newer, then swaps it in with one atomic rename.

The server side (the worker API the app talks to) is documented at [docs.mlx.app/node/worker-protocol](https://docs.mlx.app/node/worker-protocol).

## Build

You need an Apple Silicon Mac with Xcode 26 or later.

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project MLX.xcodeproj -scheme MLX -configuration Release -skipMacroValidation build
```

Local builds are ad-hoc signed. The first time, open the app with right-click → Open. Self-built apps can't update themselves (the updater only accepts builds signed by MLX's Developer ID), and passkeys need MLX's own signing.

Run the unit tests and MLXKit's tests:

```sh
xcodebuild test -project MLX.xcodeproj -scheme MLX -destination 'platform=macOS,arch=arm64' -skipMacroValidation CODE_SIGN_IDENTITY=-
swift test --package-path MLXKit
```

Check the engine on your Mac (signed request to mlx.app, model download, one job on the GPU), or see every screen with example numbers:

```sh
"build/Build/Products/Release/MLX Node.app/Contents/MacOS/MLX" --selftest
"build/Build/Products/Release/MLX Node.app/Contents/MacOS/MLX" --selftest-tour
```

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). Security issues: see [SECURITY.md](SECURITY.md).

Official builds come from MLX's release pipeline, which signs, notarizes and publishes them on [mlx.app/download](https://mlx.app/download). This repository mirrors that source; accepted pull requests are carried into the next release.

## License

Apache License 2.0. See [LICENSE](LICENSE). The MLX and MLX Node names, logo and app icon are trademarks and are not licensed for use in other apps.

MLX is independent and not affiliated with Apple. [Apple's MLX](https://github.com/ml-explore/mlx) is the machine learning framework the app uses.
