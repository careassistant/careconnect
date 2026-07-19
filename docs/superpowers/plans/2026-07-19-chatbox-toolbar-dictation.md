# ChatBox Toolbar Row + Dictation Mode Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restructure the chat composer pill into two rows (input on top, Mic/Send toolbar below) where pressing Mic morphs the toolbar into a waveform + ✕/✓ dictation strip.

**Architecture:** Dictation state lifts out of `MicButton` into a new `useDictation` hook owned by `Pill`, so the recording survives the toolbar row swapping its contents. New presentational components `Toolbar` and `WaveformStrip` render the two toolbar modes; `MicButton` becomes a dumb trigger.

**Tech Stack:** React 18, Lexical, Tailwind v4 (CSS-variable design tokens `--cc-*`), Jest + React Testing Library (jsdom), heroicons.

**Spec:** `docs/superpowers/specs/2026-07-19-chatbox-toolbar-dictation-ui-design.md`

## Global Constraints

- All work under `app/frontend/features/Chat/Box/`. Do NOT modify `useSpeechToText.js` or `whisperTranscriber.js`.
- Run Jest via: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/<file>` (never bare `npx jest` — the repo's test script wires `jest/jest.config.cjs`).
- Lint changed JS with: `./node_modules/.bin/eslint app/frontend/features/Chat/Box` (fix any new offenses).
- Test conventions (see existing `__tests__/MicButton.test.jsx`): manual CJS `jest.mock` factories; the global Lexical mock exports `mockEditor` from `"@lexical/react/LexicalComposerContext"`; user-visible assertions via roles/labels, not implementation details.
- Commit after each task with a gitmoji message (repo convention, e.g. `✨`, `♻️`, `🧪`). Commit permission granted for this session.
- Design tokens: reuse `--cc-input-icon-muted`, `--cc-accent`, `--cc-accent-text`, `--cc-accent-disabled`, `--cc-danger`. Buttons in the toolbar are `size-11` rounded-full, matching existing Mic/Send.
- The mic feature flag is `document.body.dataset.chatMic === "true"` — gating stays inside `MicButton`.

---

### Task 1: `useDictation` hook

**Files:**
- Create: `app/frontend/features/Chat/Box/useDictation.js`
- Test: `app/frontend/features/Chat/Box/__tests__/useDictation.test.js`

**Interfaces:**
- Consumes: `useSpeechToText({ onTranscriptChange, onError })` (existing), `selectSuggestion(editor, text)` (existing), `useCareApp().cableConnected`, `useLexicalComposerContext()`.
- Produces (later tasks rely on these exact names):
  `useDictation({ onError }) => { supported: bool, dictating: bool, finalizing: bool, amplitude: number, start(): void, stop(): void, cancel(): void, discard(): void }`
  - `start` captures the editor's current text as base, then starts recording.
  - `stop` = accept: final Whisper pass, transcript stays in input.
  - `cancel` = raw teardown, **no text restore** (for ClearButton, which clears the editor itself).
  - `discard` = teardown + restore the pre-dictation base text (for the ✕ button).

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Box/__tests__/useDictation.test.js`:

