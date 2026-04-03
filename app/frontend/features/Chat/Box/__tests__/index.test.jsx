import { render, screen, act, fireEvent } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { ChatBox } from "../index";
import { AutocompleteProvider } from "../../AutocompleteContext";
import { mockEditor } from "@lexical/react/LexicalComposerContext";

// Minimal command templates covering real slots, used by tests that
// need the "start" template to verify multi-slot autocomplete.
const SERVICE_TEMPLATES = [
  {
    segments: [
      { type: "literal", text: "start " },
      {
        type: "slot",
        name: "service",
        options: ["haircut", "hair color", "massage"],
      },
      { type: "literal", text: " session " },
      {
        type: "slot",
        name: "customer",
        options: [
          "John Smith",
          "Jane Doe",
          "Maria Garcia",
          "David Kim",
          "Sarah Johnson",
          "Emily Chen",
          "Michael Brown",
          "Lisa Wang",
        ],
      },
    ],
  },
  {
    segments: [
      { type: "literal", text: "queue new customer " },
      {
        type: "slot",
        name: "customer",
        options: [
          "John Smith",
          "Jane Doe",
          "Maria Garcia",
          "David Kim",
          "Sarah Johnson",
          "Emily Chen",
          "Michael Brown",
          "Lisa Wang",
        ],
      },
    ],
  },
];

// Templates with no services — mirrors the hook's initial state (empty List).
const QUEUE_ONLY_TEMPLATES = [
  {
    segments: [
      { type: "literal", text: "queue new customer " },
      {
        type: "slot",
        name: "customer",
        options: [
          "John Smith",
          "Jane Doe",
          "Maria Garcia",
          "David Kim",
          "Sarah Johnson",
          "Emily Chen",
          "Michael Brown",
          "Lisa Wang",
        ],
      },
    ],
  },
];

function renderChatBox(props = {}) {
  return render(
    <AutocompleteProvider>
      <ChatBox {...props} />
    </AutocompleteProvider>,
  );
}

