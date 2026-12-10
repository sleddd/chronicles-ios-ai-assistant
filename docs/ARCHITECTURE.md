# Architecture

Smith is growing from a voice companion into the full native version of Chronicles:
Journal, Media, Health, Exercise, Planning, Planner and more. Smith, the companion, stays
the home screen and is one feature among them. This document gives the app's structure and
the rules that keep it readable as it grows. The structure follows the same atomic design
as the Chronicles client (`client/src/components/{atoms,molecules,organisms,templates}` and
`views/`), translated to SwiftUI.

## The app target (`Smith/`)

```
Smith/
├── App/                 Scenes, the root view, the menu bar, AppModel (the composition root)
├── Styles/              Theme tokens, card and field styles, button styles, view modifiers
├── Components/
│   ├── Atoms/           Indivisible pieces: Caption, SectionLabel, CommitField, SearchPill…
│   ├── Molecules/       Atoms combined: GlassCard, FlowChips, WordList, HearButton…
│   ├── Organisms/       Sections that read app state, grouped by feature
│   │   ├── Companion/   Smith himself: the orb, the chat, the typing bar, undo chips
│   │   ├── Letters/
│   │   ├── Safety/
│   │   └── Settings/
│   └── Templates/       Page layouts with slots: GlassSheet
├── Views/               One per page or screen: HomeView, TodayView, LettersView, LockView…
├── Stores/              Saved state: SmithStore, SmithSettings, PageDrafts
├── Services/            Subsystems, by domain
│   ├── Chronicles/      The connection, sign-in, sync, Smith's records in Chronicles
│   ├── Companion/       SmithBrain, the letters writer, on-device models
│   ├── Safety/
│   ├── Storage/         Keychain, Secure Enclave, encrypted files, imports
│   ├── Voice/           Listening, speaking, ElevenLabs
│   └── Weather/
├── Platform/            Operating-system ties: Mac panels and hotkey, Siri intents, notifications
├── Utilities/           Small pure helpers: EmoteText, PendingTicks, Latest
└── Resources/
```

`Packages/SmithCore/` holds everything that needs no screen. It is tested with `swift test`.

## The rules

| Layer | May use | Must not |
|---|---|---|
| **Styles** | SwiftUI | App state |
| **Atoms** | Values, bindings and closures passed in; Styles | `AppModel`, services, stores |
| **Molecules** | Atoms; values, bindings and closures passed in | `AppModel`, services, stores |
| **Organisms** | `@Environment(AppModel.self)`; molecules and atoms | Page layout (that belongs to templates) |
| **Templates** | Layout, with content passed in as `@ViewBuilder` slots | `AppModel` and data |
| **Views** | One page each: chooses a template and fills it with organisms | Reusable pieces (move them down a layer) |
| **Stores** | Foundation, SmithCore | SwiftUI views |
| **Services** | Foundation, SmithCore, system frameworks | SwiftUI views; `AppModel.shared` (take what they need in `init`) |
| **SmithCore** | Foundation | Anything UI |

These are the same five layers as in Chronicles (`Atoms → Molecules → Organisms → Templates → Views`):
atoms and molecules only take what they are given, organisms are the smart layer that reads app
state, templates are layout, and views are where a page comes together.

**Where a new piece goes:**
- A small part used by **one** component stays `private` in that component's file. When a
  second component needs it, it moves to its own file in the right layer.
- One main type per file, and the file is named after it.
- An organism for one feature goes in that feature's folder (`Organisms/Journal/`, and so on).
  A view stays flat in `Views/`.
- A new section of the app (Journal, Media, Health, …) gets a view in `Views/`, its organisms in
  `Organisms/<Section>/`, and its data through a service in `Services/Chronicles/`. It never goes
  through `SmithBrain`, which belongs to the companion alone.

After adding or removing files, run `xcodegen generate`.

## Where things stand

Phase 1 is done: every file is in its layer, and files that held several components are split.
Some code still breaks the rules. The phases below fix that, one phase at a time, each building
and passing the tests before the next starts.

### Phase 2: navigation and the app shell
- `AppModel.Page` and the tabs, the Chronicles pill and the settings menu all live inside
  `HomeView`. Move them out: a `Route` enum, a `TopBar` organism and an `AppShell` template
  that holds any page. Then `HomeView` is only Smith's home: the greeting, the orb and the chat.
- This is what lets new sections be added as routes beside Smith, with Smith staying home.

### Phase 3: AppModel
- `AppModel` is the composition root, but it also runs the conversation (the draft, hands-free,
  listening, stop, edit, resend) and the import flow. Move these into a `ConversationController`
  (Companion) and an `ImportController`, so `AppModel` only builds and connects the parts.
- `HenryWriter` and `SafetyCenter` reach back to `AppModel.shared`. Hand them what they need
  when they are created instead.
- `GlassSheet` (a template) reads `AppModel` to close when Smith locks. Make that a modifier
  applied by the views that present sheets.

### Phase 4: the large files
- `SmithBrain` (about 1,440 lines): split into extensions by concern, each in its own file: context
  and tools, turns (send, stop, edit), replies and streaming, safety, wrap-up and memory,
  and the home headline.
- `VoiceIO` (about 800 lines) and `ChroniclesConnection` (about 770 lines): the same treatment.

### Phase 5: tokens for the redesign
- `Theme` names colours by hue (`violet`, `teal`). Give it semantic names, as Chronicles' CSS
  variables do: `background`, `surface`, `textPrimary`, `textMeta`, `accent`, `hairline`. The
  coming dark and teal design is then a change of values, not of every view.

### Phase 6: split the package
- `SmithCore` holds both the Chronicles data layer (client, crypto, models, live sync, writer)
  and the companion (persona, Claude, memory, safety). The new sections need the first without
  the second. Split it into `ChroniclesKit` and `SmithCore`, with `SmithCore` depending on
  `ChroniclesKit`.
