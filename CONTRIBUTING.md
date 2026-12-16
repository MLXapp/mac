# Contributing to MLX Node

Thanks for helping. This file is for people; [AGENTS.md](AGENTS.md) says the same things in the order a coding agent needs them.

## How this repository works

- This is the **public source of MLX Node**, refreshed from MLX's release pipeline with every release. The app on [mlx.app/download](https://mlx.app/download) is built from the same code, then signed and notarized by MLX.
- Pull requests are reviewed here. An accepted change is carried into the release pipeline and ships in the next version; the next refresh of this repository then contains it. Your commit may arrive squashed or reworded, with credit in the pull request.
- `main` is always the source of the latest public release (the version in `project.yml`).

## Before you start

- For anything bigger than a fix, open an issue first and say what you want to change and why. Behaviour that touches money, keys, mining rules or the server contract is decided with the maintainers before code is written.
- Keep changes small and focused: one fix or one feature a pull request.

## Set up

You need an Apple Silicon Mac, macOS 14 or later and Xcode 26 or later.

```sh
brew install xcodegen
xcodegen generate          # writes MLX.xcodeproj from project.yml (not committed)
open MLX.xcodeproj
```

Run the tests before you push:

```sh
xcodebuild test -project MLX.xcodeproj -scheme MLX -destination 'platform=macOS,arch=arm64' -skipMacroValidation CODE_SIGN_IDENTITY=-
swift test --package-path MLXKit
```

CI (`.github/workflows/build.yml`) runs the same on every pull request and builds the Release app.

To work against a local copy of the server: `defaults write app.mlx.mac apiBase http://localhost:3031` (remove with `defaults delete app.mlx.mac apiBase`).

## Code layout

```
project.yml              XcodeGen project: version, targets, entitlements
WHATS-NEW.txt            the notes shown with an update
MLX/App/                 the app: menu bar item, the panel (one popover, no other windows), mlx:// links
MLX/Core/                logic without UI: AppModel (state, heartbeat, job loop), API (signed client),
                         DeviceKey, Worker (runs a job), Commit + CommittedQwen2 (work commitments),
                         Policy (when the Mac may work), MinerStatus/HomeStatus/LiveCount (what the home shows),
                         Updater/UpdateKit, Untrusted (clamps for server data and links), SelfTest
MLX/UI/                  SwiftUI screens: PanelView (router), HomeView/MinerHome/HomeWallet, MinerPages,
                         OnboardingView, SettingsView, InboxView …; PanelKit holds shared pieces
MLX/Wallet/              the native wallet: NativeWallet (state, signing), Ledger (public API client), pages
MLX/Localizable.xcstrings every visible string, 31 languages
MLXUpdater/              the unsandboxed XPC service that checks and swaps in an update
MLXTests/                unit tests for the pure logic
MLXKit/                  Swift package: keys, canonical JSON, signing, Base58, the sealed vault
DiskImage/               the disk image's layout
```

## Rules that keep Macs working

- **Never change these:** bundle id `app.mlx.mac`, executable name `MLX`, scheme `MLX`, the updater's id `app.mlx.mac.updater`, the device key's location. Changing them breaks updates, passkeys or a Mac's identity on the network.
- **The server contract moves in step.** A field the app sends or reads is a field mlx.app accepts and returns ([worker protocol](https://docs.mlx.app/node/worker-protocol)). Don't rename or drop fields; propose additions in an issue.
- **Everything from the server or a link is untrusted.** Clamp numbers and validate links through `Untrusted.swift`.
- **MLXKit must give the same keys as the browser and the iPhone app.** Its tests check vectors made by the web wallet; never change a vector to make a test pass.
- **New defaults apply to new installs only** (`Install.isNew`); Macs set up before keep what they had.
- **The app works offline** and after a restart before Wi-Fi; never assume the first request succeeds.
- **Nothing moves with a jump.** Every change of height or position is animated, and Reduce Motion is respected.

## Design

Follow Apple's Human Interface Guidelines for macOS: system type sizes, system controls, one prominent button a page, Liquid Glass through the system on macOS 26 (never painted by hand). Screens are reviewed with `--selftest-tour`, which draws each screen with example numbers; attach before and after pictures to a pull request that changes a screen.

## Strings

Write new visible text in English with `String(localized:)`, in plain words. The maintainers add the other 30 languages before release, so you don't need to edit `Localizable.xcstrings` by hand.

## Writing about MLX

In code comments, strings and pull requests: say what the code does. Don't promise returns, prices or earnings, and don't put a money figure next to what a Mac mines.

## Commits and pull requests

- Write the commit subject as what changed, in plain words ("Home: mined today keeps counting after a pause").
- In the pull request: what and why, how you tested it (the commands above, plus screenshots for screens), and anything you're unsure of.
- By sending a pull request you agree that your contribution is licensed under the Apache License 2.0, like the rest of the project.

## Security

Never open a public issue for a vulnerability: see [SECURITY.md](SECURITY.md).
