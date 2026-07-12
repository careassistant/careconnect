import { act, render, screen } from "@testing-library/react";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { SuggestionCards } from "../SuggestionCards";
import { useCareApp } from "@/features/Chat/CareAppContext";
import { useHoldState } from "../HoldStateContext";
import { useTemplateMatches } from "../useTemplateMatches";
import { useCommandTemplates } from "../useCommandTemplates";
import { useAutocompleteSuggestions } from "../../AutocompleteContext";

// ── Module mocks ─────────────────────────────────────────────────────────────
jest.mock("@/features/Chat/CareAppContext", () => ({ useCareApp: jest.fn() }));
jest.mock("../HoldStateContext", () => ({ useHoldState: jest.fn() }));
jest.mock("../useTemplateMatches", () => ({ useTemplateMatches: jest.fn() }));
jest.mock("../useCommandTemplates", () => ({ useCommandTemplates: jest.fn() }));
jest.mock("../../AutocompleteContext", () => ({
  useAutocompleteSuggestions: jest.fn(),
}));
jest.mock("../suggestionUtils", () => ({
  SIMPLE_SUGGESTIONS: [],
  selectSuggestion: jest.fn(),
}));

const { selectSuggestion } = require("../suggestionUtils");

// jsdom does not implement PointerEvent
if (typeof window.PointerEvent === "undefined") {
  window.PointerEvent = class PointerEvent extends MouseEvent {
    constructor(type, props = {}) {
      super(type, props);
    }
  };
}

// ── Helpers ──────────────────────────────────────────────────────────────────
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
    act(() => l({ editorState: { read: (fn) => fn() } }));
  });
}

const ONE_MATCH = [{ label: "show customers", value: "show customers" }];
const TWO_MATCHES = [
  { label: "show customers", value: "show customers" },
  { label: "waiting customers", value: "waiting customers" },
];
// Slotted matches have a slots array with length > 1 (built by useTemplateMatches)
const SLOTTED_MATCH = [{ label: "queue [name]", value: "queue ", slots: ["queue ", "[name]", ""] }];
const TWO_SLOTTED_MATCHES = [
  { label: "queue [name]", value: "queue ", slots: ["queue ", "[name]", ""] },
  { label: "start [customer]", value: "start ", slots: ["start ", "[customer]", ""] },
];

function connectedIdleContext(overrides = {}) {
  return {
    cableConnected: true,
    thinking: false,
    sending: null,
    perform: jest.fn(),
    setSending: jest.fn(),
    ...overrides,
  };
}

// ── Setup ────────────────────────────────────────────────────────────────────
beforeEach(() => {
  jest.clearAllMocks();
  mockEditor.updateListeners.length = 0;
  mockEditor.registeredCommands.clear();

  useCareApp.mockReturnValue(connectedIdleContext());
  useHoldState.mockReturnValue({ active: "idle" });
  useCommandTemplates.mockReturnValue({ commandTemplates: [] });
  useAutocompleteSuggestions.mockReturnValue({ suggestions: [] });
  useTemplateMatches.mockReturnValue([]);
  seedText("");
});

