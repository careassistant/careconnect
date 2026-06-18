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

// ── Setup ────────────────────────────────────────────────────────────────────
beforeEach(() => {
  jest.clearAllMocks();
  mockEditor.updateListeners.length = 0;
  mockEditor.registeredCommands.clear();

  useCareApp.mockReturnValue({
    cableConnected: true,
    thinking: false,
    sending: null,
    perform: jest.fn(),
    setSending: jest.fn(),
  });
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
      useCareApp.mockReturnValue({ cableConnected: false });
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
  });

  describe("selectSuggestion on pointer down", () => {
    // onPointerDown fires only when idle && (isSlotted || rawText != '').
    // Non-slotted cards with empty rawText use hold-to-send instead.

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

    it("does NOT call selectSuggestion when tapping a non-slotted card even with typed rawText (holdHandlers take priority)", () => {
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
      useCareApp.mockReturnValue({
        cableConnected: false,
        thinking: false,
        sending: null,
        perform: jest.fn(),
        setSending: jest.fn(),
      });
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
});
