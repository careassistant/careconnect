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
function focus() {
  act(() => {
    mockEditor.registeredCommands.get("FOCUS_COMMAND")?.();
  });
}

function blur() {
  act(() => {
    mockEditor.registeredCommands.get("BLUR_COMMAND")?.();
  });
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
    act(() => l({ editorState: { read: (fn) => fn() } }));
  });
}

const ONE_MATCH = [{ label: "show customers", value: "show customers" }];
const TWO_MATCHES = [
  { label: "show customers", value: "show customers" },
  { label: "waiting customers", value: "waiting customers" },
];

// ── Setup ────────────────────────────────────────────────────────────────────
beforeEach(() => {
  jest.clearAllMocks();
  mockEditor.updateListeners.length = 0;
  mockEditor.registeredCommands.clear();

  useCareApp.mockReturnValue({ cableConnected: true });
  useHoldState.mockReturnValue({ active: "idle" });
  useCommandTemplates.mockReturnValue({ commandTemplates: [] });
  useAutocompleteSuggestions.mockReturnValue({ suggestions: [] });
  useTemplateMatches.mockReturnValue([]);
  seedText("");
});

// ── Tests ────────────────────────────────────────────────────────────────────
describe("SuggestionCards", () => {
  describe("visibility", () => {
    it("renders nothing when blurred (default state)", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      const { container } = render(<SuggestionCards />);
      expect(container).toBeEmptyDOMElement();
    });

    it("shows cards when focused, idle, connected, and matches exist", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      focus();
      expect(screen.getByRole("button")).toBeInTheDocument();
    });

    it("hides cards again after blur", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      const { container } = render(<SuggestionCards />);
      focus();
      expect(screen.getByRole("button")).toBeInTheDocument();
      blur();
      expect(container).toBeEmptyDOMElement();
    });

    it("renders nothing when hold is active (submit)", () => {
      useHoldState.mockReturnValue({ active: "submit" });
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      const { container } = render(<SuggestionCards />);
      focus();
      expect(container).toBeEmptyDOMElement();
    });

    it("renders nothing when hold is active (clear)", () => {
      useHoldState.mockReturnValue({ active: "clear" });
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      const { container } = render(<SuggestionCards />);
      focus();
      expect(container).toBeEmptyDOMElement();
    });

    it("renders nothing when disconnected", () => {
      useCareApp.mockReturnValue({ cableConnected: false });
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      const { container } = render(<SuggestionCards />);
      focus();
      expect(container).toBeEmptyDOMElement();
    });

    it("renders nothing when there are no matches", () => {
      useTemplateMatches.mockReturnValue([]);
      const { container } = render(<SuggestionCards />);
      focus();
      expect(container).toBeEmptyDOMElement();
    });

    it("renders on non-touch devices — visibility is not gated by isTouch", () => {
      // Spec: SuggestionCards shows for all devices. Touch detection lives in
      // the parent (index.jsx) for other components but SuggestionCards has no
      // internal isTouch check — it renders whenever focused+idle+connected.
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      focus();
      expect(screen.getByRole("button")).toBeInTheDocument();
    });
  });

  describe("card content", () => {
    it("renders one button per match", () => {
      useTemplateMatches.mockReturnValue(TWO_MATCHES);
      render(<SuggestionCards />);
      focus();
      expect(screen.getAllByRole("button")).toHaveLength(2);
    });

    it("highlights slot tokens with a styled span", () => {
      useTemplateMatches.mockReturnValue([
        { label: "queue [customer name]", value: "queue " },
      ]);
      render(<SuggestionCards />);
      focus();
      expect(screen.getByText("[customer name]")).toBeInTheDocument();
    });

    it("renders typed prefix in accent span and ghost suffix in zinc span", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      focus();
      // Seed rawText = "show" so the label "show customers" splits into
      // prefix "show" + ghost " customers"
      seedText("show");
      flushUpdateListeners();

      const button = screen.getByRole("button");
      const spans = button.querySelectorAll("span");
      expect(spans[0].textContent).toBe("show");
      expect(spans[1].textContent).toBe(" customers");
    });

    it("renders full label in a single accent span in palette mode (empty input)", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      // rawText is "" by default — palette mode
      focus();
      flushUpdateListeners();

      const button = screen.getByRole("button");
      // Single accent span wraps the entire label
      const accentSpan = button.querySelector("span[style]");
      expect(accentSpan).toBeTruthy();
      expect(accentSpan.textContent).toBe("show customers");
    });
  });

  describe("card interaction", () => {
    it("calls selectSuggestion with the match value on pointer down", () => {
      useTemplateMatches.mockReturnValue(ONE_MATCH);
      render(<SuggestionCards />);
      focus();
      const button = screen.getByRole("button");
      act(() => {
        button.dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).toHaveBeenCalledWith(mockEditor, "show customers");
    });

    it("calls selectSuggestion for the correct card when multiple exist", () => {
      useTemplateMatches.mockReturnValue(TWO_MATCHES);
      render(<SuggestionCards />);
      focus();
      const buttons = screen.getAllByRole("button");
      act(() => {
        buttons[1].dispatchEvent(
          new PointerEvent("pointerdown", { bubbles: true, cancelable: true }),
        );
      });
      expect(selectSuggestion).toHaveBeenCalledWith(mockEditor, "waiting customers");
    });
  });
});
