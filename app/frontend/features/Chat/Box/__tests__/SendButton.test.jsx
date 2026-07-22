import { act, render, screen } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { HoldStateProvider, useHoldState } from "../HoldStateContext";
import { SendButton } from "../SendButton";

// Provide a default connected context; individual tests override as needed.
let mockCableConnected = true;
jest.mock("../../CareAppContext", () => ({
  useCareApp: () => ({ cableConnected: mockCableConnected }),
}));

// jsdom does not implement PointerEvent; minimal MouseEvent-based polyfill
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

function renderSend(props = {}) {
  return render(
    <HoldStateProvider>
      <SendButton committedLines={[]} onSubmitted={jest.fn()} {...props} />
    </HoldStateProvider>,
  );
}

function advanceAndFireRAF(ms) {
  act(() => {
    jest.advanceTimersByTime(ms);
    const cbs = window.__rafQueue;
    window.__rafQueue = [];
    cbs.forEach((cb) => cb(performance.now()));
  });
}

describe("SendButton", () => {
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
    mockCableConnected = true;
    document.body.dataset.chatPressHold = "true";
    mockEditor.updateListeners.length = 0;
    mockEditor.registeredCommands.clear();
  });

  afterEach(() => {
    jest.useRealTimers();
    delete document.body.dataset.chatPressHold;
  });

  describe("accessibility", () => {
    it("has an accessible aria-label", () => {
      renderSend({ isTouch: true });
      const btn = screen.getByRole("button", { name: /hold to send/i });
      expect(btn).toBeInTheDocument();
    });

    it("has a title attribute", () => {
      renderSend({ isTouch: true });
      expect(screen.getByTitle("Hold to send")).toBeInTheDocument();
    });
  });

  describe("disabled state", () => {
    it("is disabled when editor has no text", () => {
      seedText("");
      renderSend();
      flushUpdateListeners();
      expect(screen.getByRole("button")).toBeDisabled();
    });

    it("is disabled when cable is disconnected even with text", () => {
      mockCableConnected = false;
      seedText("hello");
      renderSend();
      flushUpdateListeners();
      expect(screen.getByRole("button")).toBeDisabled();
    });

    it("is enabled when there is text and cable is connected", () => {
      seedText("hello");
      renderSend();
      flushUpdateListeners();
      expect(screen.getByRole("button")).not.toBeDisabled();
    });
  });

  describe("hold-to-send (touch)", () => {
    it("does not call onSubmit on a short press", () => {
      const onSubmit = jest.fn();
      seedText("hello");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(200);
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      });

      expect(onSubmit).not.toHaveBeenCalled();
    });

    it("calls onSubmit once after a 500ms hold", () => {
      const onSubmit = jest.fn();
      seedText("hello world");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700); // 150ms startDelay + 500ms duration + margin

      expect(onSubmit).toHaveBeenCalledTimes(1);
      expect(onSubmit).toHaveBeenCalledWith("hello world");
    });

    it("trims whitespace from text before passing to onSubmit", () => {
      const onSubmit = jest.fn();
      seedText("  trimmed  ");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(onSubmit).toHaveBeenCalledWith("trimmed");
    });

    it("does not fire when input is empty (disabled)", () => {
      const onSubmit = jest.fn();
      seedText("");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(onSubmit).not.toHaveBeenCalled();
    });

    it("does not fire when cable is disconnected (disabled)", () => {
      mockCableConnected = false;
      const onSubmit = jest.fn();
      seedText("hello");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(onSubmit).not.toHaveBeenCalled();
    });

    it("cancels when pointer leaves the button", () => {
      const onSubmit = jest.fn();
      seedText("hi");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(400);
      // React synthesises onPointerLeave from the bubbling `pointerout` event;
      // dispatching `pointerleave` alone is not observed by React's delegated listener.
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerout", { bubbles: true }));
      });
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerleave", { bubbles: true }));
      });
      advanceAndFireRAF(800);

      expect(onSubmit).not.toHaveBeenCalled();
    });
  });

  describe("send (desktop)", () => {
    it("calls onSubmit immediately on click, no hold required", () => {
      const onSubmit = jest.fn();
      seedText("hello world");
      renderSend({ onSubmit, isTouch: false });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.click();
      });

      expect(onSubmit).toHaveBeenCalledTimes(1);
      expect(onSubmit).toHaveBeenCalledWith("hello world");
    });

    it("does not submit on click when disabled (no text)", () => {
      const onSubmit = jest.fn();
      seedText("");
      renderSend({ onSubmit, isTouch: false });
      flushUpdateListeners();

      act(() => {
        screen.getByRole("button").click();
      });

      expect(onSubmit).not.toHaveBeenCalled();
    });
  });

  describe("committed lines", () => {
    it("is enabled when committedLines is non-empty even with an empty active line", () => {
      seedText("");
      renderSend({ committedLines: ["show customers"] });
      flushUpdateListeners();

      expect(screen.getByRole("button")).not.toBeDisabled();
    });

    it("joins committed lines with the active line and calls onSubmitted, on desktop click", () => {
      const onSubmit = jest.fn();
      const onSubmitted = jest.fn();
      seedText("show customers");
      renderSend({
        onSubmit,
        onSubmitted,
        isTouch: false,
        committedLines: ["start new customer jerry"],
      });
      flushUpdateListeners();

      act(() => {
        screen.getByRole("button").click();
      });

      expect(onSubmit).toHaveBeenCalledWith(
        "start new customer jerry\nshow customers",
      );
      expect(onSubmitted).toHaveBeenCalled();
    });
  });

  describe("HoldState integration", () => {
    // Verify that SendButton drives HoldStateContext active → 'submit' during hold.
    // We render a consumer sibling that reads HoldState so we can observe it.
    function HoldStateReader({ onState }) {
      const { active, progress } = useHoldState();
      onState({ active, progress });
      return null;
    }

    it("sets HoldState to 'submit' while holding", () => {
      const states = [];
      seedText("hello");
      render(
        <HoldStateProvider>
          <SendButton isTouch />
          <HoldStateReader onState={(s) => states.push(s)} />
        </HoldStateProvider>,
      );
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      // Advance past startDelay (150ms) to enter holding state
      advanceAndFireRAF(300);

      const holdingStates = states.filter((s) => s.active === "submit");
      expect(holdingStates.length).toBeGreaterThan(0);
    });

    it("resets HoldState to 'idle' after pointer up", () => {
      const states = [];
      seedText("hello");
      render(
        <HoldStateProvider>
          <SendButton isTouch />
          <HoldStateReader onState={(s) => states.push(s)} />
        </HoldStateProvider>,
      );
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(300);
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
      });

      const lastState = states[states.length - 1];
      expect(lastState.active).toBe("idle");
    });
  });

  describe("press-and-hold disabled (flag off)", () => {
    beforeEach(() => {
      document.body.dataset.chatPressHold = "false";
    });

    it("labels the button 'Send' on touch instead of 'Hold to send'", () => {
      seedText("hello");
      renderSend({ isTouch: true });
      flushUpdateListeners();
      expect(
        screen.getByRole("button", { name: /^send$/i }),
      ).toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /hold to send/i }),
      ).not.toBeInTheDocument();
    });

    it("sends immediately on tap (touch), without a hold", () => {
      const onSubmit = jest.fn();
      seedText("hello world");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      act(() => {
        screen.getByRole("button").click();
      });

      expect(onSubmit).toHaveBeenCalledTimes(1);
      expect(onSubmit).toHaveBeenCalledWith("hello world");
    });

    it("does not submit on a held pointer-press (touch)", () => {
      const onSubmit = jest.fn();
      seedText("hello");
      renderSend({ onSubmit, isTouch: true });
      flushUpdateListeners();

      const btn = screen.getByRole("button");
      act(() => {
        btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(onSubmit).not.toHaveBeenCalled();
    });
  });

  describe("button size", () => {
    it("renders with the compact size-8 target", () => {
      renderSend();
      const btn = screen.getByRole("button");
      expect(btn.className).toContain("size-8");
    });
  });
});
