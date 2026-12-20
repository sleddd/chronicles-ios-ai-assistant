# Smith

Smith is the [Chronicles](https://github.com/sleddd/chronicles) app for iPhone, iPad and Mac. It is a native SwiftUI shell with the Chronicles client inside it: every Chronicles view, feature and style, with Sam, laid out for each device. Chronicles stays the one codebase for views, encryption, sync and Sam; Smith adds what a browser can't do.

## Run it

1. **Start the Chronicles dev server** (in the `chronicles` repo, beside this one): the API must answer on `http://localhost:3001`.
2. **Generate the project:** `xcodegen generate` (install XcodeGen with `brew install xcodegen`).
3. **Open it:** `open Smith.xcodeproj`.
4. **Pick the scheme `Smith`** and a simulator (iPhone or iPad) or **My Mac**, then press **Cmd+R**.

Each build runs `scripts/sync-chronicles-app.sh` first: it builds the Chronicles client (`npm run build:app -w client`) when its sources changed and copies it into the app. Chronicles must sit beside Smith (`../chronicles`), or set `CHRONICLES_DIR`. Node.js is found in Homebrew, `/usr/local/bin`, nvm, Volta or your `PATH`.

**On a real iPhone or iPad**, `localhost` is the phone itself. Point the app at your Mac instead: in Xcode, **Edit Scheme > Run > Arguments**, tick `-ChroniclesServerURL http://192.168.1.10:3001` and change the address to your Mac's (System Settings > Wi-Fi > Details). The Chronicles server must listen on the network for that (not only on `localhost`), and the phone must be on the same network.

> [!CAUTION]
> **Mac builds are always signed** with the team in `project.yml`. An unsigned Mac build overwrites the installed app with one that has lost its entitlements, and the microphone stops working until a signed build replaces it. Never pass `CODE_SIGNING_ALLOWED=NO` for macOS.

## What it does

- **The Chronicles client**, built into the app bundle (never downloaded) and served from `smith://app`. The same scheme handler passes `/api/*` to the Chronicles server, with the server's public key pinned (`ChroniclesServerPins` in `project.yml`, required for https in release builds). Session cookies stay in the native cookie jar.
- **Face ID / Touch ID unlock:** a random device secret in the Keychain behind biometrics (sealed to the Secure Enclave on a Mac built with a Personal Team). Chronicles wraps its key with it.
- **Apple Health** (iPhone and iPad): read only. Smith hands each day's figures to Chronicles, which keeps them as entries in its "Apple Health" topic.
- **Reminders:** Chronicles' due reminders become local notifications, so they arrive with the app closed. Previews stay hidden while the device is locked.
- **On-device speech to text** for dictation and the chat's voice mode. Speech never leaves the device.
- **iPhone:** a native tab bar (Home, Journal, Sam, More), haptics, the share sheet, outside links in Safari.

The bridge between the page and Smith, and the plan, are in [docs/SMITH_REBUILD_PLAN.md](docs/SMITH_REBUILD_PLAN.md). Sam's move into Chronicles is in [docs/SAM_HARNESS_PLAN.md](docs/SAM_HARNESS_PLAN.md).

## Project layout

- `Smith/App`: the app entry point and settings (`ShellConfig`).
- `Smith/Web`: the web view, the `smith://` scheme handler, the `/api` proxy, the content policy and the bridge.
- `Smith/Native`: Face ID / Touch ID (`Biometric`), Apple Health (`Health`), reminders (`Reminders`) and speech (`Speech`).
- `Smith/Views`: the iPhone tab bar and the web view's container.
- `Smith/ChroniclesApp`: the bundled Chronicles client (filled by the build; not in git).
- `Smith/SelfTest`: the self-test page.
- `SmithTests`: unit tests.

## Tests

- **Unit tests:** `xcodebuild test -scheme Smith -destination 'platform=iOS Simulator,name=iPhone 17'` (or Cmd+U in Xcode).
- **Self-test:** launch with `-selftest -selftestExit` (tick them in the scheme's arguments, or `xcrun simctl launch --console-pty <device> com.fastandcurious.smith -selftest -selftestExit`). It checks the secure context, WebCrypto, IndexedDB, the proxy, the content policy and every bridge method, and prints each result with the `[SMITH-SELFTEST]` prefix. It never shows a permission prompt unless launched with `-selftestMic` too.

## Requirements

Xcode 26 on macOS 26, XcodeGen, Node.js, and a Chronicles checkout beside this one. The app runs on iOS 26, iPadOS 26 and macOS 26.
