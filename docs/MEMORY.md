# Smith memory

How Sam's memory works: what is stored, where, how it is formed, retrieved, summarized and maintained.

## One collection: AI Memory

Everything Sam keeps lives in one Chronicles topic, **AI Memory**, as ordinary end-to-end encrypted entries:

| Record | `smithKind` | Tags |
|---|---|---|
| Memory | `fact` | its own tags (see below) |
| Conversation summary | `conversation` | `conversation`, `summary` |
| Letter | `letter` | `letter` |
| Reminder | `reminder` | `reminder` |
| Record of a plan change | `planChange` | `change` (read in Chronicles, never by Sam) |

Tags are Chronicles' own entry tags (`_customFields.tags`), so records can be filtered there. An entry the person writes in AI Memory without `smithKind` is read by its tags (`letter`, `reminder`, `conversation`+`summary`, otherwise a memory).

`SmithStore` keeps an encrypted copy on each device; `SmithCloud` reconciles it with Chronicles (`SmithMerge`: Chronicles wins a conflict, deletions are tombstoned so they don't come back).

### Migration from the old topics

The old topics (`Smith memories`, `Smith letters`, `Smith conversations`, `Smith changes`, `Smith reminders`, and Smith's letters in an old `Letters` topic) are read only so their entries move to AI Memory at each sync. Entries the person wrote there keep being theirs; if Chronicles refuses to move them, Settings → Your devices says how many and where. Settings also lists each old topic once it is empty. The Smith session can't delete topics; the person deletes them in Chronicles.

## A memory

`Fact` (in `AboutYou.swift`) with `MemoryMetadata`:

- **content**: natural language
- **tags**: foundational (`background`, `personality`, `values`, `interest`, `preference`, `interaction`, `event`, `project`, `conversation`, `idea`, `reflection`, `relationship`) plus subject tags Sam chooses. Older untagged notes get one from their kind (`allTags`), written to Chronicles but not stored back.
- **subject**: user, companion, shared, topic
- **evidence**: explicit, observed, inferred, reflection
- **state**: active, historical, unresolved, superseded
- **occurredAt**, **relatedIDs**, **supersedesID**, **mergedIDs**, earlier **revisions**

## Formation

Sam forms memories during conversation with the `memory` tool. The foundational memory section (`SmithContext.memoryFoundation`, right after the tool instructions in the system prompt, only while memory is on) says what memory is for; the tool says how:

| Operation | |
|---|---|
| `search` | words and meaning, tags, subject, state |
| `read` | whole records by id: full text, earlier versions, linked records |
| `create` | a new memory; `explicit` when they asked; `supersedes` keeps the old one, marked superseded |
| `update` | content, tags, state, evidence |
| `associate` | link related memories each way |
| `remove` | delete |

Checks in `SmithBrain.memory`: a near-duplicate isn't saved (the existing one is returned); something they said isn't overwritten by an inference; an event isn't rewritten (a later understanding is a new linked memory). With "Learn on its own" off, only explicit memories are saved.

At the end of a conversation (and each 10-minute pause) **WrapUp** writes only its summary: what was discussed, decided, developed and left open. Transcripts are kept only when asked for (`save_conversation`).

## Retrieval

- **Start of a conversation**: the memory summary, open threads, meaningful moments and the last few conversation summaries (`MemoryDigest.opening`), as a system note with the first message. It stays in the history for the rest of the conversation. The system prompt itself doesn't change, so it stays cached.
- **Every message** (only while the full persona prompt is sent, `SmithContext.personaSent`): memories sharing its words, or close in meaning, that haven't come up yet, with linked ones (`MemoryDigest.matches`).
- **On demand**: `search` and `read`.
- Everything else in Chronicles (media, planning, wellness, journal) is reached through its own tools.

Meaning comes from Apple's on-device sentence embedding (`MemorySemantics`), cached in memory only. It's a weak signal, so it only adds memories clearly closer than the rest, and only for messages with three or more meaningful words.

## The summary

`MemorySummary` derives readable sections from the memories: background, personality and values, interests, preferences, conversation, current endeavors, ongoing circumstances, shared experiences, and Sam's own interests and perspectives. Each section records the fingerprint of the memories it was written from and is shown only while they're unchanged. A correction or deletion makes it stale; stale sections are rewritten (one model call for all of them) after a conversation summary, when a new chat begins, and from the Memory page. A section whose memories changed while it was being written stays stale. The cache is encrypted on the device (`memory-summary.smith`), cleared on lock and erase.

## Maintenance

`MemoryMaintenance` runs after a conversation, at most weekly, only when memory changed and while Sam learns on his own. A model proposes merges of genuine duplicates, marking what is no longer current historical or superseded, and links between related memories. Proposals are checked before anything changes:

- every id must be a memory that was read, each touched once
- no merge involving an event, across subjects, of two memories the person wrote, or of memories that don't say the same
- something the person wrote is the one kept, in their words
- superseded only by a newer, current memory about the same subject
- history is marked, never deleted

A merge repoints links and reflections to the kept memory and records `mergedIDs` on it. A merged-away duplicate therefore isn't an erasure (`AboutYouStore.erased`): conversation summaries that drew on it stay visible, on every device.

## Corrections and deletion

Deleting a memory removes inferences and reflections built on it, hides conversation summaries that could repeat it, and invalidates the summary sections it was in. A conversation in which something was deleted writes no summary, so an old transcript can't bring it back. Changes made in Chronicles arrive at the next sync and are treated the same way.

## Files

`Chronicles/SmithRecords.swift` (topics, tags, record format), `Chronicles/ChroniclesLive.swift` (reading, migration counts), `Chronicles/ChroniclesWriter.swift`, `Smith/Chronicles/SmithCloud.swift` (sync, migration), `Memory/AboutYou.swift`, `Memory/MemoryRecall.swift`, `Memory/MemoryDigest.swift`, `Memory/MemorySemantics.swift`, `Memory/MemorySummary.swift`, `Memory/MemoryMaintenance.swift`, `Memory/WrapUp.swift`, `Briefing/LocalTools.swift` (`MemoryTool`), `Persona/PersonaPrompt.swift`, `Smith/Brain/SmithBrain.swift`, `Smith/Views/AboutYouView.swift`.
