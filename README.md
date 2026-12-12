# MLX Node

MLX Node is the Mac menu bar app for [MLX](https://mlx.app): your Mac serves open AI models for the network, and mines MLX for the work. Every answer is checked against other Macs.

[Download](https://mlx.app/download) · [Inference API](https://mlx.app/api) · [The work](https://explorer.mlx.app/work) · [Live map](https://world.mlx.app) · [Docs](https://docs.mlx.app)

This is the source of the app that ships on mlx.app as `MLX-Node-<version>.dmg`, signed with Developer ID and notarized by Apple. It's published so you can read exactly what runs on your Mac, build it yourself, and help make it better.

## What it does

- **Runs only when you let it.** Start and Stop by hand, or after the Mac has been idle for the time you choose. Limits cover power, heat, Low Power Mode and hours of the day (`MLX/Core/Policy.swift`). When you touch the Mac, the job stops and the GPU is free again.
- **Runs AI jobs with Apple's MLX.** Jobs are language-model prompts, run with greedy decoding through [`mlx-swift-lm`](https://github.com/ml-explore/mlx-swift-lm) on models from Hugging Face's `mlx-community` (`MLX/Core/Worker.swift`). Each result goes back as a hash of the generated token ids, so answers from different Macs can be compared; the last jobs and their verdicts show in the panel.
- **Mines for checked work.** The network scores each linked Mac every hour on time available, jobs done and agreement with other Macs. Rewards are recorded on the public ledger ([explorer](https://explorer.mlx.app)).
- **Can't see your files.** The app runs in the App Sandbox with network access only, plus Downloads for updates.

## How it works

- **Identity:** a P-256 key created in the Secure Enclave (`MLX/Core/DeviceKey.swift`). The private key can't leave the Mac. Every request carries the header `x-mlx-device: <key>|<ms>|<sig>`, signed over the canonical JSON of method, path, body hash and time.
- **Wallet:** native in the panel (`MLX/Wallet/`), built on [MLXKit](MLXKit) (keys, canonical signing, the 24 words). The wallet's seed is sealed in this Mac's keychain; sending and showing the words ask for Touch ID or the Mac's password.
- **Linking:** the wallet records this Mac on the ledger (`bind_device`) with a request the Mac's key signed.
- **Updates:** when a newer notarized build is available, the installer service (`MLXUpdater/`, an XPC service only MLX Node can reach) mounts the disk image read-only, checks that the app inside is signed by MLX's Developer ID (team `CCKXS9W488`, bundle `app.mlx.mac`) and is newer, then swaps it in with one atomic rename.

## Build

You need an Apple Silicon Mac with Xcode 26 or later.

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project MLX.xcodeproj -scheme MLX -configuration Release -skipMacroValidation build
```

Local builds are ad-hoc signed. The first time, open the app with right-click → Open. Self-built apps can't update themselves (the updater only accepts builds signed by MLX's Developer ID), and passkeys need MLX's own signing.

Check the engine on your Mac (signed request to mlx.app, model download, one job on the GPU):

```sh
"build/Build/Products/Release/MLX Node.app/Contents/MacOS/MLX" --selftest
```

## Contributing

Issues and pull requests are welcome. Please keep changes small and focused, and run the unit tests (`xcodebuild test -scheme MLX`) before opening a pull request. Security issues: see [SECURITY.md](SECURITY.md).

Official builds come from MLX's release pipeline, which signs, notarizes and publishes them on [mlx.app/download](https://mlx.app/download). This repository mirrors that source.

## License

Apache License 2.0. See [LICENSE](LICENSE). The MLX and MLX Node names, logo and app icon are trademarks and are not licensed for use in other apps.

MLX is independent and not affiliated with Apple. [Apple's MLX](https://github.com/ml-explore/mlx) is the machine learning framework the app uses.
