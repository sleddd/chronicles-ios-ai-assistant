# Sam as stateless turn-in/turn-out inference; Chronicles holds memories, conversations and one daily user summary

## Context
Sam's conversation logic is tangled into the Smith Swift app (`SmithBrain`, ~2,300 lines + SmithCore): its own session state, memory files, a per-turn "gather" across many reads, and a guidance step that races a deadline. The result has been missing memory, stale context and ignored guidance. The owner's design:
- **Sam is like Bedrock: inference in, turn out.** No session of its own. Each call takes the signed-in account and a message, builds the system prompt, sends it to the user's selected API, returns the turn.
- **Chronicles is the main space for information.** It gains an AI store, separate from the journal: memories, conversations (summary + turns), letters, and one **user summary**.
- **Nothing in Chronicles is shared with Sam by default — period.** Sam can only store things in its AI store. **Two modes, in Sam and in every app.**
  - **Standard (the default) is today's behaviour:** no Chronicles access and no memory. No AI tables are created or used for the account. The conversation lives only in the open chat and is gone when it closes; no user summary, no daily summary, no stored memories, conversations or letters.
  - **Extended (the user's choice):** the AI tables are created for the account when Extended is first turned on, and only then; memory, stored conversations, the daily user summary, letters and full Chronicles access come with it. Topics marked "Don't share with AI" stay hidden even when Extended.
- **A new view in Chronicles, titled with the assistant's name** (the name the user gave it; "Sam" by default), shows everything in the AI store, letters included (people can read and write letters on desktop); everything except the turns themselves is editable by the user.
- **The assistant sits at the top of the Chronicles header** with its name and orb, as in the iOS app, so the apps stay consistent.
- **One daily process, "summary":** once a day it tidies memories (what dreaming does) and writes the user summary — memories, recent conversations, and, in Extended mode, recent entries, the day, goals and health. No per-turn gathering: the user summary is in every prompt; when it isn't enough, Sam calls Chronicles tools for the specific information.
- **Memories** are facts, events, topics and critical data pulled from conversations as they happen, as Oread does for its worlds.
- Every frontend (Chronicles web/desktop, iOS, Mac) uses the same Sam; the apps become frontends. Harness testing and refining run through the Chronicles app; the iOS/Mac app is rebuilt as a frontend later.

## Where Sam runs, and keeping it safe
Chronicles is zero-knowledge: the master key is unwrapped from the password on the device, so whatever holds account access can read the account. Sam is therefore **a library inside the signed-in frontend** (browser/PWA; JavaScriptCore inside the Swift apps), not a service. No new connection exists for anyone to sit in the middle of:
- **No new credentials.** Sam never sees the password; it uses the app's existing signed-in session (Chronicles' split-token session).
- **Session hijacking.** A stolen session can't read the journal (the key never leaves the device), and Chronicles already has split tokens, a `__Host-` httpOnly/Secure/SameSite=Strict cookie, the CSRF header, a 2-hour idle end and a 15-minute away end (`server/src/middleware/auth.ts`). On top of that:
  1. **Sam never holds the token** — the host's network function attaches it; Sam's code and prompts can't read it.
  2. **A scoped assistant session** (the existing `ASSISTANT_DEVICE` / `assistantMay` allowlist in `server/src/services/assistant.ts`): AI-shared topics, the AI store, creating entries; no deletes, settings, key wraps or account routes.
  3. **Device-bound tokens** (proof of possession): at session creation the device makes a key pair (Secure Enclave on iOS/Mac; non-extractable WebCrypto key in the browser), the server stores the public key, and every request is signed; a copied token fails on any other device.
  4. **Short-lived access tokens with one-time refresh tokens**; a reused refresh token revokes every session of the account.
  5. **Storage**: Keychain, this device only, sent only to the pinned server; in the browser, the httpOnly cookie plus a strict Content-Security-Policy against XSS.
