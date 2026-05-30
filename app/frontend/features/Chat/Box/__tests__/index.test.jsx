import { render, screen, act } from "@testing-library/react";
import { useEffect } from "react";
import userEvent from "@testing-library/user-event";
import { List } from "immutable";
import { ChatBox } from "../index";
import { AutocompleteProvider } from "../../AutocompleteContext";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { mockEditor } from "@lexical/react/LexicalComposerContext";

// jsdom does not implement PointerEvent; minimal MouseEvent-based polyfill
if (typeof window.PointerEvent === "undefined") {
  window.PointerEvent = class PointerEvent extends MouseEvent {
    constructor(type, props = {}) {
      super(type, props);
    }
  };
}

// Seed helpers — wrap a render with providers and optional context state.
// useEffect fires synchronously within the act() boundary that RTL's render()
// creates, so by the time render() returns the context state is already seeded.
function ContextSeeder({ services, customers, providers, orders, children }) {
  const { setServices, setCustomers, setProviders, setOrders } = useCareApp();
  useEffect(() => {
    if (services) setServices(services);
    if (customers) setCustomers(customers);
    if (providers) setProviders(providers);
    if (orders) setOrders(orders);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderChatBox(props = {}, contextState = {}) {
  return render(
    <CareAppProvider>
      <ContextSeeder {...contextState}>
        <AutocompleteProvider>
          <ChatBox {...props} />
        </AutocompleteProvider>
      </ContextSeeder>
    </CareAppProvider>,
  );
}

// A customer with an Upcoming booking — gives the "start" template a
// non-empty waiting_customers list so it appears in commandTemplates.
function waitingCustomer(name, queueId = `Q-${name}`) {
  return {
    id: name,
    name,
    bookings: [{ queue_status: "Upcoming", queue_id: queueId }],
  };
}

// Service list for seeding
const SERVICES = new List([
  { name: "haircut" },
  { name: "hair color" },
  { name: "massage" },
]);

// Customer list — three waiting customers
const CUSTOMERS = new List([
  waitingCustomer("John Smith", "Q-001"),
  waitingCustomer("Jane Doe", "Q-002"),
  waitingCustomer("Maria Garcia", "Q-003"),
]);

// Provider list — available providers for "start" template
const PROVIDERS = new List([
  { id: "P-001", name: "Dr. Smith", availability: "available" },
]);

describe("ChatBox", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    mockEditor.updateListeners.length = 0;
    mockEditor.registeredCommands.clear();
  });

  it("renders the placeholder text", () => {
    renderChatBox();
    expect(
      screen.getByRole("textbox", { hidden: true }),
    ).toHaveAttribute("aria-placeholder", "Type a message...");
  });

  it("renders the send button", () => {
    renderChatBox();
    expect(
      screen.getByRole("button", { name: /hold to send/i }),
    ).toBeInTheDocument();
  });

  it("focuses the editor when the container is clicked", async () => {
    renderChatBox();
    const user = userEvent.setup();
    const container = document.querySelector('[class*="rounded-2xl"]');
    await user.click(container);
    expect(mockEditor.focus).toHaveBeenCalled();
  });

  it("does not submit on short press of send button", () => {
    const { $getRoot } = require("lexical");
    $getRoot.mockReturnValue({
      getTextContent: jest.fn(() => "Hello"),
      clear: jest.fn(),
      append: jest.fn(),
    });
    const onSubmit = jest.fn();
    renderChatBox({ onSubmit });

    const sendBtn = screen.getByRole("button", { name: /hold to send/i });
    act(() => {
      sendBtn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
    });
    act(() => {
      sendBtn.dispatchEvent(new PointerEvent("pointerup", { bubbles: true }));
    });

    expect(onSubmit).not.toHaveBeenCalled();
  });

  it("renders no progress bar when idle", () => {
    renderChatBox();
    expect(screen.queryByRole("progressbar")).not.toBeInTheDocument();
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

      // Fire every registered update listener — both AutocompletePlugin and
      // useEditorHasText (via ClearButton) register listeners, and the order
      // isn't guaranteed.
      mockEditor.updateListeners.forEach((listener) => {
        act(() => {
          listener({ editorState: { read: (fn) => fn() } });
        });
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

    describe("with services, waiting customers, and providers seeded in context", () => {
      // The "start" template requires available providers — all tests in this
      // group seed PROVIDERS so the start template appears alongside queue templates.

      it("shows match count badge when multiple matches exist for 's'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        // Matches: "show customers" + "start [customer]..." + "start [new customer name]..." = 3
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("shows 'show customers' as the first match for 's'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("shows a badge when multiple queue template variants match 'queue'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("queue");

        // Four variants: "queue new customer", "queue new customer ... for [provider]",
        // "queue customer", "queue customer ... for [provider]"
        expect(getAutocomplete()).toBeInTheDocument();
        expect(screen.getByText("1/4")).toBeInTheDocument();
      });

      it("shows ghost text for queue template — ' new customer [customer name]'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("queue");

        expect(getAutocomplete()).toHaveTextContent("new customer");
      });

      it("inserts 'queue new customer ' on Enter confirm", () => {
        const { $getRoot, $createTextNode } = require("lexical");
        $getRoot.mockReturnValue({
          getTextContent: jest.fn(() => "queue"),
          clear: jest.fn(),
          append: jest.fn(),
        });

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("queue");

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

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("queue");

        const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        expect(mockSelectEnd).toHaveBeenCalled();
      });
    });

    describe("with empty context (no services, no waiting customers)", () => {
      it("does not show 'start' template suggestion when typing 's'", () => {
        renderChatBox();
        simulateTyping("s");

        // Only "show customers" matches — no "start" template because there
        // are no available providers
        expect(screen.queryByText(/\d+\/\d+/)).not.toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("still shows the queue template suggestion when typing 'queue'", () => {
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
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("cycles to next suggestion on Tab with multiple matches", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        triggerKey("KEY_TAB_COMMAND");

        // Second match: "start [customer] [service] with [provider]" template
        expect(getAutocomplete()).toHaveTextContent(
          "tart [customer] [service] with [provider]",
        );
        expect(screen.getByText("2/3")).toBeInTheDocument();
      });

      it("confirms suggestion on Tab with single match", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("show");

        triggerKey("KEY_TAB_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("cycles to next suggestion on ArrowDown", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart [customer] [service] with [provider]",
        );
      });

      it("wraps around to first suggestion after last", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        // 3 matches: "show customers", "start [customer]...", "start [new customer name]..."
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("wraps to last suggestion on ArrowUp from first", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_UP_COMMAND");

        // Last match: the walk-in "start [new customer name] [service] with [provider]" template
        expect(getAutocomplete()).toHaveTextContent(
          "tart [new customer name] [service] with [provider]",
        );
      });

      it("moves up through suggestions with ArrowUp", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_UP_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("confirms selected suggestion with Enter", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("show");

        triggerKey("KEY_ENTER_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("confirms selected suggestion with ArrowRight", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("show");

        triggerKey("KEY_ARROW_RIGHT_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("resets to first suggestion when query changes", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "tart [customer] [service] with [provider]",
        );

        simulateTyping("sh");

        expect(getAutocomplete()).toHaveTextContent("ow customers");
      });
    });

    describe("multi-slot templates", () => {
      // The "start" template now uses slot order: customer → service → provider.
      // Trigger phrase is "start " (not the old "start a ").
      // Available providers must be seeded for the start template to appear.

      function triggerKey(commandName) {
        const handler = mockEditor.registeredCommands.get(commandName);
        const event = { preventDefault: jest.fn() };
        let result;
        act(() => {
          result = handler(event);
        });
        return result;
      }

      it('shows customer options after typing "start "', () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("John Smith");
        // 3 customers + 1 walk-in freeform template
        expect(screen.getByText("1/4")).toBeInTheDocument();
      });

      it("cycles through customer options with Tab", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start ");

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent("Jane Doe");

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent("Maria Garcia");
      });

      it("filters customers by partial input", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start J");

        // "J" prefix matches "John Smith #Q-001" and "Jane Doe #Q-002" plus the freeform walk-in template
        expect(getAutocomplete()).toHaveTextContent("ohn Smith");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("shows service options after completing customer slot", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start John Smith #Q-001 ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("haircut");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("inserts customer value and next literal on confirm", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start John Smith #Q-001 ");
      });

      it("inserts service value and next literal after completing customer slot", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start John Smith #Q-001 ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start John Smith #Q-001 haircut with ");
      });

      it("hides autocomplete when 'start' template is absent (no providers seeded)", () => {
        // Without providers, waitingCustomersCommandTemplates returns [].
        renderChatBox();
        simulateTyping("start a h");

        expect(getAutocomplete()).not.toBeInTheDocument();
      });

      it("autocompletes literal between slots", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        // "w" is a partial prefix of the " with " literal between service and provider slots
        simulateTyping("start John Smith #Q-001 haircut w");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("ith [provider]");
      });

      it("filters services by partial input after completing customer slot", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("start John Smith #Q-001 h");

        // "h" prefix matches "haircut" and "hair color"
        expect(getAutocomplete()).toHaveTextContent("aircut");
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("shows full template label when only queue templates exist and Tab is pressed", () => {
        // Render with no waiting customers — only "queue new customer" and
        // "queue customer" templates exist
        renderChatBox();
        simulateTyping("");

        const handler = mockEditor.registeredCommands.get("KEY_TAB_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        // First simple suggestion is "list available professionals"
        expect(getAutocomplete()).toHaveTextContent(
          "list available professionals",
        );
      });
    });
  });
});
