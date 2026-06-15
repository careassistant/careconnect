import { act, render, screen } from "@testing-library/react";
import { useEffect } from "react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { HoldStateProvider } from "../HoldStateContext";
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

function renderButton() {
  return render(
    <HoldStateProvider>
      <ClearButton />
    </HoldStateProvider>,
  );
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

  it("clears editor after a 1500ms hold", () => {
    seedText("hello");
    renderButton();
    flushUpdateListeners();

    const btn = screen.getByRole("button", { name: /clear/i });
    act(() => {
      btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    act(() => {
      jest.advanceTimersByTime(1600);
      const cbs = window.__rafQueue;
      window.__rafQueue = [];
      cbs.forEach((cb) => cb(performance.now()));
    });

    expect(mockEditor.update).toHaveBeenCalled();
    expect(mockEditor.focus).toHaveBeenCalled();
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
