import { act, render, screen } from "@testing-library/react";
import { AIMessage } from "../AIMessage";
import { AutocompleteProvider } from "../../AutocompleteContext";

// ── Module mocks ──────────────────────────────────────────────────────────────

jest.mock("../../CareAppContext", () => ({
  useCareApp: jest.fn(() => ({ perform: jest.fn(), setSending: jest.fn() })),
}));

jest.mock("../../AutocompleteContext", () => ({
  useAutocompleteSuggestions: jest.fn(() => ({
    suggestions: [],
    setSuggestions: jest.fn(),
  })),
  AutocompleteProvider: ({ children }) => children,
}));

// Controllable useHoldGesture — each test can reconfigure via mockReturnValue
jest.mock("../../Box/useHoldGesture", () => ({
  useHoldGesture: jest.fn(() => ({
    progress: 0,
    action: "idle",
    handlers: {
      onPointerDown: jest.fn(),
      onPointerUp: jest.fn(),
      onPointerLeave: jest.fn(),
      onPointerCancel: jest.fn(),
    },
  })),
}));

import { useCareApp } from "../../CareAppContext";
import { useAutocompleteSuggestions } from "../../AutocompleteContext";
import { useHoldGesture } from "../../Box/useHoldGesture";

// ── Helpers ───────────────────────────────────────────────────────────────────

const NOW = new Date().toISOString();

function buildMessage(overrides = {}) {
  return { text: "Hello from AI", time: NOW, ...overrides };
}

function renderAIMessage(props = {}) {
  const defaultProps = { message: buildMessage(), isLast: false };
  return render(<AIMessage {...defaultProps} {...props} />);
}

// ── Setup ─────────────────────────────────────────────────────────────────────

beforeEach(() => {
  jest.clearAllMocks();
  useCareApp.mockReturnValue({
    perform: jest.fn(),
    setSending: jest.fn(),
    cableConnected: true,
  });
  useHoldGesture.mockReturnValue({
    progress: 0,
    action: "idle",
    handlers: {
      onPointerDown: jest.fn(),
      onPointerUp: jest.fn(),
      onPointerLeave: jest.fn(),
      onPointerCancel: jest.fn(),
    },
  });
});

// ── Tests ─────────────────────────────────────────────────────────────────────