```js
import { renderHook, act } from "@testing-library/react";
import { useDictation } from "../useDictation";

let mockCableConnected = true;
jest.mock("../../CareAppContext", () => ({
  useCareApp: () => ({ cableConnected: mockCableConnected }),
}));

let mockHookState;
let lastHookArgs;
jest.mock("../useSpeechToText", () => ({
  useSpeechToText: jest.fn((args) => {
    lastHookArgs = args;
    return mockHookState;
  }),
}));

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

describe("useDictation", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockCableConnected = true;
    seedText("");
    mockHookState = {
      supported: true,
      isListening: false,
      isFinalizing: false,
      amplitude: 0,
      start: jest.fn(),
      stop: jest.fn(),
      cancel: jest.fn(),
    };
  });

  it("derives dictating from isListening || isFinalizing", () => {
    mockHookState.isFinalizing = true;
    const { result } = renderHook(() => useDictation());
    expect(result.current.dictating).toBe(true);
    expect(result.current.finalizing).toBe(true);
  });

  it("is not dictating when idle", () => {
    const { result } = renderHook(() => useDictation());
    expect(result.current.dictating).toBe(false);
  });

  it("start() captures base text and starts recording", () => {
    seedText("typed prefix");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    expect(mockHookState.start).toHaveBeenCalledTimes(1);
  });

  it("appends dictated text after the captured base text", () => {
    const { $createTextNode } = require("lexical");
    seedText("typed prefix");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    act(() => lastHookArgs.onTranscriptChange("dictated words", false));
    expect($createTextNode).toHaveBeenLastCalledWith("typed prefix dictated words");
  });

  it("inserts dictated text alone when the editor was empty", () => {
    const { $createTextNode } = require("lexical");
    seedText("");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    act(() => lastHookArgs.onTranscriptChange("just this", true));
    expect($createTextNode).toHaveBeenLastCalledWith("just this");
  });

  it("discard() cancels and restores the pre-dictation base text", () => {
    const { $createTextNode } = require("lexical");
    seedText("keep me");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    act(() => lastHookArgs.onTranscriptChange("noise", false));
    act(() => result.current.discard());
    expect(mockHookState.cancel).toHaveBeenCalledTimes(1);
    expect($createTextNode).toHaveBeenLastCalledWith("keep me");
  });

  it("cancel() tears down without restoring text", () => {
    const { $createTextNode } = require("lexical");
    seedText("typed");
    const { result } = renderHook(() => useDictation());
    act(() => result.current.start());
    $createTextNode.mockClear();
    act(() => result.current.cancel());
    expect(mockHookState.cancel).toHaveBeenCalledTimes(1);
    expect($createTextNode).not.toHaveBeenCalled();
  });

  it("passes onError through to useSpeechToText", () => {
    const onError = jest.fn();
    renderHook(() => useDictation({ onError }));
    act(() => lastHookArgs.onError("Microphone permission denied"));
    expect(onError).toHaveBeenCalledWith("Microphone permission denied");
  });

  it("calls stop() once a cable disconnect persists past the debounce window", () => {
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      const { rerender } = renderHook(() => useDictation());
      expect(mockHookState.stop).not.toHaveBeenCalled();

      mockCableConnected = false;
      rerender();
      expect(mockHookState.stop).not.toHaveBeenCalled();

      act(() => jest.advanceTimersByTime(2500));
      expect(mockHookState.stop).toHaveBeenCalledTimes(1);
    } finally {
      jest.useRealTimers();
    }
  });

  it("does not stop when the cable reconnects before the debounce elapses", () => {
    jest.useFakeTimers();
    try {
      mockHookState.isListening = true;
      const { rerender } = renderHook(() => useDictation());

      mockCableConnected = false;
      rerender();
      act(() => jest.advanceTimersByTime(1000));

      mockCableConnected = true;
      rerender();
      act(() => jest.advanceTimersByTime(2500));

      expect(mockHookState.stop).not.toHaveBeenCalled();
    } finally {
      jest.useRealTimers();
    }
  });

  it("does not stop on mount just because cableConnected starts false", () => {
    mockCableConnected = false;
    renderHook(() => useDictation());
    expect(mockHookState.stop).not.toHaveBeenCalled();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/useDictation.test.js`
Expected: FAIL — `Cannot find module '../useDictation'`

- [ ] **Step 3: Write the implementation**

Create `app/frontend/features/Chat/Box/useDictation.js`:

```js
import { useCallback, useEffect, useRef } from "react";
import { $getRoot } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { selectSuggestion } from "./suggestionUtils";
import { useSpeechToText } from "./useSpeechToText";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Owns the dictation session for the composer. Lives at Pill level (not in
// MicButton) because the toolbar row swaps its children while recording —
// the component that owns this state must survive that swap.
export function useDictation({ onError = () => {} } = {}) {
  const [editor] = useLexicalComposerContext();
  const { cableConnected } = useCareApp();
  const baseTextRef = useRef("");

  const handleTranscriptChange = useCallback(
    (transcript) => {
      const base = baseTextRef.current;
      const combined =
        base && transcript ? `${base} ${transcript}` : base || transcript;
      selectSuggestion(editor, combined);
    },
    [editor],
  );

  const {
    supported,
    isListening,
    isFinalizing,
    amplitude,
    start: startRecording,
    stop,
    cancel,
  } = useSpeechToText({ onTranscriptChange: handleTranscriptChange, onError });

  // Release the mic if the cable drops mid-session. Debounced rather than
  // immediate: ActionCable's ConnectionMonitor can force a reconnect (a
  // real, brief cableConnected false -> true blip) if the main thread is
  // busy running Whisper inference for longer than its stale-ping
  // threshold. Stopping on that leading edge would kill dictation on a
  // connection that was about to recover on its own. A graceful stop()
  // still runs one final transcription pass so dictated words remain in
  // the input for review once the connection returns.
  useEffect(() => {
    if (cableConnected || !isListening) return;
    const id = setTimeout(stop, 2500);
    return () => clearTimeout(id);
  }, [cableConnected, isListening, stop]);

  const start = useCallback(() => {
    editor.getEditorState().read(() => {
      baseTextRef.current = $getRoot().getTextContent().trim();
    });
    startRecording();
  }, [editor, startRecording]);

  // Raw cancel (no text restore) goes to ClearButton — it clears the
  // editor itself right after, so restoring base text there would
  // resurrect text into the editor it just cleared. The ✕ button uses
  // discard, which does restore: the raw cancel only suppresses future
  // transcript writes, and interim text already streamed into the editor
  // would otherwise remain.
  const discard = useCallback(() => {
    cancel();
    selectSuggestion(editor, baseTextRef.current);
  }, [cancel, editor]);

  return {
    supported,
    dictating: isListening || isFinalizing,
    finalizing: isFinalizing,
    amplitude,
    start,
    stop,
    cancel,
    discard,
  };
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/useDictation.test.js`
Expected: PASS (11 tests)

