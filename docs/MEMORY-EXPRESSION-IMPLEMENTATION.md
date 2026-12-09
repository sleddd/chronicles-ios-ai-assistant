# Smith expression and memory implementation

> The memory parts below describe the design before AI Memory (December 2026). For memory as it works now, see [MEMORY.md](MEMORY.md).

## Inspected architecture

The native macOS and iOS app uses SmithSettings for encrypted local configuration. SmithBrain builds a SmithContext, caches its system instructions, and sends ClaudeRequest values through ChatRunner. Anthropic receives native system blocks. OpenAI and Gemini receive translated messages through OpenAIFormat. Bedrock receives ConverseFormat instructions. ChatRunner copies a request across tool continuations.

Memory lives in Chronicles as account-encrypted entries in Smith topics. SmithStore holds an encrypted local copy for offline access. SmithCloud reconciles local records and Chronicles using SmithMerge fingerprints. Notes have stable UUIDs and user-defined sections. Conversation summaries and letters have their own records. The existing memory tool performs reads, saves, updates, section changes and deletion. Original recall used substring matching, an alphabetical note order and recent summaries.

The additional Chronicles checkout was inspected at 0a1519197f0d84bfaa42dbd884aede2d1b309e2f. Its Smith integration supplies assistant-session permissions and encrypted record storage. It has no independent Smith conversation or profile selector to update. The native app owns prompt assembly and the portable JSON expression registry.

## Prompt and switching changes

ExpressionProfiles.json contains the eight canonical profiles with stable IDs and schema/profile versions. Registry loading validates IDs, completeness and versions. Each request contains the configured name, the selected character, shared conduct, one expression direction, and speech facts and direction for spoken output. All eight profiles use the configured companion name and the shared Smith identity, with Smith as the default name. The authored expression cards supply plain-text personality details, tone, speaking direction and dialogue examples.

The revised base incorporates the attachment's memory instructions. The shared base retains both post-task paragraphs from merged PR 1, including contextual continuation, quick confirmations and allowing a question to pass. The older mandatory check-in text from the attachment is replaced by that merged wording.

ConversationPromptSnapshot captures the profile, prompt version, name and speech configuration. SmithBrain resolves it at each request. A selection change rebuilds the next request's instructions while the message history continues. ChatRunner retains the captured request throughout tool continuations. Profile changes preserve notes, summaries, provider, voice IDs and tool permissions.

All eight cards show the active character, profile style, acoustic characteristics and a preview of the written character and expression prompt. Voice IDs remain independent. The Markdown cards are rendered in Settings. Model requests use plain-text sections without the option labels or Markdown markup.

## Memory and synchronization changes

MemoryMetadata adds optional subject, kinds, evidence, source references, event time, significance, validity state and links. Missing legacy values remain unknown. Fact revisions retain earlier text, provenance and actual record/update timestamps. Explicit corrections retain the historical wording. Model-authored reflections are saved as linked records, and the tool rejects using them to rewrite an explicit fact or an episodic source.

SmithRecord serializes provenance and revisions inside the existing encrypted custom fields. They participate in fingerprints and the existing merge path. The format requires no server database migration or new storage service. Both macOS and iOS use this SmithCore implementation.

MemoryRecall ranks lexical/root and section matches, explicit evidence, validity and significance. It follows links in both directions, bounds the result set, includes user and companion notes, and returns escaped JSON marked as untrusted context. Revision excerpts allow earlier expressed views to be revisited. Memory remains available through the existing recall tool. Automatic memory injection and embeddings are absent.

Deletion removes locally linked inferred/reflection records and records tombstones. A disappearance received from Chronicles creates a local deletion marker. Retrieval excludes derived records referencing deleted sources. A later restored record with a newer timestamp supersedes the local marker.

Legacy conversation summaries have no source provenance. As a conservative privacy choice, recall excludes summaries predating the latest known note deletion. Consolidation skips a conversation containing a note deletion, including deletions that occur while consolidation is running. This can reduce summary recall after deletion. Notes retain their independent retrieval path.

## Migration

Existing encrypted notes decode with optional new fields and stable UUIDs. Metadata is added when a record is written with known provenance. Historical times and sources are never fabricated.

The legacy puterJ identifier maps to puter. Existing canonical profile identifiers round-trip. Unknown identifiers resolve to Smith with a diagnostic containing no private content. The retired none identifier resolves to Smith, and the legacy noPersonality field remains decodable. Switching a persona or expression keeps the current conversation and memory. Custom persona prompt editing was absent in the inspected app.

Mixed app versions can display the existing text while newer versions understand provenance and revisions. Complete revision-aware editing and linked deletion handling require the updated app on both devices.

## Verification

A focused Swift 6.2 Linux package compiled the production prompt, profile registry, context, request/stream shapes, ChatRunner, provider formatters, memory records, retrieval and merge implementations. Apple network transports were excluded. Required supporting declarations were copied from production sources without behavioral changes.

The focused tests cover all eight profiles and shared post-task wording, spoken/text composition, migration identifiers, registry validation, a tool continuation using the original snapshot, the following turn receiving a changed profile with prior messages, provider instruction formatting, old note decoding, older relevant recall, companion interests, distinct episodes, revision preservation, escaped untrusted memory data, remote deletion filtering and a simulated desktop-to-iOS Chronicles record/merge exchange.

All Swift sources are syntax-checked with Swift 6 mode. The full SmithCore build on Linux stops at the existing Apple CommonCrypto import. macOS 26 with Xcode 26 is required for the native build and complete suite.

Provider formatters are tested deterministically for Anthropic, OpenAI, Gemini and Bedrock. Live provider calls, actual device synchronization, audio output and human evaluation of stylistic differences have not been executed. Kimi has no adapter in this native app. Behavioral fixtures use synthetic messages and scripted transports, so results establish request handling and data preservation, with generated conversation quality still requiring live evaluation. Provider token counts, service latency and subjective behavioral comparisons are unmeasured.

## Files changed

- Packages/SmithCore/Package.swift and Sources/SmithCore/Resources/ExpressionProfiles.json
- Sources/SmithCore/Persona/PersonaPrompt.swift, CompanionPersona.swift, PersonaCard.swift and ConversationPromptSnapshot.swift
- Sources/SmithCore/Briefing/SmithContext.swift and LocalTools.swift
- Sources/SmithCore/Memory/AboutYou.swift, MemoryMetadata.swift and MemoryRecall.swift
- Sources/SmithCore/Chronicles/SmithRecords.swift
- Smith/Brain/SmithBrain.swift, Smith/Store/SmithSettings.swift and Smith/Store/SmithStore.swift
- Smith/Views/SettingsSmithCard.swift and PersonaCardView.swift
- Tests/SmithCoreTests/PersonaTests.swift, PrivacyTests.swift, MemoryDevelopmentTests.swift and ChroniclesMemorySyncTests.swift