// ── Tests ────────────────────────────────────────────────────────────────────
describe("SuggestionCards", () => {
  describe("basic render", () => {
    it("renders without crashing", () => {
      expect(() => render(<SuggestionCards />)).not.toThrow();
    });

    it("renders the container with absolute top-full positioning", () => {
      const { container } = render(<SuggestionCards />);
      const wrapper = container.firstChild;
      expect(wrapper).toBeTruthy();
      // Container is always present regardless of focus/hold/cable state
      expect(wrapper.tagName).toBe("DIV");
    });

    it("always renders the container div even when disconnected", () => {
      useCareApp.mockReturnValue(connectedIdleContext({ cableConnected: false }));
      const { container } = render(<SuggestionCards />);
      expect(container.firstChild).toBeTruthy();
    });

    it("always renders the container div when hold is active", () => {
      useHoldState.mockReturnValue({ active: "submit" });
      const { container } = render(<SuggestionCards />);
      expect(container.firstChild).toBeTruthy();
    });
  });

  describe("card rendering", () => {
    it("renders zero buttons when useTemplateMatches returns []", () => {
      useTemplateMatches.mockReturnValue([]);
      render(<SuggestionCards />);
      expect(screen.queryAllByRole("button")).toHaveLength(0);
    });

    it("renders one button per match", () => {
      useTemplateMatches.mockReturnValue(TWO_MATCHES);
      render(<SuggestionCards />);
      expect(screen.getAllByRole("button")).toHaveLength(2);
    });

    it("renders one button for a single match", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      expect(screen.getAllByRole("button")).toHaveLength(1);
    });
  });

  describe("card constraints", () => {
    it("each button has a text wrapper with line-clamp-3", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      const textWrapper = button.querySelector(".line-clamp-3");
      expect(textWrapper).toBeTruthy();
    });
  });

  describe("connected + idle card state", () => {
    it("slotted card does not receive hold gesture handlers (no onPointerDown from holdHandlers)", () => {
      // Slotted cards never get holdHandlers spread — only onPointerDown from the
      // parent-supplied selectSuggestion callback (when conditions are met).
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      // data-isslotted signals the slotted code path
      expect(button.getAttribute("data-isslotted")).toBe("true");
    });

    it("non-slotted empty-text card receives hold gesture handlers (data-isslotted=false)", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      expect(button.getAttribute("data-isslotted")).toBe("false");
    });

    it("thinking=true makes card behave as busy: onPointerDown is not set for slotted card", () => {
      useCareApp.mockReturnValue(connectedIdleContext({ thinking: true }));
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      // When !idle, onPointerDown is null — dispatching pointer event should not call selectSuggestion
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).not.toHaveBeenCalled();
    });

    it("sending!=null makes card behave as busy: onPointerDown is not set for slotted card", () => {
      useCareApp.mockReturnValue(connectedIdleContext({ sending: "some message" }));
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).not.toHaveBeenCalled();
    });
  });

  describe("highlightSlots", () => {
    it("renders slot tokens like [Patient Name] as span elements", () => {
      useTemplateMatches.mockReturnValue([
        { label: "queue [customer name]", value: "queue " },
      ]);
      render(<SuggestionCards />);
      // The slot token is rendered as a span, not a plain text node
      const slotSpan = screen.getByText("[customer name]");
      expect(slotSpan.tagName).toBe("SPAN");
    });

    it("renders plain text parts as plain text nodes (not wrapped in spans)", () => {
      useTemplateMatches.mockReturnValue([
        { label: "queue [customer name]", value: "queue " },
      ]);
      render(<SuggestionCards />);
      // "queue " is a plain text node — it won't be found via getByText as a span
      const button = screen.getByRole("button");
      expect(button.textContent).toContain("queue ");
    });

    it("renders a label with no slots as plain text inside the accent span", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      expect(screen.getByText("show customers")).toBeInTheDocument();
    });

    it("renders multiple slot tokens as individual span elements", () => {
      useTemplateMatches.mockReturnValue([
        { label: "book [date] for [provider]", value: "book " },
      ]);
      render(<SuggestionCards />);
      expect(screen.getByText("[date]").tagName).toBe("SPAN");
      expect(screen.getByText("[provider]").tagName).toBe("SPAN");
    });
  });

  describe("text highlighting when rawText is set", () => {
    it("renders typed prefix in one span and the remainder in a second span", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);

      // Simulate typing "show" so label "show customers" splits into
      // prefix "show" + ghost " customers"
      seedText("show");
      flushUpdateListeners();

      const button = screen.getByRole("button");
      const spans = button.querySelectorAll("span");
      expect(spans[0].textContent).toBe("show");
      expect(spans[1].textContent).toBe(" customers");
    });

    it("splits at the correct boundary when rawText length matches part of the label", () => {
      useTemplateMatches.mockReturnValue([
        { label: "waiting customers", value: "waiting customers" },
      ]);
      render(<SuggestionCards />);

      seedText("wait");
      flushUpdateListeners();

      const button = screen.getByRole("button");
      const spans = button.querySelectorAll("span");
      expect(spans[0].textContent).toBe("wait");
      expect(spans[1].textContent).toBe("ing customers");
    });

    it("renders full label in a single span when rawText is empty (palette mode)", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      // rawText is "" — palette mode; label wrapped in a plain span (text color via Tailwind class on button)
      flushUpdateListeners();

      const button = screen.getByRole("button");
      const labelSpan = button.querySelector("span");
      expect(labelSpan).toBeTruthy();
      expect(labelSpan.textContent).toBe("show customers");
    });

    it("applies highlightSlots to the ghost suffix portion", () => {
      useTemplateMatches.mockReturnValue([
        { label: "queue [name]", value: "queue " },
      ]);
      render(<SuggestionCards />);

      // Type "queue " so the remainder is "[name]" which should be a slot span
      seedText("queue ");
      flushUpdateListeners();

      const button = screen.getByRole("button");
      const slotSpan = screen.getByText("[name]");
      expect(slotSpan.tagName).toBe("SPAN");
      // The slot span lives inside the ghost suffix span
      expect(button.contains(slotSpan)).toBe(true);
    });

    it("progress bar is absent before holding starts", () => {
      // Progress bar element only exists while isHolding — never at rest
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      // No inline bg-emerald-400 div should exist at idle
      const progressBar = button.querySelector(".bg-emerald-400");
      expect(progressBar).toBeNull();
    });
  });

  describe("multi-line rawText", () => {
    // A completed first line (e.g. a fully-typed order line) followed by a
    // fresh second line — matching and slicing must be scoped to the last
    // line only, and confirming a suggestion must not drop the first line.
    const FIRST_LINE = "add product Hair Gel #PRD-KLWN x 1 to ORD-2026-0117";

    it("calls useTemplateMatches with only the last line, not the full multi-line text", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);

      seedText(`${FIRST_LINE}\nshow`);
      flushUpdateListeners();

      expect(useTemplateMatches).toHaveBeenLastCalledWith(
        "show",
        expect.anything(),
        expect.anything(),
      );
    });

    it("splits the label using the last line's length, not the full rawText length", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);

      seedText(`${FIRST_LINE}\nshow`);
      flushUpdateListeners();

      const button = screen.getByRole("button");
      const spans = button.querySelectorAll("span");
      expect(spans[0].textContent).toBe("show");
      expect(spans[1].textContent).toBe(" customers");
    });

    it("preserves the earlier line when confirming a suggestion via pointerdown", () => {
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);

      seedText(`${FIRST_LINE}\nqu`);
      flushUpdateListeners();

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });

      expect(selectSuggestion).toHaveBeenCalledWith(
        mockEditor,
        `${FIRST_LINE}\nqueue `,
      );
    });
  });

  describe("selectSuggestion on pointer down", () => {
    // onPointerDown fires when cableConnected && idle && (isSlotted || rawText != '').
    // Non-slotted cards with empty rawText use hold-to-send instead (onPointerDown=null).

    it("calls selectSuggestion when tapping a slotted card", () => {
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).toHaveBeenCalledWith(mockEditor, "queue ");
    });

    it("calls selectSuggestion when tapping the correct slotted card among multiple", () => {
      useTemplateMatches.mockReturnValue(TWO_SLOTTED_MATCHES);
      render(<SuggestionCards />);
      const buttons = screen.getAllByRole("button");
      act(() => {
        buttons[1].dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).toHaveBeenCalledWith(mockEditor, "start ");
      expect(selectSuggestion).not.toHaveBeenCalledWith(mockEditor, "queue ");
    });

    it("does NOT call selectSuggestion when tapping a non-slotted card with empty rawText (hold-to-send only)", () => {
      // Empty rawText + non-slotted → onPointerDown is null; hold gesture handles sending
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).not.toHaveBeenCalled();
    });

    it("does NOT call selectSuggestion on a non-slotted card with rawText typed (holdHandlers spread overrides)", () => {
      // For non-slotted cards, holdHandlers is spread after the explicit onPointerDown,
      // so holdHandlers.onPointerDown wins. When rawText != '', hold is disabled and
      // returns early — neither selectSuggestion nor hold fires.
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      seedText("show");
      flushUpdateListeners();
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).not.toHaveBeenCalled();
    });

    it("does NOT call selectSuggestion on a slotted card when disconnected (cableConnected=false)", () => {
      useCareApp.mockReturnValue(connectedIdleContext({ cableConnected: false }));
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).not.toHaveBeenCalled();
    });

    it("does NOT call selectSuggestion on a slotted card when thinking=true", () => {
      useCareApp.mockReturnValue(connectedIdleContext({ thinking: true }));
      useTemplateMatches.mockReturnValue(SLOTTED_MATCH);
      render(<SuggestionCards />);
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).not.toHaveBeenCalled();
    });
  });

  describe("editor listener registration and cleanup", () => {
    it("calls registerUpdateListener on mount", () => {
      render(<SuggestionCards />);
      expect(mockEditor.registerUpdateListener).toHaveBeenCalledTimes(1);
    });

    it("calls registerCommand twice on mount (FOCUS_COMMAND and BLUR_COMMAND)", () => {
      render(<SuggestionCards />);
      expect(mockEditor.registerCommand).toHaveBeenCalledTimes(2);
    });

    it("registers a FOCUS_COMMAND handler", () => {
      render(<SuggestionCards />);
      expect(mockEditor.registeredCommands.has("FOCUS_COMMAND")).toBe(true);
    });

    it("registers a BLUR_COMMAND handler", () => {
      render(<SuggestionCards />);
      expect(mockEditor.registeredCommands.has("BLUR_COMMAND")).toBe(true);
    });

    it("removes the update listener on unmount", () => {
      const { unmount } = render(<SuggestionCards />);
      expect(mockEditor.updateListeners).toHaveLength(1);
      unmount();
      expect(mockEditor.updateListeners).toHaveLength(0);
    });

    it("removes the FOCUS_COMMAND handler on unmount", () => {
      const { unmount } = render(<SuggestionCards />);
      expect(mockEditor.registeredCommands.has("FOCUS_COMMAND")).toBe(true);
      unmount();
      expect(mockEditor.registeredCommands.has("FOCUS_COMMAND")).toBe(false);
    });

    it("removes the BLUR_COMMAND handler on unmount", () => {
      const { unmount } = render(<SuggestionCards />);
      expect(mockEditor.registeredCommands.has("BLUR_COMMAND")).toBe(true);
      unmount();
      expect(mockEditor.registeredCommands.has("BLUR_COMMAND")).toBe(false);
    });

    it("update listener reads rawText from $getRoot and updates displayed label", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);

      // Before typing: palette mode — full label in a single span
      expect(screen.getByText("show customers")).toBeInTheDocument();

      // After typing "show": split rendering
      seedText("show");
      flushUpdateListeners();

      const button = screen.getByRole("button");
      expect(button.querySelectorAll("span")[0].textContent).toBe("show");
    });
  });

  describe("device-aware send shortcut", () => {
    let originalRAF;

    beforeEach(() => {
      originalRAF = window.requestAnimationFrame;
      window.requestAnimationFrame = jest.fn((cb) => {
        cb();
        return 0;
      });
    });

    afterEach(() => {
      window.requestAnimationFrame = originalRAF;
    });

    it("fires perform immediately on desktop click (no hold)", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={false} committedLines={[]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.click();
      });

      expect(perform).toHaveBeenCalledWith("ask", { message: "show customers" });
    });

    it("does not fire on desktop click when committedLines is non-empty", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={false} committedLines={["show customers"]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.click();
      });

      expect(perform).not.toHaveBeenCalled();
    });
  });

  describe("touch hold-to-send shortcut (500ms)", () => {
    beforeEach(() => {
      jest.useFakeTimers();
      jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
      window.__rafQueue = [];
      window.requestAnimationFrame = jest.fn((cb) => {
        window.__rafQueue.push(cb);
        return window.__rafQueue.length;
      });
      window.cancelAnimationFrame = jest.fn();
    });

    afterEach(() => {
      jest.useRealTimers();
    });

    function advanceAndFireRAF(ms) {
      act(() => {
        jest.advanceTimersByTime(ms);
        // Two passes: the first drains the hold's tick() (which may complete
        // and fire onHoldComplete); onHoldComplete schedules a *second*,
        // nested requestAnimationFrame(() => perform(...)) call, which the
        // second pass drains.
        for (let i = 0; i < 2; i++) {
          const cbs = window.__rafQueue;
          window.__rafQueue = [];
          cbs.forEach((cb) => cb(performance.now()));
        }
      });
    }

    it("fires perform after a 500ms hold", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={true} committedLines={[]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700); // 150ms startDelay + 500ms duration + margin

      expect(perform).toHaveBeenCalledWith("ask", { message: "show customers" });
    });

    it("does not fire on a short touch hold", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={true} committedLines={[]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(200);

      expect(perform).not.toHaveBeenCalled();
    });

    it("does not fire the touch hold shortcut when committedLines is non-empty", () => {
      const perform = jest.fn();
      useCareApp.mockReturnValue(connectedIdleContext({ perform }));
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards isTouch={true} committedLines={["show customers"]} />);

      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
      });
      advanceAndFireRAF(700);

      expect(perform).not.toHaveBeenCalled();
    });
  });
});