- [ ] **Step 5: Commit**

```bash
rtk git add app/frontend/features/Chat/Box/useDictation.js app/frontend/features/Chat/Box/__tests__/useDictation.test.js
rtk git commit -m "✨ Add useDictation hook owning composer dictation state"
```

---

### Task 2: `WaveformStrip` component

**Files:**
- Create: `app/frontend/features/Chat/Box/WaveformStrip.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/WaveformStrip.test.jsx`

**Interfaces:**
- Consumes: nothing project-specific (pure presentational).
- Produces: `<WaveformStrip amplitude={number} paused={bool} />` — scrolling amplitude history strip, `data-testid="waveform-strip"`. Task 3's Toolbar renders it with `amplitude={dictation.amplitude}` and `paused={dictation.finalizing}`.

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Box/__tests__/WaveformStrip.test.jsx`:

```jsx
import { render, screen, act } from "@testing-library/react";
import { WaveformStrip } from "../WaveformStrip";

describe("WaveformStrip", () => {
  beforeEach(() => {
    jest.useFakeTimers();
  });

  afterEach(() => {
    jest.useRealTimers();
  });

  it("renders the strip container", () => {
    render(<WaveformStrip amplitude={0} />);
    expect(screen.getByTestId("waveform-strip")).toBeInTheDocument();
  });

  it("accumulates one sample bar per interval tick", () => {
    render(<WaveformStrip amplitude={0.5} />);
    act(() => jest.advanceTimersByTime(300));
    const bars = screen.getByTestId("waveform-strip").querySelectorAll("span");
    expect(bars.length).toBe(3);
  });

  it("caps the history at 48 samples", () => {
    render(<WaveformStrip amplitude={0.5} />);
    act(() => jest.advanceTimersByTime(6000));
    const bars = screen.getByTestId("waveform-strip").querySelectorAll("span");
    expect(bars.length).toBe(48);
  });

  it("scales bar height with amplitude", () => {
    const { rerender } = render(<WaveformStrip amplitude={0} />);
    act(() => jest.advanceTimersByTime(100));
    rerender(<WaveformStrip amplitude={1} />);
    act(() => jest.advanceTimersByTime(100));
    const bars = screen.getByTestId("waveform-strip").querySelectorAll("span");
    expect(bars[0].style.height).toBe("2px");
    expect(bars[1].style.height).toBe("16px");
  });

  it("stops sampling and dims while paused", () => {
    const { rerender } = render(<WaveformStrip amplitude={0.5} />);
    act(() => jest.advanceTimersByTime(200));
    rerender(<WaveformStrip amplitude={0.5} paused />);
    act(() => jest.advanceTimersByTime(500));
    const strip = screen.getByTestId("waveform-strip");
    expect(strip.querySelectorAll("span").length).toBe(2);
    expect(strip.className).toContain("opacity-50");
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/WaveformStrip.test.jsx`
Expected: FAIL — `Cannot find module '../WaveformStrip'`

- [ ] **Step 3: Write the implementation**

Create `app/frontend/features/Chat/Box/WaveformStrip.jsx`:

```jsx
import { useEffect, useRef, useState } from "react";
import clsx from "clsx";

const SAMPLE_INTERVAL_MS = 100;
const MAX_SAMPLES = 48;
const MIN_BAR_PX = 2;
const MAX_BAR_PX = 16;

// Scrolling amplitude history: newest sample at the right edge, history
// drifting left — same span-with-inline-height technique as the old 4-bar
// mini waveform, just with a ring buffer of recent samples.
export function WaveformStrip({ amplitude, paused = false }) {
  const [samples, setSamples] = useState([]);
  // The interval callback reads the latest amplitude through a ref so the
  // interval itself isn't torn down and recreated on every amplitude tick.
  const amplitudeRef = useRef(amplitude);
  amplitudeRef.current = amplitude;

  useEffect(() => {
    if (paused) return;
    const id = setInterval(() => {
      setSamples((prev) => [
        ...prev.slice(-(MAX_SAMPLES - 1)),
        amplitudeRef.current,
      ]);
    }, SAMPLE_INTERVAL_MS);
    return () => clearInterval(id);
  }, [paused]);

  return (
    <div
      data-testid="waveform-strip"
      className={clsx(
        "flex h-4 flex-1 items-center justify-end gap-0.5 overflow-hidden",
        paused && "opacity-50",
      )}
    >
      {samples.map((amp, i) => (
        <span
          key={i}
          className="w-0.5 shrink-0 rounded-full bg-[var(--cc-input-icon-muted)]"
          style={{
            height: `${MIN_BAR_PX + amp * (MAX_BAR_PX - MIN_BAR_PX)}px`,
          }}
        />
      ))}
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/WaveformStrip.test.jsx`
Expected: PASS (5 tests)

- [ ] **Step 5: Commit**

```bash
rtk git add app/frontend/features/Chat/Box/WaveformStrip.jsx app/frontend/features/Chat/Box/__tests__/WaveformStrip.test.jsx
rtk git commit -m "✨ Add WaveformStrip scrolling amplitude history"
```

---

### Task 3: `MicButton` becomes a presentational trigger

**Files:**
- Modify: `app/frontend/features/Chat/Box/MicButton.jsx` (full rewrite, 101 → ~25 lines)
- Test: `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx` (full rewrite)

**Interfaces:**
- Consumes: nothing stateful (the old `useSpeechToText` wiring moved to `useDictation` in Task 1).
- Produces: `<MicButton supported={bool} disabled={bool} onPress={fn} />` — renders `null` when `!supported` or `document.body.dataset.chatMic !== "true"`; otherwise a `size-11` button labeled "Start dictation". Task 4's Toolbar renders it.

- [ ] **Step 1: Rewrite the test file**

Replace the entire contents of `app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx` with:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MicButton } from "../MicButton";

// State + transcript wiring moved to useDictation (see useDictation.test.js);
// MicButton is now a dumb trigger.
describe("MicButton", () => {
  beforeEach(() => {
    document.body.dataset.chatMic = "true";
  });

  it("renders null when speech-to-text is unsupported", () => {
    const { container } = render(
      <MicButton supported={false} onPress={jest.fn()} />,
    );
    expect(container).toBeEmptyDOMElement();
  });

  it("renders null when the chat-mic feature flag is disabled", () => {
    document.body.dataset.chatMic = "false";
    const { container } = render(<MicButton supported onPress={jest.fn()} />);
    expect(container).toBeEmptyDOMElement();
  });

  it("renders a start-dictation button", () => {
    render(<MicButton supported onPress={jest.fn()} />);
    expect(
      screen.getByRole("button", { name: /start dictation/i }),
    ).toBeInTheDocument();
  });

  it("calls onPress on click", async () => {
    const onPress = jest.fn();
    render(<MicButton supported onPress={onPress} />);
    await userEvent.click(screen.getByRole("button"));
    expect(onPress).toHaveBeenCalledTimes(1);
  });

  it("is disabled when the disabled prop is set", () => {
    render(<MicButton supported disabled onPress={jest.fn()} />);
    expect(screen.getByRole("button")).toBeDisabled();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: FAIL — old MicButton still calls `useSpeechToText` and ignores `onPress` (click test and disabled test fail).

- [ ] **Step 3: Rewrite the implementation**

Replace the entire contents of `app/frontend/features/Chat/Box/MicButton.jsx` with:

```jsx
import { MicrophoneIcon } from "@heroicons/react/20/solid";

// Dumb trigger — dictation state lives in useDictation at Pill level so it
// survives this button unmounting when the toolbar swaps to dictation mode.
export function MicButton({ supported, disabled = false, onPress }) {
  if (!supported || document.body.dataset.chatMic !== "true") return null;

  return (
    <button
      type="button"
      aria-label="Start dictation"
      title="Tap to speak"
      disabled={disabled}
      onClick={onPress}
      className="flex size-11 shrink-0 items-center justify-center rounded-full text-[var(--cc-input-icon-muted)] transition"
    >
      <MicrophoneIcon className="size-5" />
    </button>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx`
Expected: PASS (5 tests)

Note: `index.test.jsx` and the app itself are temporarily broken here (Pill still passes the old props) — that's expected mid-refactor and is fixed in Task 5. Do NOT run the full suite at this step.

- [ ] **Step 5: Commit**

```bash
rtk git add app/frontend/features/Chat/Box/MicButton.jsx app/frontend/features/Chat/Box/__tests__/MicButton.test.jsx
rtk git commit -m "♻️ Make MicButton a presentational trigger"
```

---

### Task 4: `Toolbar` component

**Files:**
- Create: `app/frontend/features/Chat/Box/Toolbar.jsx`
- Test: `app/frontend/features/Chat/Box/__tests__/Toolbar.test.jsx`

**Interfaces:**
- Consumes: `MicButton` (Task 3 signature), `SendButton` (Task 5 removes its `isListening` prop; until then Toolbar simply doesn't pass it), `WaveformStrip` (Task 2), `useCareApp().cableConnected`.
- Produces: `<Toolbar dictation={...} isTouch={bool} committedLines={[]} onSubmit={fn} onSubmitted={fn} />` where `dictation` is the full `useDictation` return object. Task 5's Pill renders it.
  - Normal mode: right-aligned MicButton + SendButton.
  - `dictation.dictating`: WaveformStrip + ✕ ("Discard dictation") + ✓ ("Accept dictation"); both disabled while `dictation.finalizing`.

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Chat/Box/__tests__/Toolbar.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { Toolbar } from "../Toolbar";
import { HoldStateProvider } from "../HoldStateContext";

let mockCableConnected = true;
jest.mock("../../CareAppContext", () => ({
  useCareApp: () => ({ cableConnected: mockCableConnected }),
}));

function makeDictation(overrides = {}) {
  return {
    supported: true,
    dictating: false,
    finalizing: false,
    amplitude: 0,
    start: jest.fn(),
    stop: jest.fn(),
    cancel: jest.fn(),
    discard: jest.fn(),
    ...overrides,
  };
}

function renderToolbar(dictation = makeDictation(), props = {}) {
  return render(
    <HoldStateProvider>
      <Toolbar
        dictation={dictation}
        isTouch={false}
        committedLines={[]}
        onSubmit={jest.fn()}
        onSubmitted={jest.fn()}
        {...props}
      />
    </HoldStateProvider>,
  );
}

describe("Toolbar", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockCableConnected = true;
    document.body.dataset.chatMic = "true";
  });

  it("renders mic and send in normal mode", () => {
    renderToolbar();
    expect(
      screen.getByRole("button", { name: /start dictation/i }),
    ).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /send/i })).toBeInTheDocument();
    expect(screen.queryByTestId("waveform-strip")).not.toBeInTheDocument();
  });

  it("starts dictation when the mic is pressed", async () => {
    const dictation = makeDictation();
    renderToolbar(dictation);
    await userEvent.click(
      screen.getByRole("button", { name: /start dictation/i }),
    );
    expect(dictation.start).toHaveBeenCalledTimes(1);
  });

  it("disables the mic while the cable is disconnected", () => {
    mockCableConnected = false;
    renderToolbar();
    expect(
      screen.getByRole("button", { name: /start dictation/i }),
    ).toBeDisabled();
  });

  it("swaps to waveform + discard/accept while dictating", () => {
    renderToolbar(makeDictation({ dictating: true }));
    expect(screen.getByTestId("waveform-strip")).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /discard dictation/i }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /accept dictation/i }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: /start dictation/i }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: /^send$/i }),
    ).not.toBeInTheDocument();
  });

  it("accept calls stop()", async () => {
    const dictation = makeDictation({ dictating: true });
    renderToolbar(dictation);
    await userEvent.click(
      screen.getByRole("button", { name: /accept dictation/i }),
    );
    expect(dictation.stop).toHaveBeenCalledTimes(1);
  });

  it("discard calls discard()", async () => {
    const dictation = makeDictation({ dictating: true });
    renderToolbar(dictation);
    await userEvent.click(
      screen.getByRole("button", { name: /discard dictation/i }),
    );
    expect(dictation.discard).toHaveBeenCalledTimes(1);
  });

  it("disables both dictation buttons while finalizing", () => {
    renderToolbar(makeDictation({ dictating: true, finalizing: true }));
    expect(
      screen.getByRole("button", { name: /discard dictation/i }),
    ).toBeDisabled();
    expect(
      screen.getByRole("button", { name: /accept dictation/i }),
    ).toBeDisabled();
  });

  it("renders only send when the mic is unsupported", () => {
    renderToolbar(makeDictation({ supported: false }));
    expect(
      screen.queryByRole("button", { name: /start dictation/i }),
    ).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: /send/i })).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/Toolbar.test.jsx`
Expected: FAIL — `Cannot find module '../Toolbar'`

- [ ] **Step 3: Write the implementation**

Create `app/frontend/features/Chat/Box/Toolbar.jsx`:

```jsx
import { CheckIcon, XMarkIcon } from "@heroicons/react/20/solid";
import { MicButton } from "./MicButton";
import { SendButton } from "./SendButton";
import { WaveformStrip } from "./WaveformStrip";
import { useCareApp } from "@/features/Chat/CareAppContext";

// Bottom row of the composer pill. Normal mode: Mic + Send right-aligned.
// Dictation mode: waveform strip with discard (✕) / accept (✓) — Mic and
// Send unmount entirely, which is why dictation state lives in useDictation
// at Pill level rather than inside MicButton.
export function Toolbar({
  dictation,
  isTouch,
  committedLines,
  onSubmit,
  onSubmitted,
}) {
  const { cableConnected } = useCareApp();

  if (dictation.dictating) {
    return (
      <div className="flex items-center gap-2">
        <WaveformStrip
          amplitude={dictation.amplitude}
          paused={dictation.finalizing}
        />
        <button
          type="button"
          aria-label="Discard dictation"
          title="Discard"
          disabled={dictation.finalizing}
          onClick={dictation.discard}
          className="flex size-11 shrink-0 items-center justify-center rounded-full text-[var(--cc-input-icon-muted)] transition hover:text-[var(--cc-danger)] disabled:opacity-50"
        >
          <XMarkIcon className="size-5" />
        </button>
        <button
          type="button"
          aria-label="Accept dictation"
          title="Accept"
          disabled={dictation.finalizing}
          onClick={dictation.stop}
          className="flex size-11 shrink-0 items-center justify-center rounded-full transition disabled:opacity-50"
          style={{
            background: dictation.finalizing
              ? "var(--cc-accent-disabled)"
              : "var(--cc-accent)",
            color: "var(--cc-accent-text)",
          }}
        >
          <CheckIcon className="size-5" />
        </button>
      </div>
    );
  }

  return (
    <div className="flex items-center justify-end gap-2">
      <MicButton
        supported={dictation.supported}
        disabled={!cableConnected}
        onPress={dictation.start}
      />
      <SendButton
        onSubmit={onSubmit}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmitted={onSubmitted}
      />
    </div>
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/Toolbar.test.jsx`
Expected: PASS (8 tests)

- [ ] **Step 5: Commit**

```bash
rtk git add app/frontend/features/Chat/Box/Toolbar.jsx app/frontend/features/Chat/Box/__tests__/Toolbar.test.jsx
rtk git commit -m "✨ Add composer Toolbar with dictation mode"
```

---

### Task 5: Wire the Pill — two-row layout, drop old plumbing

**Files:**
- Modify: `app/frontend/features/Chat/Box/index.jsx` (Pill + ChatBox)
- Modify: `app/frontend/features/Chat/Box/SendButton.jsx` (remove `isListening`)
- Test: `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx` (remove `isListening` cases)
- Test: `app/frontend/features/Chat/Box/__tests__/index.test.jsx` (add dictation integration tests)

**Interfaces:**
- Consumes: `useDictation` (Task 1), `Toolbar` (Task 4).
- Produces: final composer. `Pill` props lose `isListening`/`onListeningChange`; `ChatBox` loses its `isListening` state; `SendButton` loses its `isListening` prop.

- [ ] **Step 1: Remove `isListening` from SendButton and its tests**

In `app/frontend/features/Chat/Box/SendButton.jsx`:
- Remove `isListening = false,` from the props destructuring.
- Change the hold-gesture `disabled:` line to `disabled: !hasText || !cableConnected || (active !== "idle" && active !== "submit"),`
- Change `const disabled = !hasText || !cableConnected || isListening;` to `const disabled = !hasText || !cableConnected;`

In `app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`:
- Delete any test whose name or body references `isListening` (there is at least one "disabled while listening/dictating" case).
- Remove `isListening` from every `<SendButton ... />` render in the file.

- [ ] **Step 2: Run SendButton tests**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`
Expected: PASS

- [ ] **Step 3: Restructure `Pill` and `ChatBox` in `index.jsx`**

Replace the entire contents of `app/frontend/features/Chat/Box/index.jsx` with:

```jsx
import { useCallback, useEffect, useRef, useState } from "react";
import clsx from "clsx";
import { LexicalComposer } from "@lexical/react/LexicalComposer";
import { PlainTextPlugin } from "@lexical/react/LexicalPlainTextPlugin";
import { ContentEditable } from "@lexical/react/LexicalContentEditable";
import { HistoryPlugin } from "@lexical/react/LexicalHistoryPlugin";
import { LexicalErrorBoundary } from "@lexical/react/LexicalErrorBoundary";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { SubmitPlugin } from "./SubmitPlugin";
import { CommitLinePlugin } from "./CommitLinePlugin";
import { FocusPlugin } from "./FocusPlugin";
import { ClearButton } from "./ClearButton";
import { Toolbar } from "./Toolbar";
import { MicErrorBanner } from "./MicErrorBanner";
import { QueuedChips } from "./QueuedChips";
import { HoldStateProvider, useHoldState } from "./HoldStateContext";
import { AutocompletePlugin } from "./AutocompletePlugin";
import { DateTimePickerPlugin } from "./DateTimePickerPlugin";
import { CyclingPlaceholder } from "./CyclingPlaceholder";
import { SuggestionCards } from "./SuggestionCards";
import { useTouchDevice } from "./useTouchDevice";
import { useDictation } from "./useDictation";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { selectSuggestion } from "./suggestionUtils";

function EditablePlugin({ enabled }) {
  const [editor] = useLexicalComposerContext();
  useEffect(() => {
    editor.setEditable(enabled);
  }, [editor, enabled]);
  return null;
}

function RegisterEditorPlugin() {
  const [editor] = useLexicalComposerContext();
  const { registerChatEditor } = useCareApp();
  useEffect(() => {
    registerChatEditor((text) => selectSuggestion(editor, text));
    return () => registerChatEditor(null);
  }, [editor, registerChatEditor]);
  return null;
}

function DisconnectedBanner() {
  return (
    <div className="mx-4 mb-1 flex items-center gap-2 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-600 dark:bg-red-950 dark:text-red-400">
      <span aria-hidden="true">⚠</span>
      Connection lost — messages will resume when reconnected
    </div>
  );
}

const initialConfig = {
  namespace: "ChatBox",
  onError: (error) => {
    throw error;
  },
};

function Pill({
  focusRef,
  placeholderRef,
  onSubmit,
  minHeight,
  isTouch,
  committedLines,
  onCommitLine,
  onRemoveLine,
  onResetLines,
  onMicError,
}) {
  const { active } = useHoldState();
  const { cableConnected } = useCareApp();
  const dictation = useDictation({ onError: onMicError });

  return (
    <div
      className={clsx(
        "relative flex flex-col gap-1 rounded-2xl px-4 py-2",
        !cableConnected
          ? "animate-spin-border-red-shimmering"
          : active === "submit"
              ? "animate-spin-border-success"
              : active === "clear"
                ? "animate-spin-border-red"
                : "cc-input-pill",
      )}
      onClick={() => focusRef.current?.()}
    >
      <div className="flex items-start gap-2">
        <div
          className="flex-1 overflow-y-auto text-sm"
          style={{
            color: "var(--cc-input-text)",
            maxHeight: "240px",
          }}
        >
          <QueuedChips lines={committedLines} onRemove={onRemoveLine} />
          <div className="flex flex-col justify-center" style={{ minHeight }}>
            <div className="relative">
              <AutocompletePlugin
                isTouch={isTouch}
                onActiveChange={(active) => {
                  if (placeholderRef.current)
                    placeholderRef.current.style.display = active ? "none" : "";
                }}
              />
              <DateTimePickerPlugin />
              <PlainTextPlugin
                contentEditable={
                  <ContentEditable
                    className="outline-none [&>p]:m-0"
                    aria-placeholder="Type a message..."
                    placeholder={
                      <CyclingPlaceholder
                        placeholderRef={placeholderRef}
                        isTouch={isTouch}
                      />
                    }
                  />
                }
                ErrorBoundary={LexicalErrorBoundary}
              />
            </div>
          </div>
        </div>
        <ClearButton
          isTouch={isTouch}
          committedLines={committedLines}
          onClearLines={onResetLines}
          onCancelRecording={dictation.cancel}
        />
      </div>
      <HistoryPlugin />
      <FocusPlugin focusRef={focusRef} />
      <CommitLinePlugin onCommitLine={onCommitLine} />
      <SubmitPlugin
        onSubmit={onSubmit}
        committedLines={committedLines}
        onSubmitted={onResetLines}
      />
      <RegisterEditorPlugin />
      <EditablePlugin enabled={cableConnected} />
      <Toolbar
        dictation={dictation}
        isTouch={isTouch}
        committedLines={committedLines}
        onSubmit={onSubmit}
        onSubmitted={onResetLines}
      />
    </div>
  );
}

export function ChatBox({ onSubmit = () => {}, className = "", minHeight }) {
  const focusRef = useRef(null);
  const placeholderRef = useRef(null);
  const isTouch = useTouchDevice();
  const { cableConnected } = useCareApp();

  const [micError, setMicError] = useState(null);

  const [committedLines, setCommittedLines] = useState([]);
  const commitLine = useCallback(
    (text) => setCommittedLines((prev) => [...prev, text]),
    [],
  );
  const removeLine = useCallback(
    (index) => setCommittedLines((prev) => prev.filter((_, i) => i !== index)),
    [],
  );
  const resetLines = useCallback(() => setCommittedLines([]), []);

  const handleSubmit = useCallback(
    (text) => {
      onSubmit(text);
    },
    [onSubmit],
  );

  return (
    <div
      className={clsx("sticky bottom-0 px-4 pb-3", className)}
      style={{ background: "var(--cc-app-bg)" }}
    >
      <LexicalComposer initialConfig={initialConfig}>
        <HoldStateProvider>
          {!cableConnected && <DisconnectedBanner />}
          <MicErrorBanner
            message={micError}
            onDismiss={() => setMicError(null)}
          />
          <div className="relative mb-45">
            <Pill
              focusRef={focusRef}
              placeholderRef={placeholderRef}
              onSubmit={handleSubmit}
              minHeight={minHeight}
              isTouch={isTouch}
              committedLines={committedLines}
              onCommitLine={commitLine}
              onRemoveLine={removeLine}
              onResetLines={resetLines}
              onMicError={setMicError}
            />
            <SuggestionCards
              isTouch={isTouch}
              committedLines={committedLines}
            />
          </div>
        </HoldStateProvider>
      </LexicalComposer>
    </div>
  );
}
```

Diff highlights vs. the old file (for review): Pill is `flex flex-col gap-1` with an input row (`flex items-start gap-2`: editable area + ClearButton) and `<Toolbar>` at the bottom; `useDictation` called in Pill; `MicButton`/`SendButton` imports and inline renders removed (now inside Toolbar); `micCancelRef` deleted (`ClearButton` gets `dictation.cancel`); ChatBox's `isListening` state, `onListeningChange`, and `Pill`'s `isListening`/`onListeningChange` props deleted; unused `MicButton`/`SendButton` imports removed from index.

- [ ] **Step 4: Add dictation integration tests to `index.test.jsx`**

In `app/frontend/features/Chat/Box/__tests__/index.test.jsx`, add near the other `jest.mock` calls at the top (after the `HoldStateContext` mock):

```jsx
// jsdom has no getUserMedia, so the real hook reports supported: false and
// the mic never renders in the older tests below. Dictation tests override
// mockSpeechState to force a supported mic.
let mockSpeechState;
let lastSpeechArgs;
jest.mock("../useSpeechToText", () => ({
  useSpeechToText: jest.fn((args) => {
    lastSpeechArgs = args;
    return mockSpeechState;
  }),
}));
```

In the top-level `beforeEach`, add:

```jsx
    document.body.dataset.chatMic = "true";
    mockSpeechState = {
      supported: false,
      isListening: false,
      isFinalizing: false,
      amplitude: 0,
      start: jest.fn(),
      stop: jest.fn(),
      cancel: jest.fn(),
    };
```

Then add this describe block at the end of the file (inside `describe("ChatBox")`):

```jsx
  describe("toolbar dictation mode", () => {
    function renderWithMic() {
      mockSpeechState.supported = true;
      const view = renderChatBox();
      simulateConnected();
      return view;
    }

    it("renders mic and send in the toolbar in normal mode", () => {
      renderWithMic();
      expect(
        screen.getByRole("button", { name: /start dictation/i }),
      ).toBeInTheDocument();
      expect(screen.getByRole("button", { name: /send/i })).toBeInTheDocument();
      expect(screen.queryByTestId("waveform-strip")).not.toBeInTheDocument();
    });

    it("pressing the mic starts recording", async () => {
      renderWithMic();
      await userEvent.click(
        screen.getByRole("button", { name: /start dictation/i }),
      );
      expect(mockSpeechState.start).toHaveBeenCalledTimes(1);
    });

    it("shows waveform + discard/accept while listening, hiding mic and send", () => {
      mockSpeechState.isListening = true;
      renderWithMic();
      expect(screen.getByTestId("waveform-strip")).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /accept dictation/i }),
      ).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /discard dictation/i }),
      ).toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /start dictation/i }),
      ).not.toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /^send$/i }),
      ).not.toBeInTheDocument();
    });

    it("accept calls stop()", async () => {
      mockSpeechState.isListening = true;
      renderWithMic();
      await userEvent.click(
        screen.getByRole("button", { name: /accept dictation/i }),
      );
      expect(mockSpeechState.stop).toHaveBeenCalledTimes(1);
    });

    it("discard calls cancel()", async () => {
      mockSpeechState.isListening = true;
      renderWithMic();
      await userEvent.click(
        screen.getByRole("button", { name: /discard dictation/i }),
      );
      expect(mockSpeechState.cancel).toHaveBeenCalledTimes(1);
    });

    it("disables discard and accept while finalizing", () => {
      mockSpeechState.isListening = false;
      mockSpeechState.isFinalizing = true;
      renderWithMic();
      expect(
        screen.getByRole("button", { name: /accept dictation/i }),
      ).toBeDisabled();
      expect(
        screen.getByRole("button", { name: /discard dictation/i }),
      ).toBeDisabled();
    });
  });
