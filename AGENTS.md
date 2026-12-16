# AGENTS.md: working on MLX Node with a coding agent

Read this before changing anything. Human contributors: [CONTRIBUTING.md](CONTRIBUTING.md) has the same rules with more context.

## What this is

MLX Node, a macOS menu bar app (Swift, SwiftUI, macOS 14+, Apple Silicon). It runs AI jobs for the MLX network with Apple's MLX (`mlx-swift-lm`), reports the results to mlx.app, and has a native wallet. Version in `project.yml` (`MARKETING_VERSION`). This repository is the public mirror of the shipping source; pull requests are reviewed here and carried into the next release.

## Commands

```sh
brew install xcodegen && xcodegen generate                       # MLX.xcodeproj is generated, never committed
xcodebuild test -project MLX.xcodeproj -scheme MLX -destination 'platform=macOS,arch=arm64' -skipMacroValidation CODE_SIGN_IDENTITY=-
xcodebuild build -project MLX.xcodeproj -scheme MLX -configuration Release -destination 'generic/platform=macOS' -skipMacroValidation CODE_SIGN_IDENTITY=-
swift test --package-path MLXKit
```

No Mac? You can read and edit Swift, but you cannot build or run it. Say so in your pull request; CI (`.github/workflows/build.yml`, macOS runner) is then the build. Never claim a test passed that you didn't run.

## Where things are

| Need | Look in |
|---|---|
| App state, heartbeat, job loop, remote commands | `MLX/Core/AppModel.swift` |
| Requests to mlx.app and their signing | `MLX/Core/API.swift`, `MLX/Core/DeviceKey.swift`, `MLXKit/Sources/MLXKit/Canon.swift` |
| Running a job, the model | `MLX/Core/Worker.swift`, `MLX/Core/CommittedQwen2.swift`, `MLX/Core/Commit.swift` |
| When the Mac may work | `MLX/Core/Policy.swift` |
| What the home screen says and counts | `MLX/Core/MinerStatus.swift`, `HomeStatus.swift`, `LiveCount.swift`, `MLX/UI/MinerHome.swift`, `HomeWallet.swift` |
| Screens and navigation | `MLX/UI/PanelView.swift` (router), `MLX/UI/PanelKit.swift` (shared pieces) |
| Wallet | `MLX/Wallet/NativeWallet.swift` (state, signing), `Ledger.swift` (API), page files |
| Self-update | `MLX/Core/Updater.swift`, `UpdateKit.swift`, `MLXUpdater/` |
| Server data and links | `MLX/Core/Untrusted.swift` (clamps everything from outside) |
| Example data for screenshots | `MLX/Core/SelfTest.swift` (`--selftest-tour`) |
| Tests | `MLXTests/` (pure logic), `MLXKit/Tests/` (key and signing vectors) |

The server's side of the contract: https://docs.mlx.app/node/worker-protocol.

## Hard rules

1. Don't change identifiers: bundle id `app.mlx.mac`, executable `MLX`, scheme `MLX`, `app.mlx.mac.updater`, the device key's location, UserDefaults keys that already exist. They tie a Mac to its identity and its updates.
2. Don't rename or remove fields in requests or replies; the server and older app versions depend on them. Decode new server fields leniently (optional, with a default).
3. Treat everything from the network or a link as untrusted: clamp it with `Untrusted.swift`.
4. Never edit a test vector in `MLXKit/Tests` or `MLXTests` to make a test pass. The vectors come from the web wallet; a mismatch means the Swift is wrong.
5. New defaults apply only to new installs (`Install.isNew`).
6. The app must work offline and after a restart before the network is up.
7. Animate every change of height or position (no jump cuts); respect Reduce Motion.
8. Follow Apple's macOS Human Interface Guidelines: system fonts and controls, one prominent button a page, system Liquid Glass on macOS 26.
9. New visible strings: English, `String(localized:)`, plain words. Leave `Localizable.xcstrings` translations to the maintainers.
10. No secrets, signing material, personal names or machine paths in code, comments or commits.
11. Copy and comments say what the code does. Never promise earnings, returns or prices, and never put a money figure beside what a Mac mines.

## A good pull request

- One change, its reason, and how you tested it (the commands above; for screens, `--selftest-tour` pictures before and after).
- Unit tests for new logic in `MLXTests/` (or `MLXKit/Tests/` for keys and signing).
- No generated files (`MLX.xcodeproj`, `build/`, `.spm/`).