- **The key never enters Sam's code.** The host provides `seal`/`open` functions; Sam gets plaintext results only. Browser: the existing non-extractable CryptoKey. iOS/Mac: the key stays in Swift (Secure Enclave-wrapped, `SecureEnclaveVault`).
- **Two destinations only.** The host's network function allows the Chronicles API origin and the chosen provider's endpoints; anything else is refused, so an entry or web page carrying instructions can't send data elsewhere.
- **Pinned connection** in the Swift apps (URLSession delegate checks the Chronicles server's public key); the browser relies on TLS + HSTS as Chronicles does now.
- **Scoped tools.** Reads Chronicles only in Extended mode (nothing in Standard, the default; "Hide from AI" still holds, `client/src/services/aiPrivacy.ts`); journal writes only through the approve button; free writes only to the AI store; never deletes journal entries; text read from entries or the web can't trigger a write (Smith's `ChatRunner` gate).
- **The provider** gets requests straight from the device on the user's own key, with names, contacts and places replaced by placeholders (`client/src/utils/piiRedact.ts`), restored on the device; the anonymous `aiUserId` as today (`aiAccess.ts`).

## Further security requirements
1. **Prompt injection that persists**: memory notes save only what the person said, each memory records its source; **every journal write waits for the person's tap on an Approve button** shown in the chat (the model proposes, the app writes; never the model's reading of "yes"); replies never auto-load remote images or links.
2. **Sealed-record integrity**: AEAD with associated data binding account, table, id and version (no swapped or rolled-back rows); turns hash-chained (a missing or reordered turn is detected).
3. **Code trust**: `sam.js` ships inside the signed iOS/Mac app, never downloaded; web: strict CSP, Subresource Integrity, minimal dependencies, lockfile + audit; model output is never evaluated or rendered as raw HTML.
4. **Provider key** attached by the host like the session token; Sam's code never sees it.
5. **No plaintext in logs, crash reports or analytics**; "what was sent" only sealed on the turn (Smith's local request log goes away).
6. **Provider retention**: zero-data-retention settings where offered; users told plainly what goes to the provider; anonymous `aiUserId`.
7. **Metadata**: ids/timestamps/sizes visible to the server; optional padding of sealed payloads.
8. **Rekey, devices, deletion**: Chronicles' rekey re-seals the AI tables; device keys revocable; account deletion drops the AI store; deleting a conversation offers to delete the memories it produced; share/public-shelf routes never reach the AI store.
9. **Abuse and age**: per-account rate and storage limits on AI routes; every turn checks consent, block and pause (`ai_chat_consent`, `assertAiNotHeld`).
10. **Replay**: signed requests carry a timestamp and nonce.

## Chronicles: the AI store (separate from the journal)
**Extended only.** Per-account tables, created in the account's tenant schema the first time Extended is turned on (an on-demand migration step in `server/src/db/schemaManager.ts`, not at sign-up); the AI routes answer "not enabled" for an account without them. Only ids and timestamps in the clear; everything else sealed on the device with the same cipher as posts:
- `ai_memories` — id, sealed { text, kind (fact | event | topic | critical), subject, tags, occurred_at, state (current | superseded | historical), related/supersedes ids, source conversation }, created_at, updated_at, deleted_at (tombstone)
- `ai_conversations` — id, started_at, ended_at, last_turn_at, sealed { title, app, summary }, summarized_through_seq, summary_updated_at
- `ai_turns` — id, conversation_id, seq, created_at, sealed { role, content, model, memory changes, what was sent }
- `ai_letters` — id, sealed { title, body, character, wallpaper, conversation it came from }, created_at, updated_at, deleted_at (kept apart from memories and the journal)
- `ai_user_summary` — one row per account: sealed { sections, sections the user edited }, compiled_at
**The assistant's settings are not an AI table:** name (default "Sam"), orb look, voice and mode (standard | extended) are kept in Chronicles' existing sealed settings (`client/src/services/settingCipher.ts`), so they exist in Standard too and every app reads the same values; per-topic exclusions stay in the existing "Don't share with AI" setting.
Routes `server/src/routes/ai.ts` (`/api/ai/memories`, `/conversations`, `/conversations/:id/turns`, `/letters`, `/user-summary`, `/enable`): list since a time, create, update, tombstone; ciphertext only, like `entries.ts`. Zod schemas in `shared/src/validation`.

**Conversations in two parts.** Turns are the record: verbatim, never rewritten, everything else can be rebuilt from them (they replace Saved Chats). The conversation summary is a rolling recap on its row, with the turn it covers up to: updated every ~10 turns and when the conversation ends, retried and reported if it fails. It records what the person said, decided and wanted, not Sam's interpretations or advice (`WrapUp`'s instructions).

