# Smith

<img src="docs/screenshots/app-icon.png" alt="Smith's app icon: Sam's Familiar Shaped avatar" width="120">

Smith is the [Chronicles](https://github.com/sleddd/chronicles) app for iPhone, iPad and Mac. It is a native shell with the Chronicles client inside it: every Chronicles view, feature and style, with Sam, laid out for each device. Chronicles stays the one codebase for views, encryption, sync and Sam; Smith adds what a browser can't do.

| iPhone | iPad |
|---|---|
| <img src="docs/screenshots/iphone-sign-in.png" alt="Smith on iPhone: the Chronicles sign-in page above the native tab bar, with Sam's avatar as the Sam tab" width="260"> | <img src="docs/screenshots/ipad-sign-in.png" alt="Smith on iPad: the Chronicles sign-in page above the native tab bar" width="420"> |

The screenshots are from the simulators, signed out. The Mac shows Chronicles' desktop layout in a window.

## What changed in the rebuild (December 2026)

Smith used to be its own SwiftUI app with its own assistant. It was rebuilt as the Chronicles app:

- **The old app is gone:** its screens, its assistant engine and the `SmithCore` package (about 92,000 lines down to under 5,000). Sam now lives in Chronicles.
- **Every Chronicles page is in the app**, bundled with it, on iPhone, iPad and Mac.
- **Native features** reach the pages through one bridge: Face ID / Touch ID unlock, Apple Health, reminders as notifications, on-device speech, native playback of spoken replies, haptics, sharing.
- **The app icon** is Sam's Familiar · Shaped avatar.

## Run it

1. **Generate the project:** `xcodegen generate` (install XcodeGen with `brew install xcodegen`).
2. **Open it:** `open Smith.xcodeproj`.
3. **Pick the scheme `Smith`** and a simulator (iPhone or iPad) or **My Mac**, then press **Cmd+R**.

Each build runs `scripts/sync-chronicles-app.sh` first: it builds the Chronicles client (`npm run build:app -w client`) when its sources changed and copies it into the app. Chronicles must sit beside Smith (`../chronicles`), or set `CHRONICLES_DIR`. Node.js is found in Homebrew, `/usr/local/bin`, nvm, Volta or your `PATH`.

Every build, on a sideloaded iPhone or iPad, the simulator and the Mac, talks to the live Chronicles server, `https://mydailychronicles.com`, with its key pinned. Never expose the local dev server to the network for device testing.

The app carries its own copy of the Chronicles pages, so a page change shows after the next build. The server's side (its routes) comes from whatever is deployed: pushing Chronicles' `rebuild` branch deploys it.

> [!CAUTION]
> **Mac builds are always signed** with the team in `project.yml`. An unsigned Mac build overwrites the installed app with one that has lost its entitlements, and the microphone stops working until a signed build replaces it. Never pass `CODE_SIGNING_ALLOWED=NO` for macOS.

## What it does

- **The Chronicles client**, built into the app bundle (never downloaded) and served from `smith://app`. The same scheme handler passes `/api/*` to the Chronicles server, with the server's public key pinned (`ChroniclesServerPins` in `project.yml`, required for https in release builds). Session cookies stay in the native cookie jar.
- **Face ID / Touch ID unlock:** a random device secret in the Keychain behind biometrics (sealed to the Secure Enclave on a Mac built with a Personal Team). Chronicles wraps its key with it.
- **Apple Health** (iPhone and iPad): read only. Smith hands each day's figures to Chronicles, which keeps them as entries in its "Apple Health" topic. Connect it in Chronicles under Health → Apple Health, or Settings → Features.
- **Reminders:** Chronicles' due reminders become local notifications, so they arrive with the app closed. Previews stay hidden while the device is locked. iOS is asked for permission only when the person taps Allow (Settings → Features → Reminders as notifications).
- **On-device speech to text** for dictation and the chat's Audio first mode. Speech never leaves the device: a language without on-device recognition isn't recorded.
- **Listening in the chat** (Audio first): opening the chat from Sam's avatar starts listening. The words show in the message box as they are said, a 2-second pause sends, and listening carries on after Sam's reply. It is always shown (rings around the avatar, a filled microphone button, a line over the message box), and a tap on the avatar or the microphone turns it off.
- **Spoken replies are played natively**, so they are heard where the web view has no Web Audio (as under Lockdown Mode) and with the silent switch on.
- **iPhone and iPad:** a native tab bar in Chronicles' colours, shown once signed in: Home, Journal, a circled plus for a new entry, Sam and More. The Sam tab is Sam's own avatar, animated: tapping it opens the chat and listens, its rings show while he listens, and tapping again turns listening off. Sam isn't in the top bar inside the app; his settings are under More; haptics, the share sheet, outside links in Safari. The Mac keeps Chronicles' desktop layout, with no tab bar.

The bridge between the page and Smith, and the plan, are in [docs/SMITH_REBUILD_PLAN.md](docs/SMITH_REBUILD_PLAN.md). Sam's move into Chronicles is in [docs/SAM_HARNESS_PLAN.md](docs/SAM_HARNESS_PLAN.md).

## Project layout

- `Smith/App`: the app entry point and settings (`ShellConfig`). iPhone and iPad run on UIKit's app delegate with the web view in a plain view controller (hosted inside SwiftUI, the app crashed on a tap after typing); the Mac is a SwiftUI app.
- `Smith/Web`: the web view, the `smith://` scheme handler, the `/api` proxy, the content policy and the bridge.
- `Smith/Native`: Face ID / Touch ID (`Biometric`), Apple Health (`Health`), reminders (`Reminders`), speech (`Speech`) and playback of spoken replies (`Audio`).
- `Smith/Views`: the iPhone and iPad screen (`ShellViewController`), the tab bar (`PhoneTabBar`, on iPhone and iPad) and the Mac's web view container.
- `Smith/ChroniclesApp`: the bundled Chronicles client (filled by the build; not in git).
- `Smith/SelfTest`: the self-test page.
- `SmithTests`: unit tests.
- `SmithUITests`: UI tests that drive the app as a person would (typing and tapping Sign in).
- `scripts`: bundling the Chronicles client (`sync-chronicles-app.sh`) and drawing the app icon (`make-app-icon.swift`).

## Tests

- **Unit tests:** `xcodebuild test -scheme Smith -destination 'platform=iOS Simulator,name=iPhone 17'` (or Cmd+U in Xcode).
- **UI tests:** `xcodebuild test -scheme SmithUITests -destination 'platform=iOS Simulator,name=iPhone 17'`. They type into the sign-in page and tap Sign in against an address that doesn't exist, so no account and no real server is used.
- **Self-test:** launch with `-selftest -selftestExit` (tick them in the scheme's arguments, or `xcrun simctl launch --console-pty <device> com.fastandcurious.smith -selftest -selftestExit`). It checks the secure context, WebCrypto, IndexedDB, Web Audio, the proxy, the content policy and every bridge method, and prints each result with the `[SMITH-SELFTEST]` prefix. It never shows a permission prompt unless launched with `-selftestMic` too.

## Requirements

Xcode 26 on macOS 26, XcodeGen, Node.js, and a Chronicles checkout beside this one. The app runs on iOS 26, iPadOS 26 and macOS 26.
