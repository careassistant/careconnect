import { act, render, screen } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { HoldStateProvider } from "../HoldStateContext";
import { SendButton } from "../SendButton";

jest.mock("../../CareAppContext", () => ({
  useCareApp: () => ({ cableConnected: true }),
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
      <SendButton {...props} />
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
  });

  afterEach(() => {
    jest.useRealTimers();
  });

  it("does not call onSubmit on a short press", () => {
    const onSubmit = jest.fn();
    seedText("hello");
    renderSend({ onSubmit });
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

  it("calls onSubmit once after a 1000ms hold", () => {
    const onSubmit = jest.fn();
    seedText("hello world");
    renderSend({ onSubmit });
    flushUpdateListeners();

    const btn = screen.getByRole("button");
    act(() => {
      btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    advanceAndFireRAF(1100);

    expect(onSubmit).toHaveBeenCalledTimes(1);
    expect(onSubmit).toHaveBeenCalledWith("hello world");
  });

  it("does not fire when input is empty (disabled)", () => {
    const onSubmit = jest.fn();
    seedText("");
    renderSend({ onSubmit });
    flushUpdateListeners();

    const btn = screen.getByRole("button");
    act(() => {
      btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    advanceAndFireRAF(1100);

    expect(onSubmit).not.toHaveBeenCalled();
  });

  it("cancels when pointer leaves the button", () => {
    const onSubmit = jest.fn();
    seedText("hi");
    renderSend({ onSubmit });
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

  describe("isTouch prop", () => {
    it("renders with size-11 (44px) touch target when isTouch=true", () => {
      render(
        <HoldStateProvider>
          <SendButton isTouch={true} />
        </HoldStateProvider>,
      );
      const btn = screen.getByRole("button");
      expect(btn.className).toContain("size-11");
    });

    it("renders with size-7 desktop target when isTouch=false", () => {
      render(
        <HoldStateProvider>
          <SendButton isTouch={false} />
        </HoldStateProvider>,
      );
      const btn = screen.getByRole("button");
      expect(btn.className).toContain("size-7");
    });
  });
});