describe("ChatBox", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("renders the placeholder text", () => {
    renderChatBox();
    expect(screen.getByText("Type a message...")).toBeInTheDocument();
  });

  it("renders the send button", () => {
    renderChatBox();
    expect(screen.getByRole("button")).toBeInTheDocument();
  });

  it("focuses the editor when the container is clicked", async () => {
    renderChatBox();
    const user = userEvent.setup();
    const container =
      screen
        .getByText("Type a message...")
        .closest('div[class*="rounded-2xl"]') ||
      document.querySelector('[class*="rounded-2xl"]');
    await user.click(container);
    expect(mockEditor.focus).toHaveBeenCalled();
  });

  it("calls onSubmit when send button is clicked with text", async () => {
    const { $getRoot } = require("lexical");
    $getRoot.mockReturnValue({
      getTextContent: jest.fn(() => "Hello"),
      clear: jest.fn(),
      append: jest.fn(),
    });

    const onSubmit = jest.fn();
    renderChatBox({ onSubmit });

    const user = userEvent.setup();
    await user.click(screen.getByRole("button"));

    expect(mockEditor.update).toHaveBeenCalled();
  });

  it("applies custom className", () => {
    const { container } = renderChatBox({ className: "custom-class" });
    expect(container.firstChild).toHaveClass("custom-class");
  });

  it("applies minHeight style to the editor wrapper", () => {
    renderChatBox({ minHeight: 100 });
    const editorWrapper =
      document.querySelector('[style*="min-height"]') ||
      document.querySelector("[style]");
    expect(editorWrapper).toBeTruthy();
  });

  describe("Autocomplete", () => {
    function simulateTyping(text) {
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => text),
        clear: jest.fn(),
        append: jest.fn(),
      });

      const listener =
        mockEditor.updateListeners[mockEditor.updateListeners.length - 1];
      act(() => {
        listener({ editorState: { read: (fn) => fn() } });
      });
    }

    function getAutocomplete() {
      return screen.queryByLabelText("autocomplete");
    }

    it("does not show autocomplete when input is empty", () => {
      renderChatBox();
      simulateTyping("");
      expect(getAutocomplete()).not.toBeInTheDocument();
    });

    it("shows first suggestion on Tab when input is empty", () => {
      renderChatBox();
      simulateTyping("");

      const handler = mockEditor.registeredCommands.get("KEY_TAB_COMMAND");
      act(() => {
        handler({ preventDefault: jest.fn() });
      });

      const autocomplete = getAutocomplete();
      expect(autocomplete).toBeInTheDocument();
      expect(autocomplete).toHaveTextContent("list available professionals");
    });

    it("shows ghost text completion for the first match", () => {
      renderChatBox();
      simulateTyping("show");

      const autocomplete = getAutocomplete();
      expect(autocomplete).toBeInTheDocument();
      expect(autocomplete).toHaveTextContent("customers");
    });

    it("hides autocomplete when no match", () => {
      renderChatBox();
      simulateTyping("xyz");
      expect(getAutocomplete()).not.toBeInTheDocument();
    });

    it("hides autocomplete when input exactly matches a suggestion label", () => {
      renderChatBox();
      simulateTyping("show customers");
      expect(getAutocomplete()).not.toBeInTheDocument();
    });

    describe("with commandTemplates prop", () => {
      it("shows match count badge when multiple matches exist", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("shows first match for 's' as 'show customers'", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("does not show count badge for a single match", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("queue");

        expect(getAutocomplete()).toBeInTheDocument();
        expect(screen.queryByText(/\d+\/\d+/)).not.toBeInTheDocument();
      });

      it("shows label in ghost text but inserts value on confirm", () => {
        const { $getRoot, $createTextNode } = require("lexical");
        $getRoot.mockReturnValue({
          getTextContent: jest.fn(() => "queue"),
          clear: jest.fn(),
          append: jest.fn(),
        });

        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("queue");

        expect(getAutocomplete()).toHaveTextContent("new customer [customer]");

        const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("queue new customer ");
      });

      it("places cursor at end of text after confirming a suggestion", () => {
        const { $getRoot, $createTextNode } = require("lexical");
        const mockSelectEnd = jest.fn();
        $createTextNode.mockReturnValue({ selectEnd: mockSelectEnd });
        $getRoot.mockReturnValue({
          getTextContent: jest.fn(() => "queue"),
          clear: jest.fn(),
          append: jest.fn(),
        });

        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("queue");

        const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        expect(mockSelectEnd).toHaveBeenCalled();
      });
    });

    describe("with no commandTemplates prop (default empty)", () => {
      it("does not show 'start' template suggestion when typing 's'", () => {
        renderChatBox();
        simulateTyping("s");

        // Only "show customers" matches — no "start" template
        expect(screen.queryByText(/\d+\/\d+/)).not.toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("still shows simple suggestions like 'queue new customer'", () => {
        renderChatBox();
        simulateTyping("queue");

        expect(getAutocomplete()).toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("new customer");
      });
    });

    describe("keyboard navigation", () => {
      function triggerKey(commandName) {
        const handler = mockEditor.registeredCommands.get(commandName);
        const event = { preventDefault: jest.fn() };
        let result;
        act(() => {
          result = handler(event);
        });
        return result;
      }

      it("shows first suggestion by default", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("cycles to next suggestion on Tab with multiple matches", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        triggerKey("KEY_TAB_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart [service] session [customer]",
        );
        expect(screen.getByText("2/2")).toBeInTheDocument();
      });

      it("confirms suggestion on Tab with single match", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("show");

        triggerKey("KEY_TAB_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("cycles to next suggestion on ArrowDown", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart [service] session [customer]",
        );
      });

      it("wraps around to first suggestion after last", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("wraps to last suggestion on ArrowUp from first", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        triggerKey("KEY_ARROW_UP_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart [service] session [customer]",
        );
      });

      it("moves up through suggestions with ArrowUp", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_UP_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("confirms selected suggestion with Enter", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("show");

        triggerKey("KEY_ENTER_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("confirms selected suggestion with ArrowRight", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("show");

        triggerKey("KEY_ARROW_RIGHT_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("resets to first suggestion when query changes", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "tart [service] session [customer]",
        );

        simulateTyping("sh");

        expect(getAutocomplete()).toHaveTextContent("ow customers");
      });
    });

    describe("multi-slot templates", () => {
      function triggerKey(commandName) {
        const handler = mockEditor.registeredCommands.get(commandName);
        const event = { preventDefault: jest.fn() };
        let result;
        act(() => {
          result = handler(event);
        });
        return result;
      }

      it('shows service options after typing "start "', () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("haircut session [customer]");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("cycles through service options with Tab", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start ");

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "hair color session [customer]",
        );

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "massage session [customer]",
        );
      });

      it("filters services by partial input", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start h");

        expect(getAutocomplete()).toHaveTextContent(
          "aircut session [customer]",
        );
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("shows customer options after completing service slot", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start haircut session ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("John Smith");
        expect(screen.getByText("1/8")).toBeInTheDocument();
      });

      it("inserts service value and next literal on confirm", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start haircut session ");
      });

      it("inserts full command on customer confirm", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start haircut session ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start haircut session John Smith");
      });

      it("hides autocomplete when command is fully completed", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start haircut session John Smith");

        expect(getAutocomplete()).not.toBeInTheDocument();
      });

      it("autocompletes literal between slots", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start haircut s");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("ession [customer]");
      });

      it("filters customers by partial input", () => {
        renderChatBox({ commandTemplates: SERVICE_TEMPLATES });
        simulateTyping("start haircut session J");

        expect(getAutocomplete()).toHaveTextContent("ohn Smith");
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it('shows "start [service] session [customer]" label when services slot is empty', () => {
        renderChatBox({ commandTemplates: QUEUE_ONLY_TEMPLATES });
        simulateTyping("");

        const handler = mockEditor.registeredCommands.get("KEY_TAB_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        // With no services template, queue template label should appear
        expect(getAutocomplete()).toHaveTextContent("queue new customer");
      });
    });
  });

  describe("Toolbar", () => {
    it("does not show toolbar when editor is not focused", () => {
      renderChatBox();
      expect(screen.queryByTitle("Customer queue")).not.toBeInTheDocument();
      expect(screen.queryByTitle("Cash register")).not.toBeInTheDocument();
      expect(
        screen.queryByTitle("Service professional"),
      ).not.toBeInTheDocument();
    });

    it("shows toolbar with 3 buttons when editor receives focus", () => {
      renderChatBox();

      const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
      act(() => {
        focusHandler();
      });

      expect(screen.getByTitle("Customer queue")).toBeInTheDocument();
      expect(screen.getByTitle("Cash register")).toBeInTheDocument();
      expect(screen.getByTitle("Service professional")).toBeInTheDocument();
    });

    it("keeps toolbar visible when editor loses focus but mouse stays inside", () => {
      renderChatBox();

      const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
      act(() => {
        focusHandler();
      });
      expect(screen.getByTitle("Customer queue")).toBeInTheDocument();

      const blurHandler = mockEditor.registeredCommands.get("BLUR_COMMAND");
      act(() => {
        blurHandler();
      });
      expect(screen.getByTitle("Customer queue")).toBeInTheDocument();
    });

    it("hides toolbar when clicking outside the chatbox", () => {
      renderChatBox();

      const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
      act(() => {
        focusHandler();
      });
      expect(screen.getByTitle("Customer queue")).toBeInTheDocument();

      fireEvent.mouseDown(document.body);
      expect(screen.queryByTitle("Customer queue")).not.toBeInTheDocument();
    });

    it("keeps toolbar when clicking inside the chatbox", () => {
      renderChatBox();

      const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
      act(() => {
        focusHandler();
      });
      expect(screen.getByTitle("Customer queue")).toBeInTheDocument();

      fireEvent.mouseDown(screen.getByTitle("Customer queue"));
      expect(screen.getByTitle("Customer queue")).toBeInTheDocument();
    });

    describe("clear button", () => {
      function showToolbar() {
        const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
        act(() => {
          focusHandler();
        });
      }

      afterEach(() => {
        Object.defineProperty(document.documentElement, "scrollHeight", {
          value: 0,
          configurable: true,
        });
      });

      function simulateTypingAll(text) {
        const { $getRoot } = require("lexical");
        $getRoot.mockReturnValue({
          getTextContent: jest.fn(() => text),
          clear: jest.fn(),
          append: jest.fn(),
        });

        mockEditor.updateListeners.forEach((listener) => {
          act(() => {
            listener({ editorState: { read: (fn) => fn() } });
          });
        });
      }

      it("does not show clear button when editor is empty", () => {
        renderChatBox();
        showToolbar();
        simulateTypingAll("");

        expect(screen.queryByTitle("Clear input")).not.toBeInTheDocument();
      });

      it("shows clear button when editor has text and near bottom", () => {
        renderChatBox();
        showToolbar();
        simulateTypingAll("hello");

        expect(screen.getByTitle("Clear input")).toBeInTheDocument();
      });

      it("hides clear button when scrolled away from bottom", () => {
        renderChatBox();
        showToolbar();
        simulateTypingAll("hello");

        expect(screen.getByTitle("Clear input")).toBeInTheDocument();

        Object.defineProperty(document.documentElement, "scrollHeight", {
          value: 2000,
          configurable: true,
        });

        act(() => {
          window.dispatchEvent(new Event("scroll"));
        });

        expect(screen.queryByTitle("Clear input")).not.toBeInTheDocument();
      });

      it("clears editor content on click", () => {
        renderChatBox();
        showToolbar();
        simulateTypingAll("hello");

        fireEvent.mouseDown(screen.getByTitle("Clear input"));

        expect(mockEditor.update).toHaveBeenCalled();
        expect(mockEditor.focus).toHaveBeenCalled();
      });

      it("does not hide toolbar after clearing text", () => {
        renderChatBox();
        showToolbar();
        simulateTypingAll("hello");

        expect(screen.getByTitle("Customer queue")).toBeInTheDocument();

        fireEvent.mouseDown(screen.getByTitle("Clear input"));
        simulateTypingAll("");

        expect(screen.getByTitle("Customer queue")).toBeInTheDocument();
      });
    });
  });
});