**Moving what exists:** a one-time step in the app re-seals the "AI Memory" topic's memories into `ai_memories`, its letters into `ai_letters`, and "Saved Chats" transcripts into conversations/turns; old topics stay until the owner deletes them.

## Sam (TypeScript library: workspace `chronicles/sam` in the Chronicles monorepo)
Beside `client`, `server` and `shared`; uses `shared` crypto and zod schemas directly. The server stores the AI store as ciphertext and delivers Sam's code; it never runs inference. `client` imports Sam (web/desktop); the iOS/Mac apps bundle the built `sam.js`.

```
sam.turn({ host, conversationId?, message }) → stream of { text | tool | done(turn) }
sam.conversations({ host })                  → list with titles and recaps (for the apps' picker)
sam.dailySummary({ host })                   → tidy memories + write the user summary
```
**A turn, in fixed order:**
1. **Which conversation** — the one given (picked in the app); otherwise the last one if its last turn was within a few hours; otherwise a new one.
2. **Load** — the user summary; the conversation's summary and its turns after `summarized_through_seq`; for a new conversation, **the last conversation's summary, read fresh** (never waiting for the daily summary).
3. **Build** — system prompt: core identity, voice, user summary, last conversation, current time; turns as messages. The user summary is always in the prompt and placed so it's cached between turns.
4. **Infer** — the selected provider with the user's own key (sealed `aiConfig`, as `aiAssistant.ts` reads it). Tools: search entries, entries by topic/date, goals, the day, health, memories, **find an earlier conversation** (searches recaps, then reads its turns); saving a win/meal/entry only on their yes.
5. **Remember** — the reply carries a memory note (Oread: `backend/src/memory/applyMemoryOperations.js`, `memoryNoteParser.js`): add / update / retire; applied to `ai_memories`, logged on the turn so a regenerated reply undoes it.
6. **Save** — both turns, sealed; every ~10 turns, the conversation summary; return the turn.

**The daily summary** (first time an app is open after it's due, or a button): (1) tidies memories — merge duplicates, retire outdated, correct changed (Smith's `MemoryDreaming`), never touching a memory the user edited; (2) writes the user summary from memories, the last few conversation summaries, and, in Extended mode, recent entries (topics not hidden from AI), the day, goals and health. A section the user edited is kept as written until they clear it. The last good summary stays if it fails; the failure is shown.

Ported from Smith: core identity and voice (`EngineTexts`, `LinguisticPrompt`), tools (`LocalTools`, `ChroniclesTools`, `EntryTools`, `HealthDataTool`), summary parts (`DayOverview`, `Aspirations`, `GoalStanding`, `RecentForGuidance`), `MemoryDreaming`, `WrapUp`. Reused from Chronicles: `shared` crypto, `piiRedact.ts`, `bedrock.ts`, provider config. Not carried over: `TurnPrep` guidance step, `RecallIndex` per-turn recall.

