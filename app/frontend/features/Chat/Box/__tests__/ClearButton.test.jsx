import { act, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { HoldStateProvider, useHoldState } from "../HoldStateContext";
import { ClearButton } from "../ClearButton";

// jsdom does not implement PointerEvent; fall back to a MouseEvent-based polyfill
if (typeof window.PointerEvent === "undefined") {
  window.PointerEvent = class PointerEvent extends MouseEvent {
    constructor(type, props = {}) {
      super(type, props);
    }
  };
}

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({
    getTextContent: jest.fn(() => text),
    selectEnd: jest.fn(),
    clear: jest.fn(),
    append: jest.fn(),
  });
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => {
      l({ editorState: { read: (fn) => fn() } });
    });
  });
}

function HoldStateSpy() {
  const { active, progress } = useHoldState();
  return (
    <div
      data-testid="hold-state"
      data-active={active}
      data-progress={progress}
    />
  );
}

function renderButton({ isTouch, committedLines = [], onClearLines = jest.fn() } = {}) {
  return render(
    <HoldStateProvider>
      <HoldStateSpy />
      <ClearButton isTouch={isTouch} committedLines={committedLines} onClearLines={onClearLines} />
    </HoldStateProvider>,
  );
}

// Renders with a specific active hold state pre-seeded so the button sees a
// non-idle context right from mount (e.g. "submit" hold is already in progress).
function renderButtonWithActiveHold(activeValue) {
  const { useEffect } = require("react");
  function Seeder({ children }) {
    const { setHoldState } = useHoldState();
    useEffect(() => {
      setHoldState({ active: activeValue, progress: 0.5 });
    }, []); // eslint-disable-line react-hooks/exhaustive-deps
    return children;
  }
  return render(
    <HoldStateProvider>
      <HoldStateSpy />
      <Seeder>
        <ClearButton />
      </Seeder>
    </HoldStateProvider>,
  );
}

function holdState() {
  return screen.getByTestId("hold-state");
}

