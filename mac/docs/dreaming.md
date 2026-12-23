# Dreaming

Margin learns how Ishaan learns: how he asks, what he asks to clarify and which explanations work for him. It does not learn which subjects he studies. A short learning profile records these patterns, and every answer follows it.

## What it reads

The note page logs one small signal each time he asks something or stops a reply. Each signal records:

- **kind**: `ask` (first question of a note), `followup` (reply under an answer), `branch` (new branch from an answer or passage) or `stop` (he pressed Stop).
- **asks**: what the question asked for, tagged on the Mac by keyword rules: `example`, `simpler`, `shorter`, `intuition`, `analogy`, `formal`, `step` (a skipped step), `deeper`, `missed` (the answer missed or confused him). An untagged question gets `other`.
- **styles**: how the answer or passage he responded to was written: `example`, `analogy`, `formal`, `steps`, `short`.
- **engaged**: for follow-ups and branches, `clarify` if he asked for a different explanation and `extend` if he built on it.
- **quote**: whether he branched from a selected passage.
- **length**: for a stop, roughly how far the reply had streamed (`early`, `mid` or `late`).
- **phrasing**: for follow-ups and branches only, the first 140 characters of his question. This is the only raw text that is kept. Margin removes it after a successful dream or on the first read or write after seven days.

Answers, quoted passages, screen text and note titles are never logged. The Mac keeps at most 500 signals and drops any older than 30 days.

## When it runs

- **Idle**: a timer checks every 10 minutes. It dreams when all of these hold:
  - dreaming is on
  - the last attempt was at least 24 hours ago, even if it failed
  - at least 5 new signals are waiting
  - no note is answering
  - the Mac has had no keyboard or mouse input for 3 minutes
- **On demand**: **Dream now** in the menu-bar menu, or in **Settings → Learning profile**. It ignores the daily limit but needs Dreaming enabled and at least one signal.

## What it learns

The dream sends the current profile and a summary of the waiting signals (counts by kind and tag, plus the recent phrasings) to the model he last answered with. This can be a configured cloud provider, a local Ollama model or Apple Intelligence. When a cloud model is selected, the profile and recent phrasings go to that provider. Qwen models stay excluded. The model returns the merged profile: at most 6 lines starting with `- `, each a durable pattern backed by several signals or by the existing profile. For example:

- Asks for a concrete example before the formal version.
- Often stops long replies early; lead with the key idea.

The prompt tells the model to drop one-off subjects and never name a subject or topic. On the Mac, Margin keeps only lines that start with `- `, at most 6 of them and 900 characters in total. If the model fails, the Mac is offline or the output has no usable lines, the profile and signals stay as they were. Margin records a short error and shows it in Settings, and nothing else happens. After a successful dream it deletes the signals it used.

## Where it lives

`~/Library/Application Support/Margin Anywhere/`

- `signals.json`: the pending signals.
- `learning-profile.json`: `{ "text", "updated", "lastDream", "lastAttempt", "lastError" }`.

The on or off setting is stored in UserDefaults (`disableDreaming`, so it is on by default). Nothing leaves the Mac except the dream prompt sent to the chosen model. Apple Intelligence runs on device and Ollama on localhost.

## How the profile is used

When the profile is not empty, each answer's system instructions get a short block: "How this student learns best (follow when relevant, never mention it)", followed by the profile lines. It applies from the next question on, in every note.

## How he sees, edits or clears it

**Settings → Learning profile** shows:

- a switch for **Dream about how I learn**. Turning it off stops logging and dreaming. An existing profile is still used until he resets it.
- the profile in an editable box with a **Save** button. A save is capped at 1,200 characters. The next dream merges from his edited version.
- when it last dreamed, how many signals are waiting and the last error, if any.
- **Dream now**, which runs a dream on demand.
- **Reset**, which deletes the profile and every pending signal.
