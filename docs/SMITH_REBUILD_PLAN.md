# Smith rebuild: Chronicles on iPhone, iPad and Mac

Decided 19 December 2026.

## Goal
Smith becomes the Chronicles app for iPhone, iPad and Mac: every Chronicles view, feature and style, with Sam, laid out for each device. It is a native shell with the Chronicles client inside it. Native SwiftUI screens replace web ones gradually, over time, starting with whichever ones feel least native.

## What the app is
- **A native app (iOS for iPhone and iPad, plus macOS) with one WKWebView** that runs the Chronicles client. iPhone and iPad host the web view in UIKit (a plain view controller); hosted inside SwiftUI, the app crashed in UIKit on a tap after typing. The Mac is a SwiftUI app. The client is built into the app bundle, never downloaded, so the code is signed with the app and can't change underneath it. This also keeps Smith within App Store rules 2.5.2 and 4.2.
- **The client is served from a custom scheme** (for example `smith://app/`) by a `WKURLSchemeHandler`. The same handler proxies `/api/*` to the Chronicles server through URLSession, with the server's public key pinned. Because of that, the client is same-origin with its API and needs no CORS changes:
  - Chronicles' session cookie, CSRF header and CSP work as they do on the web.
  - Cookies live in the native jar and never reach JavaScript.
- **Chronicles stays the one codebase** for views, styles, encryption, settings, re-encrypting, sync and Sam. Smith adds only what a browser can't do.
- **Layouts:** iPhone gets Chronicles' phone layout with a native tab bar. iPad and Mac get Chronicles' tablet and desktop layouts.

## Native features (Smith)
1. **Face ID / Touch ID unlock.** A device secret is kept in the Keychain behind biometrics. Chronicles wraps the master key with it the way a passkey wrap works, so unlocking takes a touch instead of the password. The key never leaves the device, and the wrap is kept only on that device.
2. **Apple Health (iPhone and iPad; HealthKit does not run on Mac).**
   - Smith reads HealthKit (read-only) and hands each day's figures to Chronicles over the bridge.
   - Chronicles writes them as stat-card entries in an **"Apple Health" topic**: one entry per day, updated in place. The sync only updates the database.
   - Chronicles' health view and reports, on every platform, read that topic's entries.
   - It never writes or creates wellness cards.
3. **Reminders.**
   - Chronicles works out what's due on the device (its `dueReminders`: doses, exercise sessions, events and meetings, bills, tasks, plus reminders with a day). It hands Smith the schedule.
   - Smith schedules them as local notifications, so they arrive with the app closed. Each sync replaces the whole set; iOS keeps at most 64 waiting.
   - Previews stay hidden while the phone is locked.
4. **Voice.** On-device speech-to-text for the chat's Audio first mode, through the bridge, since WKWebView has no Web Speech API. Spoken replies keep using Chronicles' own speech (device voices and ElevenLabs); the microphone works in WKWebView.
5. **Platform touches.** A native tab bar on iPhone, haptics, the share sheet, outside links opened in Safari, and a launch screen.

Removed: Smith's own assistant engine (SmithBrain, the SmithCore conversation engine, memory, guidance, identity, linguistic, persona, briefing, concerns, safety), every SwiftUI screen and component of the old design, weather, the request log, the importer, and on-device emotion reading. Sam lives in Chronicles.

## The bridge (one contract both sides build to)
JavaScript calls `window.webkit.messageHandlers.smith.postMessage({ id, method, params })`. Smith answers with `window.__smithReply(id, { result } | { error })`. Smith sends events with `window.__smithEvent(name, payload)`. Chronicles uses the bridge only when `window.smithNative` is present, which Smith injects at document start with `{ platform: 'ios' | 'ipados' | 'macos', version, features: [...] }`; in a browser everything behaves as now.

