# ChatBox — Mic Button / On-Device Speech-to-Text Design

**Date:** 2026-07-12
**Branch:** chat-box-ui-improvements
**Scope:** `app/frontend/features/Chat/Box/`

---

## Problem

The ChatBox composer only accepts typed input. Front-desk staff often want to dictate a quick note or command (e.g. "remind Mrs Santos about her four pm follow up") without stopping to type. There's no voice input path today.

This adds a mic button next to the existing Send/Clear buttons that lets a user dictate text into the composer, using fully on-device speech recognition — no audio ever leaves the browser.

---

## Why on-device (Whisper via transformers.js), not the browser's Web Speech API

The browser-native `SpeechRecognition` API was the first direction explored and gives free, native word-by-word live captions. It was set aside because in Chrome/Edge it typically streams microphone audio to the browser vendor's cloud for recognition — an unnecessary privacy exposure for an app whose chat traffic includes patient/customer names and appointment details (`Customer::Record`, `Patient::*`).

Instead, this uses **`@huggingface/transformers`** (already a dependency — see `app/frontend/features/Chat/classifier/embedder.js`) to run **`Xenova/whisper-tiny.en`** entirely in-browser via ONNX/WASM. Audio is captured, resampled, and transcribed on-device; nothing is sent to a server. This also means the mic button works on any browser with `getUserMedia`/`AudioContext` support (i.e. all evergreen browsers) rather than only the subset that implements `SpeechRecognition`.

The tradeoff: Whisper is a batch transcription model, not a streaming one, so "live" interim text is approximated by periodically re-transcribing the growing recording rather than getting true word-by-word results for free.

---

## What's changing

### 1. New mic button in the composer pill

A `MicButton` sits between the existing `ClearButton` and `SendButton` in `Pill` (`Box/index.jsx`), matching their visual conventions (rounded, `size-11`/`size-8` per device, disabled styling, same icon-button treatment).

**Idle → tap → Listening → tap (or model finishes on stop) → Stopped:**