## Chronicles and the apps: the assistant in the header, its view, Standard and Extended
Everywhere below, "the assistant" is shown by the name the user chose (default "Sam"), from the assistant's settings.
- **In the header**, as in the iOS app: the orb (`components/atoms/ChatOrb.tsx`, `ChatAvatarPicker`) and the assistant's name in the top bar on desktop and in `MobileChrome` on phones; it opens the chat. The existing chat (`components/organisms/AiChat.tsx`, mounted in `App.tsx`) becomes the assistant's chat UI, its replies from `sam.turn`; its safety screens (`utils/chatSafety.ts`), disclosures (`utils/chatDisclosure.ts`) and log review (`ChatLogReview`) are reused; its own prompt and save handling (`utils/chatSave.ts`, Saved Chats topic) retire.
- **The assistant's view** (new route in `client/src/views/`, titled with its name): tabs **Summary, Memories, Conversations, Letters**. Everything is editable except turns: the summary's sections; memories (text, kind, state; delete); conversation titles and recaps (delete a whole conversation, turns included, offering to delete the memories it produced); **letters** — read, write (ask for a letter: character, title, wallpaper, per Smith's letters), edit, delete — so letters work on desktop. Turns are read-only inside their conversation. A user edit is marked and the daily summary never overwrites it.
- **Standard and Extended**, the same switch in Chronicles' AI settings (`components/organisms/AiSettings.tsx`) and in the iOS/Mac settings, one value in the assistant's settings. Standard is the default. Worded plainly, e.g. **"Extended {name} — gives {name} a memory and lets it read your Chronicles (entries, your day, goals and health) for more capable chats. Topics you mark Don't share with AI stay hidden."**
  - **In Sam (the library):** the mode decides what exists, not just what is allowed. In Standard, the Chronicles read tools are never registered, the daily summary reads only the AI store, and the host refuses journal reads from Sam outright; Sam's prompt says plainly what it can and can't see, so it doesn't pretend to know. Extended registers the read tools and widens the daily summary.
  - **Standard runs the same harness without the store**: core identity and voice, the open chat's turns as context, no tools that read Chronicles, no memory notes applied, nothing saved; Sam's prompt says plainly it has no memory or access, so it doesn't pretend to know the person. The assistant's view in Standard shows only what Extended would add and the switch.
  - **Turning Extended on** creates the tables (and runs the one-time move of the old AI Memory, letters and Saved Chats, if any). **Turning it off** stops all use of the tables on the next turn and asks whether to keep the AI data for later (the default, so turning Extended back on brings the memory back) or delete it now.
- **Approve button**: a write Sam proposes (save a win, log a meal, an entry) shows in the chat as a card with Approve (building on `ChatLogReview`); the app performs the write on the tap. Same in the iOS/Mac chat.

## Usage (both modes, settings only)
Every model call is counted, in Standard and Extended alike: chat replies and their tool rounds, conversation recaps, the daily summary, memory tidying, letters. Kept in the sealed setting `aiUsage` (shared/src/ai/usage.ts), not an AI table, so it exists without Extended: monthly totals per provider, then per model and purpose (tokens in, out, cache written and read; estimated cost; calls without a price), the last 300 calls for cost per turn (no text), and the person's own prices over the defaults. Sam reports each call through `host.recordUsage`; cost = tokens × the price table (`host.prices()`), labelled as an estimate (providers report tokens, not prices; only verified prices are filled in, others show as "no price"). **Never shown in the chat**: the AI settings and the assistant's view have a Usage section — this month's total, per provider, per model, per purpose, previous months, cost per turn, and editable prices.

## Runs anywhere: one Sam, three hosts
Sam is plain TypeScript with no browser, Node or iOS APIs; everything platform-specific comes through the host interface (network with the allowlist, seal/open, session, clock). Hosts:
- **Node host** (`chronicles/sam/host-node`) — development only: signs in to a test account with its name and password, unwraps the key with Node's WebCrypto, talks to the dev Chronicles server. Used by automated tests. Never used with real accounts (a server that runs Sam would hold users' decrypted data).
- **Browser host** — in `chronicles/client`, for web and desktop.
- **Swift host** — `SamBridge`, for iOS and Mac.

## Testing and refining: through the Chronicles app
Harness testing and refining happen in the main Chronicles app (dev server + client), not a separate bench app. The chat gets a developer panel per turn: the exact prompt sent, tool calls, memory changes, timings, failures. The Node host stays for automated tests only (`chronicles/sam/host-node`: signs in to a synthetic test account; never real accounts).

