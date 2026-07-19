# ChatBox Toolbar Row + Dictation Mode — Design

**Date:** 2026-07-19
**Status:** Approved
**Scope:** `app/frontend/features/Chat/Box/`

## Summary

Restructure the chat composer pill from a single row (input + inline
Clear/Mic/Send) into two stacked rows: the input row on top, a button
toolbar below. Pressing the mic morphs the toolbar row into a dictation
strip — scrolling waveform + cancel (✕) / accept (✓) — while the live
transcript continues streaming into the input above.

## Decisions (from brainstorming)

1. **Clear stays inline** in the input row (top-right, beside the text).
   Only Mic and Send move to the toolbar row, right-aligned.
2. **✓ finalizes into the input** (existing `stop()` semantics): recording
   stops, transcript remains editable, Send is still a separate action.
   ✕ discards (existing `cancel()` semantics).
3. **Transcript streams into the input live** during dictation (current
   behavior kept). No ghost-preview state.
4. **Always two rows**: the toolbar row is present even when the input is
   empty. No compact single-row mode.

## Layout

```
Normal mode                         Dictation mode
┌──────────────────────────────┐    ┌──────────────────────────────┐
│ ① queued line            ✕   │    │ add walk-in for Ca▖          │ ← live text
│ Type a message...        🗑  │    │                              │
│                      🎤   ➤  │    │ ···▂▅▃··▃▆▅·······    ✕  ✓  │ ← waveform row
└──────────────────────────────┘    └──────────────────────────────┘
```

- Pill inner layout: `flex flex-col`.
  - **Row 1 (input row):** editable area (`QueuedChips` + Lexical
    `ContentEditable`, `flex-1`) with `ClearButton` beside it,
    top-aligned.
  - **Row 2 (toolbar):** new `Toolbar` component, button height `size-11`.
    - Normal: `justify-end` → `MicButton`, `SendButton`.
    - Dictation (`dictating === true`): `WaveformStrip` (`flex-1`),
      `✕` cancel button, `✓` accept button.
- Pill border treatments unchanged (`cc-input-pill`, spin-border
  variants, red shimmering on disconnect).

## State ownership

New hook **`Box/useDictation.js`** — `useDictation(editor, { onError })`:

- Wraps `useSpeechToText` and absorbs from `MicButton`:
  - base-text capture + combining (`baseTextRef` + `selectSuggestion`),
  - the debounced (2.5s) cable-drop auto-`stop()`.
- Returns `{ supported, dictating, finalizing, amplitude, start, stop,
  cancel, discard }` where `dictating = isListening || isFinalizing`.
- **`discard`** (used by the ✕ button) wraps the hook's `cancel()` **and
  restores the pre-dictation base text** into the editor via
  `selectSuggestion` — the raw hook cancel only suppresses future
  transcript writes; interim text already streamed into the editor would
  otherwise remain.
- **`cancel`** stays raw (no text restore) and goes to ClearButton, whose
  `onComplete` clears the editor *before* calling `onCancelRecording` — a
  restoring cancel there would resurrect the base text into the editor it
  just cleared.

`Pill` calls `useDictation` and wires everything. Consequences:

- `MicButton` becomes presentational: `{ onPress, disabled, supported }`,
  and keeps self-gating exactly as today — renders nothing when
  `!supported` or `document.body.dataset.chatMic !== "true"`.
- The `micCancelRef` callback-ref hack in `Pill` is deleted;
  `ClearButton` receives `cancel` directly as `onCancelRecording`.
- `ChatBox`'s lifted `isListening` state and `onListeningChange` prop are
  deleted — they only round-tripped into `SendButton`, which is unmounted
  during dictation. `SendButton` loses its `isListening` prop.
- `onMicError` stays lifted in `ChatBox` (banner renders above the pill).

## Dictation controls

- **✕ (discard):** calls `useDictation`'s `discard`. Discards the
  transcript and restores the pre-dictation text (see State ownership).
  Neutral/muted styling.
- **✓ (accept):** calls `stop()`. Triggers the final Whisper pass; text
  stays in the input. Styled with `--cc-accent` (matches Send).
- **Finalizing window** (`finalizing === true`): row stays in dictation
  mode, waveform dimmed and sampling stopped, **both ✕ and ✓ disabled**.
  The underlying `cancel()` is a no-op once `isListening` is false, so an
  active ✕ here would silently do nothing; the window lasts only one
  Whisper pass. When finalizing completes, the row swaps back to
  Mic/Send.

## WaveformStrip

- While listening, sample the hook's `amplitude` every ~100ms into a
  capped ring buffer (~48 samples).
- Render as a right-anchored flex row of `w-0.5` spans: 2px at silence,
  up to ~16px scaled by sample value; muted foreground color; history
  scrolls left, newest sample at the right edge.
- Plain spans + inline `height` style (same technique as the current
  4-bar mini waveform in `MicButton`). No canvas, no Web Audio changes.

## Edge cases

- **Cable drop mid-dictation:** debounced auto-`stop()` after 2.5s
  (unchanged, now inside `useDictation`). Pill border turns red via
  existing treatment; after the row swaps back, Mic renders disabled.
- **Mic unsupported / flag off:** no mic button; toolbar shows only Send.
- **Mic errors:** unchanged — `onError` → `MicErrorBanner` above pill.
- **Silence auto-stop:** `useSpeechToText` calls `stop()` on its own
  after ~2s of post-speech silence. The row swap is driven purely by
  `dictating`, so the toolbar returns to Mic/Send automatically with the
  transcript retained — same path as tapping ✓.
- **Send during dictation:** impossible by construction (Send unmounted).

## Testing (jest-rtl-patterns)

Update `Box/__tests__`:

- Toolbar renders Mic + Send below the input in normal mode.
- Pressing Mic swaps the row to WaveformStrip + ✕ + ✓.
- ✓ calls `stop()`; row returns to Mic/Send after finalizing completes.
- ✕ cancels, restores the pre-dictation text, and restores the row.
- Finalizing: both ✕ and ✓ disabled.
- Send-disable cases unchanged (no text, cable down).
- ChatBox renders without the removed `isListening` plumbing.
- ClearButton still cancels an active recording (via direct `cancel`).

## Out of scope

- No changes to `useSpeechToText` / `whisperTranscriber` internals.
- No changes to SuggestionCards, AutocompletePlugin, DateTimePicker.
- No ghost-preview transcript mode.
- No compact single-row layout variant.