- **Idle:** shows a static mic icon. Tapping starts a recording session.
- **Listening:** the pill gets the same red-tinted treatment used elsewhere for destructive/attention states; the mic icon itself morphs into a small animated 4-bar waveform, each bar's height driven by **real microphone amplitude** (via a Web Audio `AnalyserNode`) — a genuinely live indicator, not a fixed animation. The composer's active text shows the current best-guess transcript in the same muted/italic "interim" treatment used for autocomplete ghost text, updating roughly every 1.5–2 seconds as the growing recording is re-transcribed.
- **Stopped:** tapping the mic again (or the browser's own recording-end conditions) stops capture and enters a brief **finalizing** sub-state — the waveform animation stops, the mic button shows a busy/disabled treatment, and the previous interim text stays visible — while one final transcription pass runs over the complete recording (typically well under a second for `whisper-tiny.en` on a short dictation). When that pass completes, the interim text is replaced with the finalized transcript as normal editor text. Send stays disabled for the entire listening + finalizing span, only re-enabling once finalization completes.

Feature detection: `MicButton` renders `null` if `navigator.mediaDevices?.getUserMedia` or `window.AudioContext`/`window.webkitAudioContext` is unavailable. No config flag — pure capability check, same pattern as the rest of the file (`useTouchDevice`, `useEditorHasText`).

### 2. Text insertion behavior

- Dictated text is **appended** after whatever's already in the active line (typed text or a prior partial dictation), joined with a single space if the existing text is non-empty. Committed chip lines (`committedLines`, from the existing multi-line-queue feature) are untouched — dictation only ever affects the current active line, exactly like typing does.
- The base text is captured once, when listening starts; every interim/final update replaces only the dictated portion, never re-appends on top of itself.
- **Send is disabled while listening** (`SendButton`'s existing `disabled` logic gains an `isListening` condition) — a half-finished interim transcript should never be what gets sent. The existing hold-to-clear gesture (`ClearButton`) remains available during listening and, if completed, both clears the text and cancels the recording session.
- Mic is disabled whenever `cableConnected` is false, matching `SendButton`'s existing disabled condition — dictating into a composer that can't currently submit isn't useful.

### 3. Audio capture & transcription pipeline (`useSpeechToText` hook)

A new hook, `Box/useSpeechToText.js`, encapsulates:

- **Mic access:** `navigator.mediaDevices.getUserMedia({ audio: true })` on `start()`; the returned `MediaStream` is torn down on `stop()` or unmount.
- **Live amplitude:** an `AnalyserNode` attached to the stream feeds a `requestAnimationFrame` loop that computes a simple 0–1 amplitude value, exposed to `MicButton` to drive the waveform bars — independent of the transcription cadence, so the waveform never "waits" on a transcription pass.
- **Recording capture:** the stream is recorded (mechanism — `MediaRecorder` vs. an `AudioWorklet` PCM tap — is an implementation detail for the plan to pin; either must yield the full accumulated audio buffer on demand).
- **Periodic re-transcription:** every ~1.5–2s while listening, the growing buffer is resampled to 16kHz mono and passed to the Whisper pipeline; the result replaces the current interim transcript via an `onTranscriptChange(text, isFinal: false)` callback.
- **Finalization:** on `stop()`, one last transcription pass runs over the complete recording and fires `onTranscriptChange(text, isFinal: true)`.
- **Errors:** mic permission denial, no available input device, or a model load/inference failure all route to a single `onError(message)` callback and force a return to idle.

`MicButton` owns the "base text" concatenation logic and writes into the Lexical editor the same way `selectSuggestion()` does today (clear root, rebuild a paragraph from the combined text, place the cursor at the end) — reusing that existing helper rather than inventing a second text-insertion path.

### 4. Model provisioning

`Xenova/whisper-tiny.en` (English-only — this app has no locale files besides `en.yml`/`devise.en.yml`, and the smaller English-only model keeps the ~1.5–2s re-transcription cadence responsive) is self-hosted the same way `Xenova/multilingual-e5-small` already is: `bin/fetch-fe-model.mjs` is extended to also provision the Whisper model's config/tokenizer/ONNX files into `public/models/Xenova/whisper-tiny.en/` (gitignored, fetched once per environment via the existing `pnpm fetch:model`-style step). No new CDN dependency; the ORT wasm assets are already shared infrastructure.

English-only is the default, but `bin/fetch-fe-model.mjs` also provisions `Xenova/whisper-tiny` (the multilingual variant, same size class) into `public/models/Xenova/whisper-tiny/` alongside it, so both models are locally available. Switching which one `whisperTranscriber.js` loads is a single-line change to its `MODEL_ID` constant — no re-provisioning needed. This is a same-size swap (kept deliberately at the `tiny` tier to protect the re-transcription cadence); a larger multilingual model for better accuracy is a separate future decision, not part of this plan.

### 5. Warm-up

Following the existing `warmUp()` convention (`app/frontend/features/Chat/classifier/embedder.js`, invoked eagerly from `app/frontend/features/Chat/index.jsx`), the Whisper pipeline is also warmed up eagerly on `Chat` mount, so the model is already loading (or loaded) by the time a user first taps the mic — avoiding a cold-start delay on first use.

### 6. Error banner

Mic/model errors (permission denied, no input device, load/inference failure) show a transient inline banner, visually matching the existing `DisconnectedBanner` (small red bar with a short message), auto-dismissing after a few seconds. It renders independently of `DisconnectedBanner` — the two conditions (cable vs. mic) are unrelated and could theoretically both be true at once, in which case both banners stack.

---

## Components

### New

| File | Purpose |
|------|---------|
| `Box/MicButton.jsx` | Button component: idle/listening states, waveform rendering, wires `useSpeechToText` into the Lexical editor via the existing `selectSuggestion`-style text insertion. |
| `Box/useSpeechToText.js` | Hook: mic capture, live amplitude, periodic re-transcription, finalization, error surfacing. No Lexical/React-DOM coupling — pure state + callbacks. |
| `Box/whisperTranscriber.js` | Thin wrapper around the `@huggingface/transformers` pipeline for `Xenova/whisper-tiny.en` — lazy `warmUp()`/`isReady()`/`transcribe(audioFloat32Array)`, mirroring `classifier/embedder.js`'s shape so tests can mock it the same way (`jest.mock("../whisperTranscriber")`). |
| `Box/MicErrorBanner.jsx` | Transient error banner, same visual treatment as `DisconnectedBanner`. |

### Modified

| File | Change |
|------|--------|
| `Box/index.jsx` | `Pill` renders `<MicButton>` between `ClearButton` and `SendButton`; renders `<MicErrorBanner>` alongside `DisconnectedBanner`. |
| `Box/SendButton.jsx` | `disabled` gains an `isListening` condition (passed down from `Pill`/`ChatBox`). |
| `bin/fetch-fe-model.mjs` | Extended to also provision the Whisper model's files, alongside the existing e5-small provisioning. |
| `app/frontend/features/Chat/index.jsx` | Also calls the new Whisper wrapper's `warmUp()` on mount, alongside the existing classifier `warmUp()`. |

---

## Non-goals / out of scope

- No multi-language support — English-only, matching the app's current locale.
- No dictation into already-committed chip lines (editing a chip) — only the active line.
- No auto-submit after dictation — transcribed text always lands in the input for review, never sent automatically.
- No push-to-talk/hold gesture — tap-to-start/tap-to-stop only, consistent with the earlier decision that holding a button for the duration of a spoken sentence is poor UX.
- No streaming/incremental ASR model swap — the ~1.5–2s re-transcription cadence is an accepted approximation of "live," not true streaming recognition.

---

## Testing

- `useSpeechToText` and `MicButton` tests mock `Box/whisperTranscriber.js` directly (`jest.mock("../whisperTranscriber", () => ({ warmUp: jest.fn(), transcribe: jest.fn() }))`), the same pattern `classifyTurn.test.js` uses for `../embedder` — never mocking `@huggingface/transformers` itself.
- `navigator.mediaDevices.getUserMedia`, `window.AudioContext`/`AnalyserNode`, and `MediaRecorder` (or whichever capture primitive the plan settles on) are mocked at the global level, following the existing convention of mocking browser globals the jsdom test environment doesn't implement (e.g. `window.matchMedia` in `useTouchDevice`'s own tests).
- Feature-detection fallback (`MicButton` renders `null` when capture APIs are absent) gets an explicit test, mirroring how `SuggestionCards`/other conditionally-rendered components are tested today.