## Phases
1. Chronicles AI store: tables, routes, tests (dev server).
2. Sam library: turn pipeline, conversations, memory notes, daily summary, tools, the host's network allowlist.
3. Chronicles web/desktop: the assistant in the header, `AiChat` on `sam.turn` with the Approve card, the assistant's view (letters included), the Standard/Extended switch; the one-time move of AI Memory, letters and Saved Chats.
4. **Later, separately** — iOS/Mac rebuilt cleaner as a frontend only: the same Standard/Extended switch and name from the assistant's settings; `SamBridge` Swift package runs the bundled `sam.js` in `JSContext`; the host (pinned URLSession streaming, seal/open, unlocked session) in Swift. UI, voice, on-device emotion reading, safety layer 1 stay in Swift; Smith's Swift conversation code retired.

## Verification
- Chronicles route tests: an account that never chose Extended has no AI tables and the AI routes answer "not enabled"; AI rows stored and listed as ciphertext only; one account can't read another's; the journal untouched.
- Sam vitest: in Standard, nothing is read from or written to the AI store, no Chronicles read tool exists, no journal data reaches any prompt, and a host journal read from Sam is refused; turning Extended on creates the tables, turning it off stops their use and keep/delete both work; in Extended, a topic marked Don't share with AI still never does; switching back to Standard drops Chronicles material from the next summary; the view and header show the chosen name; a proposed write does nothing until approved; a user-edited memory or summary section survives the daily summary; a new conversation's prompt holds the last conversation's summary; a picked conversation continues with its summary + recent turns; the daily summary holds recent entries, day, goals, health and tidies duplicate memories; a memory note applies and a regenerate undoes it; a request to any host outside the allowlist is refused; a hidden topic never reaches a prompt.
- In the Chronicles app (dev): scripted scenarios ("the morning after talking last night", "says little", "asks about something not in the summary", "remember when we talked about…") on Sonnet and Luna, graded by me in session; the developer panel shows the prompt for each turn.

## Deliverables before any code
1. **The plan in both repos**: this plan saved as `docs/SAM_HARNESS_PLAN.md` in `smith` and in `chronicles` (same text).
2. **Smith's README** (`smith/README.md`): a notice at the top and an updated Status section — Sam (the assistant) is moving into Chronicles as one shared harness used by every app; the iOS/Mac app will be redeveloped as a frontend only, unifying and refining the assistant and chat experience; **while that work is under way the iOS/Mac app may not be available**; testing and harness refining happen through the Chronicles app; link to `docs/SAM_HARNESS_PLAN.md`.
3. Committed in each repo on its current branch (smith `main`, chronicles `rebuild`); no new branches; not pushed unless asked.

## How the Chronicles build runs: parallel subagents
1. **The contract first (me, sequentially):** shared zod schemas and types in `chronicles/shared` for every AI-store record, the host interface, and the `sam.turn` / `sam.conversations` / `sam.dailySummary` signatures. Everything else builds against it.
2. **Then parallel subagents, each on its own directories in the same working tree** (no worktrees or branches — the repos commit on their current branch):
   - **Server**: tenant migration for the AI tables, `server/src/routes/ai.ts`, rate and storage limits, route tests.
   - **Sam library**: `chronicles/sam` — turn pipeline, prompts ported from Smith's Swift, memory notes (Oread port), daily summary, tools, Standard/Extended gating, conversation summaries, vitest; the Node host for tests.
   - **Client**: the assistant in the header, `AiChat` on a browser host, the Approve card, the assistant's view (Summary, Memories, Conversations, Letters), the Standard/Extended switch, the developer panel.
   Each gets a precise brief (files it owns, the contract, the tests that must pass) and reports back; I review each result rather than trusting the summary.
3. **Integration (me):** wire the pieces, run every workspace's tests, run the app on the dev server, add the one-time move of AI Memory, letters and Saved Chats, then scenario testing in the app.