| Method | Params → result |
|---|---|
| `biometric.status` | → `{ available, kind: 'faceID' \| 'touchID' \| 'none', enrolled }` |
| `biometric.saveSecret` / `biometric.readSecret` / `biometric.clear` | `{}` → `{ secret: base64 }` (32 random bytes made by Smith, behind biometrics) |
| `health.status` / `health.authorize` | → `{ available, authorized }` |
| `health.readDays` | `{ from, to }` (yyyy-mm-dd, inclusive, local days) → `[{ date, steps?, sleepMinutes?, bedTime?, wakeTime?, waterMl?, activeEnergyKcal?, workouts?: [{ kind, name?, minutes, kcal?, start? }], doses?: [{ name, status: 'taken' \| 'skipped', time?, scheduledTime?, dose? }], metrics?: { [label]: 'value unit' } }]`. Sleep is the night that ended that morning; times are `HH:MM`; `kind` is a Chronicles exercise type; Age, sex, blood type and skin type are never sent. `authorized` means the request has been made (HealthKit can't say more) |
| `reminders.replaceAll` | `{ items: [{ id, title, body?, fireAt }] }` → `{ scheduled, permission }` |
| `reminders.permission` | → `'granted' \| 'denied' \| 'notDetermined'`. Never asks |
| `reminders.requestPermission` | → the same, after asking iOS. Only from the person's tap on Allow in Settings; `replaceAll` never asks |
| `audio.play` / `audio.stop` | `{ data }` (a spoken reply's MP3 as base64, up to 8 MB), played natively to its end; a new one stops the last |
| `speech.start` / `speech.stop` | events `speech.partial` and `speech.final` `{ text }`, `speech.error` |
| `haptics.play` | `{ style: 'light' \| 'medium' \| 'success' \| 'warning' }` |
| `share.open` | `{ text?, url? }` |
| `links.open` | `{ url }` |
| `nav.setRoute` | `{ route }`: tells Smith the current route, so the tab bar shows it |
| `nav.setAssistant` | `{ name, look, art }`: the assistant's name and avatar (its picture's path under `/assets/`, or null for the drawn orb), for the Sam tab |

Events from Smith: `nav.go { route }` (a tab was tapped), `app.foreground`, `app.background`, `health.changed`.

## Phases
1. **Prove the shell (Smith)**, together with **Chronicles' app build and bridge** and **the Apple Health topic in Chronicles**, done in parallel. The proof shows on the iOS simulator and on macOS that:
   - the custom scheme is a secure context (`crypto.subtle`, IndexedDB and Web Locks work);
   - sign-in, unlock, the session cookie and CSRF work through the proxy;
   - the service worker is off in the app build.
2. **Cleanup and native features (Smith):** delete the old code; build Face ID, Apple Health, reminders, voice, the tab bar and the platform touches against the bridge; iPhone support (device family 1 and 2).
3. **Polish:** iPhone, iPad and Mac styling passes, tests, a signed build (never an unsigned one; it overwrites the running app and breaks the mic).

## Rules
- Smith commits on `main` and Chronicles on `rebuild`; no other branches.
- Every Chronicles change keeps the browser behaving exactly as now.
- Zero-knowledge holds: nothing unsealed leaves the device, and Smith never sees journal plaintext except the Health figures it reads itself.

## As built (19 December 2026)
Phases 1 and 2 are done; the styling passes of phase 3 are still to come.
- **Server:** every build talks to the live Chronicles server with its key pinned (Google Trust Services WE1 and GTS Root R4). The local dev server is never exposed to the network.
- **Tabs on iPhone and iPad** (the owner asked for them on iPad too; the Mac has none): Home `/dashboard`, Journal `/journal`, Sam `/assistant`, More `/more` (a Chronicles page listing every section).
- **Listening in the chat** (Audio first, Chronicles' `useChatListening`): on when the chat opens, words shown as they are said, a 2-second pause sends, carries on after the reply; always shown and turned off with a tap on the avatar or the microphone.
- **Still open:** Face ID can't reopen the app once the server has ended the session (2 hours idle); photos from the person's R2 bucket and Google Calendar sign-in are untested inside the app; Chronicles' own top bar still shows above the page on iPhone.