describe("ClearButton", () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
    window.__rafQueue = [];
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb);
      return window.__rafQueue.length;
    });
    window.cancelAnimationFrame = jest.fn();
    jest.clearAllMocks();
    document.body.dataset.chatPressHold = "true";
  });

  afterEach(() => {
    jest.useRealTimers();
    delete document.body.dataset.chatPressHold;
  });

  it("renders nothing when editor is empty", () => {
    seedText("");
    renderButton();
    flushUpdateListeners();
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
  });

  it("renders a button when editor has text", () => {
    seedText("hello");
    renderButton();
    flushUpdateListeners();
    expect(screen.getByRole("button", { name: /clear/i })).toBeInTheDocument();
  });

  it("renders the button for both touch and non-touch modes", () => {
    seedText("hello");
    const { unmount } = render(
      <HoldStateProvider>
        <ClearButton isTouch={true} />
      </HoldStateProvider>,
    );
    flushUpdateListeners();
    expect(screen.getByRole("button", { name: /clear/i })).toBeInTheDocument();
    unmount();

    render(
      <HoldStateProvider>
        <ClearButton isTouch={false} />
      </HoldStateProvider>,
    );
    flushUpdateListeners();
    expect(screen.getByRole("button", { name: /clear/i })).toBeInTheDocument();
  });

  it("does not clear editor on single pointer-down release", () => {
    seedText("hello");
    renderButton();
    flushUpdateListeners();

    const btn = screen.getByRole("button", { name: /clear/i });
    act(() => {
      btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    act(() => {
      jest.advanceTimersByTime(200);
    });
    act(() => {
      btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
    });

    expect(mockEditor.update).not.toHaveBeenCalled();
  });

  it("clears editor after the full 3-second hold", () => {
    seedText("hello");
    renderButton();
    flushUpdateListeners();

    const btn = screen.getByRole("button", { name: /clear/i });
    act(() => {
      btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    act(() => {
      jest.advanceTimersByTime(3250); // 150ms startDelay + 3100ms (> 3000ms duration)
      const cbs = window.__rafQueue;
      window.__rafQueue = [];
      cbs.forEach((cb) => cb(performance.now()));
    });

    expect(mockEditor.update).toHaveBeenCalled();
    expect(mockEditor.focus).toHaveBeenCalled();
  });

  describe("click behavior", () => {
    it("deletes one word backwards on click", async () => {
      const { $getSelection, $isRangeSelection } = require("lexical");
      const mockSelection = { deleteWord: jest.fn() };
      $getSelection.mockReturnValue(mockSelection);
      $isRangeSelection.mockReturnValue(true);

      seedText("hello world");
      renderButton();
      flushUpdateListeners();

      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime });
      await user.click(screen.getByRole("button", { name: /clear/i }));

      expect(mockEditor.update).toHaveBeenCalledTimes(1);
      expect(mockSelection.deleteWord).toHaveBeenCalledWith(true);
    });

    it("does not call deleteWord when selection is not a range selection", async () => {
      const { $getSelection, $isRangeSelection } = require("lexical");
      $getSelection.mockReturnValue({ deleteWord: jest.fn() });
      $isRangeSelection.mockReturnValue(false);

      seedText("hello");
      renderButton();
      flushUpdateListeners();

      const mockSelection = $getSelection();
      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime });
      await user.click(screen.getByRole("button", { name: /clear/i }));

      expect(mockEditor.update).toHaveBeenCalledTimes(1);
      expect(mockSelection.deleteWord).not.toHaveBeenCalled();
    });
  });

  describe("hold disabled by context", () => {
    it("does not start holding when another hold is already active (active='submit')", () => {
      seedText("hello");

      // Render with a pre-seeded "submit" hold active so the button's disabled
      // condition fires: active !== 'idle' && active !== 'clear'
      renderButtonWithActiveHold("submit");
      // Flush the update listener from useEditorHasText, then the useEffect
      // from Seeder that sets active='submit'
      flushUpdateListeners();
      act(() => {}); // allow the Seeder useEffect to flush

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3100);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      // Hold was disabled — editor must not have been cleared
      expect(mockEditor.update).not.toHaveBeenCalled();
      expect(mockEditor.focus).not.toHaveBeenCalled();
    });
  });

  describe("word deletion interval", () => {
    it("calls editor.update once after 250ms of holding", () => {
      seedText("hello world");
      renderButton();
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      // Flush startDelay first so React re-renders with action="holding" and
      // mounts the setInterval effect before we advance into the interval window.
      act(() => { jest.advanceTimersByTime(150); });
      act(() => { jest.advanceTimersByTime(250); });

      expect(mockEditor.update).toHaveBeenCalledTimes(1);
    });

    it("calls editor.update on each 250ms tick while holding", () => {
      seedText("a b c d e");
      renderButton();
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => { jest.advanceTimersByTime(150); }); // flush startDelay
      act(() => { jest.advanceTimersByTime(750); }); // 3 × 250ms ticks

      expect(mockEditor.update).toHaveBeenCalledTimes(3);
    });

    it("stops calling editor.update after pointer is released", () => {
      seedText("hello world");
      renderButton();
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(250);
      });

      const callsAfterFirstTick = mockEditor.update.mock.calls.length;

      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(500);
      });

      expect(mockEditor.update).toHaveBeenCalledTimes(callsAfterFirstTick);
    });
  });

  describe("hold state", () => {
    it("sets active to 'clear' when holding starts", () => {
      seedText("hello");
      renderButton();
      flushUpdateListeners();

      expect(holdState()).toHaveAttribute("data-active", "idle");

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(150); // flush startDelay before checking
      });

      expect(holdState()).toHaveAttribute("data-active", "clear");
    });

    it("resets active to 'idle' when pointer is released before completion", () => {
      seedText("hello");
      renderButton();
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(500);
      });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      });

      expect(holdState()).toHaveAttribute("data-active", "idle");
    });

    it("cancels hold and resets to idle when text runs out mid-hold", () => {
      seedText("hello");
      renderButton();
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });

      // Simulate all text being deleted while the hold is in progress
      seedText("");
      flushUpdateListeners();

      // Button disappears because cancel() transitions hold to idle, then
      // !hasText && !isHolding evaluates true → null render
      expect(screen.queryByRole("button", { name: /clear/i })).not.toBeInTheDocument();
      expect(holdState()).toHaveAttribute("data-active", "idle");
    });
  });

  describe("committed lines", () => {
    it("stays visible when committedLines is non-empty even with an empty active line", () => {
      seedText("");
      renderButton({ committedLines: ["show customers"] });
      flushUpdateListeners();

      expect(screen.getByRole("button", { name: /clear/i })).toBeInTheDocument();
    });

    it("calls onClearLines after the full 3-second hold", () => {
      const onClearLines = jest.fn();
      seedText("hello");
      renderButton({ committedLines: ["show customers"], onClearLines });
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3250);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      expect(onClearLines).toHaveBeenCalled();
    });
  });

  describe("press-and-hold disabled (flag off)", () => {
    beforeEach(() => {
      document.body.dataset.chatPressHold = "false";
    });

    it("labels the button 'Delete last word' instead of 'Hold to clear'", () => {
      seedText("hello");
      renderButton();
      flushUpdateListeners();
      expect(
        screen.getByRole("button", { name: /delete last word/i }),
      ).toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /hold to clear/i }),
      ).not.toBeInTheDocument();
    });

    it("still deletes one word backwards on click", async () => {
      const { $getSelection, $isRangeSelection } = require("lexical");
      const mockSelection = { deleteWord: jest.fn() };
      $getSelection.mockReturnValue(mockSelection);
      $isRangeSelection.mockReturnValue(true);

      seedText("hello world");
      renderButton();
      flushUpdateListeners();

      const user = userEvent.setup({ advanceTimers: jest.advanceTimersByTime });
      await user.click(
        screen.getByRole("button", { name: /delete last word/i }),
      );

      expect(mockEditor.update).toHaveBeenCalledTimes(1);
      expect(mockSelection.deleteWord).toHaveBeenCalledWith(true);
    });

    it("does not clear the editor on a full 3-second hold", () => {
      seedText("hello");
      renderButton();
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /delete last word/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3250);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      expect(mockEditor.update).not.toHaveBeenCalled();
      expect(mockEditor.focus).not.toHaveBeenCalled();
      expect(holdState()).toHaveAttribute("data-active", "idle");
    });
  });

  describe("cancel recording", () => {
    it("calls onCancelRecording after the full 3-second hold", () => {
      const onCancelRecording = jest.fn();
      seedText("hello");
      render(
        <HoldStateProvider>
          <ClearButton onCancelRecording={onCancelRecording} />
        </HoldStateProvider>,
      );
      flushUpdateListeners();

      const btn = screen.getByRole("button", { name: /clear/i });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      act(() => {
        jest.advanceTimersByTime(3250);
        const cbs = window.__rafQueue;
        window.__rafQueue = [];
        cbs.forEach((cb) => cb(performance.now()));
      });

      expect(onCancelRecording).toHaveBeenCalled();
    });
  });
});