```

- [ ] **Step 5: Run the ChatBox suites**

Run: `rtk npm test -- app/frontend/features/Chat/Box/__tests__/index.test.jsx app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx`
Expected: PASS. If a pre-existing `index.test.jsx` case fails, fix forward: the likely causes are (a) a test relying on mic markup that no longer exists — update it to the new roles, or (b) the new `useSpeechToText` mock changing visibility — keep `supported: false` as the default so older tests see no mic, exactly as before.

- [ ] **Step 6: Commit**

```bash
rtk git add app/frontend/features/Chat/Box/index.jsx app/frontend/features/Chat/Box/SendButton.jsx app/frontend/features/Chat/Box/__tests__/index.test.jsx app/frontend/features/Chat/Box/__tests__/SendButton.test.jsx
rtk git commit -m "♻️ Restructure composer pill into input row + toolbar row"
```

---

### Task 6: Full verification

**Files:** none new.

- [ ] **Step 1: Run the entire Chat feature test suite**

Run: `rtk npm test -- app/frontend/features/Chat`
Expected: PASS, no failures anywhere (ClearButton, SuggestionCards, plugins, etc. must be untouched).

- [ ] **Step 2: Lint**

Run: `./node_modules/.bin/eslint app/frontend/features/Chat/Box`
Expected: no errors. Fix any offenses in files this plan touched only.

- [ ] **Step 3: Update the knowledge graph**

Run: `graphify update .`

- [ ] **Step 4: Visual smoke check (manual, with the user)**

With `bin/dev` running and `VITE_HMR` set up per `vite.config.ts`, open the app chat: verify the two-row pill, press the mic, watch the waveform accumulate, ✓ keeps text, ✕ restores prior text. This step is a user-assisted check — report readiness and ask the user to try it.

- [ ] **Step 5: Commit any remaining fixes**

```bash
rtk git add -A app/frontend/features/Chat/Box
rtk git commit -m "🧪 Fix remaining chat composer suite fallout"
```

(Skip if the working tree is already clean.)
