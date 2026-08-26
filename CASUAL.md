# Casual dictation

Dictation engines write like a court reporter. Every sentence opens with a
capital, every clause ends in a period, and the transcript reads as a memo even
when you were just telling someone you'd be ten minutes late.

This fork adds a post-processing pass that makes the output read like a message
typed in a group chat.

```
spoken:  "Um, so I was thinking that we should probably push the deadline to
          Friday. Actually, let me check with the team first."

before:  "Um, so I was thinking that we should probably push the deadline to
          Friday. Actually, let me check with the team first."

after:   "so i was thinking that we should probably push the deadline to
          friday. actually let me check with the team first"
```

## How it works

Two layers, and the split between them is the whole design.

**The model layer** runs the transcript through Apple's on-device
`FoundationModels` with an instruction you can edit in Settings. It is
**delete-only**: it may remove filler words, stutters, and false starts, and it
may change punctuation and capitalization, but it may never add or swap a word.
`removesOnly` enforces that by checking every word in the output against the
words that went in, so a model that decides to answer your dictation instead of
cleaning it gets thrown away and the raw transcript is used. Fully offline,
roughly 0.5s, with a 12s timeout that falls back to the raw transcript.

**The code layer** enforces what a language model won't hit every single time:

| Rule | Why it isn't left to the prompt |
| --- | --- |
| Lowercase every sentence opener | The model forgets on longer transcripts, and a Mac without Apple Intelligence never sees the prompt at all |
| Lowercase the pronoun "i" | Word boundaries make it safe; the model is inconsistent about it |
| Restore a dropped `?` or `!` | Roughly one question in three came back as a run-on, which loses the tone *and* erases the sentence boundary the lowercase rule keys off |
| Undo invented line breaks | In a chat box a newline is the send key, so an invented one fires off half a message |

Acronyms, emails, URLs, and identifiers are left alone by all of it: `NASA is
streaming it` and `Example.com/docs` survive intact.

Restoring punctuation is only sound *because* the model layer is delete-only.
The output words are a subsequence of the input words, so walking the two in
step finds each surviving word's original neighbour.

## Where the code is

| File | What it does |
| --- | --- |
| `speaktype/Services/AICleanupService.swift` | The whole feature: prompt, model call, guard, deterministic repairs |
| `speaktypeTests/AICleanupTests.swift` | Unit tests for every deterministic rule |
| `speaktype/Services/Transcription/TranscriptionManager.swift` | One line wiring the pass into the shared transcribe path, so it applies to both hotkey dictation and file upload |
| `speaktype/Views/Screens/Settings/SettingsView.swift` | The Writing Style section |

## Settings

**Settings → General → Writing Style**

- **AI cleanup** — the model pass. Off on Macs without Apple Intelligence.
- **Always start sentences lowercase** — the deterministic pass. Independent of
  the above, because it costs nothing and always works.
- **Style instructions** — the prompt, as an editable text box. Blank it out to
  fall back to the shipped default.

## Requirements

The model pass needs macOS 26+ with Apple Intelligence enabled. Without it the
deterministic rules still apply, you just don't get filler removal.

## License

MIT, same as upstream. See [LICENSE](LICENSE) — the copyright notice is Karan
Singh's and stays that way.
