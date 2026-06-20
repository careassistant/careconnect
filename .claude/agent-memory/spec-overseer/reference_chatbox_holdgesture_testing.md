---
name: reference_chatbox_holdgesture_testing
description: Key patterns for testing ChatBox hold-gesture components (SendButton, SuggestionCards) — RAF queue, stale isTouch test, onPointerDown conditions
metadata:
  type: reference
---

## HoldGesture test setup

`useHoldGesture` uses `setTimeout(startDelay=150ms)` + `requestAnimationFrame` RAF loop.
Fake timer tests must:
1. `jest.useFakeTimers()` in beforeEach
2. Polyfill `requestAnimationFrame` with a `window.__rafQueue` array
3. `advanceAndFireRAF(ms)` advances timers AND flushes the RAF queue in a single `act()`

```js
function advanceAndFireRAF(ms) {
  act(() => {
    jest.advanceTimersByTime(ms);
    const cbs = window.__rafQueue;
    window.__rafQueue = [];
    cbs.forEach((cb) => cb(performance.now()));
  });
}
```

Hold completes after 1000ms + 150ms startDelay = ~1150ms total; use 1100ms in tests (150ms elapsed before RAFs start).

## SuggestionButton onPointerDown conditions

`onPointerDown` is set when: `cableConnected && idle && (isSlotted || rawText != '')`.

- Non-slotted + empty rawText → `onPointerDown=null` (hold gesture handles sending)
- Non-slotted + rawText typed → `onPointerDown` IS set (selectSuggestion fires; hold disabled simultaneously)
- Slotted (any rawText) → `onPointerDown` IS set (selectSuggestion fires; no holdHandlers spread)
- disconnected OR thinking OR sending → `onPointerDown=null`

The old test claimed "holdHandlers take priority for non-slotted with rawText" which is WRONG.
The implementation condition `rawText != ''` means selectSuggestion fires for typed text.

## SendButton isTouch prop

`isTouch` prop exists in the component signature but the implementation does NOT change button size based on it — the button always has `size-11`. The old test checking `size-7` for `isTouch=false` was stale. Do not test size differences based on isTouch.

## HoldState integration

SendButton drives HoldStateContext: `active` → "submit" while holding, back to "idle" on release.
Test with a sibling `HoldStateReader` component inside the same `HoldStateProvider`.

## useCommandTemplates stale test

`queue new customer` templates were commented out in `enqueueCustomerTemplates()` (lines 256-267).
The active template text is `"queue customer "`. Do not test for `"queue new customer "`.

## available_providers vs all_providers

- `available_providers` = filtered by `availability == "available"` — used in: start template, transfer template
- `all_providers` = all providers regardless of availability — used in: enqueue template, attendance template
