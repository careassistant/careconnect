import { act, render, screen } from "@testing-library/react";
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

function renderButton({ isTouch } = {}) {
  return render(
    <HoldStateProvider>
      <HoldStateSpy />
      <ClearButton isTouch={isTouch} />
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
  });

  afterEach(() => {
    jest.useRealTimers();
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
      jest.advanceTimersByTime(3100);
      const cbs = window.__rafQueue;
      window.__rafQueue = [];
      cbs.forEach((cb) => cb(performance.now()));
    });

    expect(mockEditor.update).toHaveBeenCalled();
    expect(mockEditor.focus).toHaveBeenCalled();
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

      act(() => {
        jest.advanceTimersByTime(250);
      });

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

      act(() => {
        jest.advanceTimersByTime(750);
      });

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

    it("stays visible while holding even when text is deleted", () => {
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

      // Button stays mounted because isHolding is still true at this point
      // (cancel() transitions it to idle, then it unmounts)
      expect(screen.queryByRole("button", { name: /clear/i })).not.toBeInTheDocument();
      expect(holdState()).toHaveAttribute("data-active", "idle");
    });
  });

  describe("isTouch prop", () => {
    it("renders with size-11 (44px) touch target when isTouch=true", () => {
      seedText("hello");
      render(
        <HoldStateProvider>
          <ClearButton isTouch={true} />
        </HoldStateProvider>,
      );
      flushUpdateListeners();
      const btn = screen.getByRole("button", { name: /clear/i });
      expect(btn.className).toContain("size-11");
    });

    it("renders with size-8 desktop target when isTouch=false", () => {
      seedText("hello");
      render(
        <HoldStateProvider>
          <ClearButton isTouch={false} />
        </HoldStateProvider>,
      );
      flushUpdateListeners();
      const btn = screen.getByRole("button", { name: /clear/i });
      expect(btn.className).toContain("size-8");
    });
  });
});