describe("AIMessage", () => {
  // ── Basic rendering ─────────────────────────────────────────────────────────

  describe("basic rendering", () => {
    it("renders the message text", () => {
      renderAIMessage();
      expect(screen.getByText("Hello from AI")).toBeInTheDocument();
    });

    it("renders the timestamp", () => {
      renderAIMessage();
      expect(screen.getByText(/ago|just now|today/i)).toBeInTheDocument();
    });

    it("does not render the avatar by default", () => {
      renderAIMessage();
      expect(screen.queryByText("AI")).not.toBeInTheDocument();
    });

    it("renders the AIAvatar when avatar prop is true", () => {
      renderAIMessage({ avatar: true });
      expect(screen.getByText("AI")).toBeInTheDocument();
    });

    it("does not render the avatar when avatar prop is false", () => {
      renderAIMessage({ avatar: false });
      expect(screen.queryByText("AI")).not.toBeInTheDocument();
    });
  });

  // ── Status icons ────────────────────────────────────────────────────────────

  describe("status icons", () => {
    it("renders an svg icon when status is 'idle' (no content.status)", () => {
      renderAIMessage({ message: buildMessage({ content: undefined }) });
      // RelativeTime renders children — idle shows an icon (svg)
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'confirmation' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "confirmation" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'done' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "done" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'failure' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "failure" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'abort' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "abort" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'in_progress' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "in_progress" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'waiting confirmation' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "waiting confirmation" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("renders an icon for 'invalid' status", () => {
      renderAIMessage({
        message: buildMessage({ content: { status: "invalid" } }),
      });
      const svgs = document.querySelectorAll("svg");
      expect(svgs.length).toBeGreaterThan(0);
    });

    it("falls back to idle config when content is absent", () => {
      // Should not crash with a missing status
      expect(() =>
        renderAIMessage({ message: buildMessage({ content: undefined }) }),
      ).not.toThrow();
    });
  });

  // ── isYesNo detection ───────────────────────────────────────────────────────

  describe("isYesNo detection", () => {
    const yesNoOptions = [{ value: "yes" }, { value: "no" }];

    it("renders the 'Hold to confirm' hint when options are yes/no and isLast=true", () => {
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      expect(screen.getByText("Hold to confirm")).toBeInTheDocument();
    });

    it("does NOT render the hint when isLast=false even with yes/no options", () => {
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: false,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });

    it("does NOT render the hint when options array is missing", () => {
      renderAIMessage({
        message: buildMessage({ content: {} }),
        isLast: true,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });

    it("does NOT render the hint when options has only one entry", () => {
      renderAIMessage({
        message: buildMessage({ content: { options: [{ value: "yes" }] } }),
        isLast: true,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });

    it("does NOT render the hint when options has more than 2 entries", () => {
      renderAIMessage({
        message: buildMessage({
          content: {
            options: [{ value: "yes" }, { value: "no" }, { value: "maybe" }],
          },
        }),
        isLast: true,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });

    it("does NOT render the hint when options are two entries but neither is 'yes'", () => {
      renderAIMessage({
        message: buildMessage({
          content: { options: [{ value: "ok" }, { value: "cancel" }] },
        }),
        isLast: true,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });

    it("does NOT render the hint when options include 'yes' but not 'no'", () => {
      renderAIMessage({
        message: buildMessage({
          content: { options: [{ value: "yes" }, { value: "maybe" }] },
        }),
        isLast: true,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });

    it("does NOT render the hint when content is absent", () => {
      renderAIMessage({
        message: buildMessage({ content: undefined }),
        isLast: true,
      });
      expect(screen.queryByText("Hold to confirm")).not.toBeInTheDocument();
    });
  });

  // ── useHoldGesture wiring ───────────────────────────────────────────────────
  //
  // disabled = cableConnected && (!isYesNo || !isLast)
  //   cableConnected=true,  not yes/no         → true  (disabled)
  //   cableConnected=true,  yes/no, !isLast    → true  (disabled)
  //   cableConnected=true,  yes/no,  isLast    → false (enabled)
  //   cableConnected=false, any                → false (short-circuit, enabled)

  describe("useHoldGesture wiring", () => {
    const yesNoOptions = [{ value: "yes" }, { value: "no" }];

    it("passes disabled=true when connected and message has no yes/no options", () => {
      renderAIMessage({
        message: buildMessage({ content: {} }),
        isLast: true,
      });
      const call = useHoldGesture.mock.calls[0][0];
      expect(call.disabled).toBe(true);
    });

    it("passes disabled=true when connected and isLast=false even with yes/no options", () => {
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: false,
      });
      const call = useHoldGesture.mock.calls[0][0];
      expect(call.disabled).toBe(true);
    });

    it("passes disabled=false when connected, yes/no options present, and isLast=true", () => {
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      const call = useHoldGesture.mock.calls[0][0];
      expect(call.disabled).toBe(false);
    });

    it("passes disabled=false when not connected regardless of isYesNo and isLast", () => {
      useCareApp.mockReturnValue({
        perform: jest.fn(),
        setSending: jest.fn(),
        cableConnected: false,
      });
      renderAIMessage({
        message: buildMessage({ content: {} }),
        isLast: false,
      });
      const call = useHoldGesture.mock.calls[0][0];
      expect(call.disabled).toBe(false);
    });

    it("passes disabled=false when not connected even with yes/no options and isLast=true", () => {
      useCareApp.mockReturnValue({
        perform: jest.fn(),
        setSending: jest.fn(),
        cableConnected: false,
      });
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      const call = useHoldGesture.mock.calls[0][0];
      expect(call.disabled).toBe(false);
    });

    it("passes duration=1000 to useHoldGesture", () => {
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      const call = useHoldGesture.mock.calls[0][0];
      expect(call.duration).toBe(1000);
    });

    it("onComplete calls setSending('yes') then perform('ask', { message: 'yes' })", () => {
      const perform = jest.fn();
      const setSending = jest.fn();
      useCareApp.mockReturnValue({ perform, setSending, cableConnected: true });

      // perform is called inside requestAnimationFrame — flush it synchronously
      jest.spyOn(window, "requestAnimationFrame").mockImplementation((cb) => {
        cb();
        return 0;
      });

      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });

      // Extract the onComplete callback passed to useHoldGesture
      const { onComplete } = useHoldGesture.mock.calls[0][0];

      act(() => {
        onComplete();
      });

      expect(setSending).toHaveBeenCalledWith("yes");
      expect(perform).toHaveBeenCalledWith("ask", { message: "yes" });

      window.requestAnimationFrame.mockRestore();
    });
  });

  // ── Progress bar ────────────────────────────────────────────────────────────

  describe("progress bar", () => {
    const yesNoOptions = [{ value: "yes" }, { value: "no" }];

    it("is not rendered when action is 'idle'", () => {
      useHoldGesture.mockReturnValue({
        progress: 0,
        action: "idle",
        handlers: {},
      });
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      // Progress bar has style width: 0% only when holding — when idle the
      // element itself is absent
      const bars = document.querySelectorAll('[style*="width"]');
      // None of those elements should be the progress bar (height h-0.5)
      const progressBar = Array.from(bars).find(
        (el) =>
          el.style.height === "" && el.classList.contains("bg-emerald-400"),
      );
      expect(progressBar).toBeUndefined();
    });

    it("is rendered when action is 'holding'", () => {
      useHoldGesture.mockReturnValue({
        progress: 0.5,
        action: "holding",
        handlers: {},
      });
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      const progressBar = document.querySelector(".bg-emerald-400");
      expect(progressBar).toBeInTheDocument();
    });

    it("sets width to progress * 100%", () => {
      useHoldGesture.mockReturnValue({
        progress: 0.6,
        action: "holding",
        handlers: {},
      });
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      const progressBar = document.querySelector(".bg-emerald-400");
      expect(progressBar.style.width).toBe("60%");
    });

    it("is still rendered when isLast=false if action is 'holding' and options are yes/no", () => {
      // The progress bar is gated by isYesNo && isHolding — not by isLast.
      // isLast only controls whether the hold gesture handlers are active (disabled prop).
      useHoldGesture.mockReturnValue({
        progress: 0.5,
        action: "holding",
        handlers: {},
      });
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: false,
      });
      expect(document.querySelector(".bg-emerald-400")).toBeInTheDocument();
    });

    it("is not rendered when options are not yes/no, even if action is 'holding'", () => {
      useHoldGesture.mockReturnValue({
        progress: 0.5,
        action: "holding",
        handlers: {},
      });
      renderAIMessage({
        message: buildMessage({ content: {} }),
        isLast: true,
      });
      expect(document.querySelector(".bg-emerald-400")).not.toBeInTheDocument();
    });
  });

  // ── setSuggestions behavior ─────────────────────────────────────────────────

  describe("setSuggestions behavior", () => {
    let setSuggestions;

    beforeEach(() => {
      setSuggestions = jest.fn();
      useAutocompleteSuggestions.mockReturnValue({
        suggestions: [],
        setSuggestions,
      });
    });

    it("calls setSuggestions with the raw options when isLast and more than 2 options", () => {
      const opts = [
        { value: "1", label: "Option A" },
        { value: "2", label: "Option B" },
        { value: "3", label: "Option C" },
      ];
      renderAIMessage({
        message: buildMessage({ content: { options: opts } }),
        isLast: true,
      });
      expect(setSuggestions).toHaveBeenCalledWith(opts);
    });

    it("calls setSuggestions([]) when isLast and options are exactly 2 (yes/no)", () => {
      const yesNoOptions = [{ value: "yes" }, { value: "no" }];
      renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      expect(setSuggestions).toHaveBeenCalledWith([]);
    });

    it("calls setSuggestions([]) when isLast and no options present", () => {
      renderAIMessage({ message: buildMessage({ content: {} }), isLast: true });
      expect(setSuggestions).toHaveBeenCalledWith([]);
    });

    it("does not call setSuggestions when isLast is false", () => {
      const opts = [
        { value: "1", label: "A" },
        { value: "2", label: "B" },
        { value: "3", label: "C" },
      ];
      renderAIMessage({
        message: buildMessage({ content: { options: opts } }),
        isLast: false,
      });
      expect(setSuggestions).not.toHaveBeenCalled();
    });
  });

  // ── Bubble classes ──────────────────────────────────────────────────────────
  //
  // The condition in the source is: `isLast && (!isStale || isYesNo)`
  //
  // `isStale` is a useCallback that RETURNS a function — the expression reads
  // `isStale` (the reference), not `isStale()` (the call). A function reference
  // is always truthy, so `!isStale` is always false. The condition simplifies to:
  //
  //   isLast && (false || isYesNo)  →  isLast && isYesNo
  //
  // Runtime behaviour:
  //   isLast=true,  isYesNo=true  → animate-spin-border
  //   isLast=true,  isYesNo=false → regular ring classes
  //   isLast=false, isYesNo=true  → regular ring classes
  //   isLast=false, isYesNo=false → regular ring classes

  describe("bubble classes", () => {
    const yesNoOptions = [{ value: "yes" }, { value: "no" }];

    it("applies animate-spin-border when isLast=true and options are yes/no", () => {
      const { container } = renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: true,
      });
      expect(
        container.querySelector(".animate-spin-border"),
      ).toBeInTheDocument();
    });

    it("does NOT apply animate-spin-border when isLast=true but no yes/no options (isStale ref is always truthy, !isStale always false)", () => {
      const { container } = renderAIMessage({ isLast: true });
      expect(
        container.querySelector(".animate-spin-border"),
      ).not.toBeInTheDocument();
    });

    it("applies regular ring classes when isLast=true but no yes/no options", () => {
      const { container } = renderAIMessage({ isLast: true });
      const bubble = container.querySelector(".bg-white.ring-1.ring-zinc-200");
      expect(bubble).toBeInTheDocument();
    });

    it("does NOT apply animate-spin-border when isLast=false even with yes/no options", () => {
      const { container } = renderAIMessage({
        message: buildMessage({ content: { options: yesNoOptions } }),
        isLast: false,
      });
      expect(
        container.querySelector(".animate-spin-border"),
      ).not.toBeInTheDocument();
    });

    it("applies regular ring classes when isLast=false", () => {
      const { container } = renderAIMessage({ isLast: false });
      const bubble = container.querySelector(".bg-white.ring-1.ring-zinc-200");
      expect(bubble).toBeInTheDocument();
    });
  });

  describe("parked tasks", () => {
    const withParked = {
      content: { tasks: [{ id: 1, label: "Start Neil?", status: "parked" }] },
    };

    it("surfaces a parked task on the last message", () => {
      renderAIMessage({ message: buildMessage(withParked), isLast: true });
      expect(screen.getByText("Start Neil?")).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /resume/i }),
      ).toBeInTheDocument();
    });

    it("does not surface parked tasks on an older (non-last) message", () => {
      renderAIMessage({ message: buildMessage(withParked), isLast: false });
      expect(screen.queryByText("Start Neil?")).not.toBeInTheDocument();
    });
  });
});
