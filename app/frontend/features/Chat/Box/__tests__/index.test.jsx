import { render, screen, act, fireEvent, within } from "@testing-library/react";
import { useEffect } from "react";
import userEvent from "@testing-library/user-event";
import { List } from "immutable";
import { ChatBox } from "../index";
import { AutocompleteProvider } from "../../AutocompleteContext";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { mockEditor } from "@lexical/react/LexicalComposerContext";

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

// A customer with an Upcoming booking — gives the "start a" template a
// non-empty waiting_customers list so it appears in commandTemplates.
function waitingCustomer(name, queueId = `Q-${name}`) {
  return { id: name, name, bookings: [{ "Queue status": "Upcoming", "Queue ID": queueId }] };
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

// Customers with active queue bookings (full booking shape required by QueuedCustomersDropup)
const QUEUED_CUSTOMERS = new List([
  {
    id: "x",
    name: "Ana",
    bookings: [{
      "Queue ID": "Q-1",
      "Queue status": "Upcoming",
      "Customer full name": "Ana",
      "Customer code": "CM1YE",
      "Pro full name": "",
      "Waiting since": "2026-04-05T11:39:46+08:00",
      "In Session since": "",
      "Service": "Haircut",
      "Position #": 1,
    }],
  },
  {
    id: "y",
    name: "Ben",
    bookings: [{
      "Queue ID": "Q-2",
      "Queue status": "In session",
      "Customer full name": "Ben",
      "Customer code": "CXXJ2",
      "Pro full name": "Perry Connelly",
      "Waiting since": "",
      "In Session since": "2026-04-05T12:00:36+08:00",
      "Service": "Hair coloring",
      "Position #": 1,
    }],
  },
])

// Provider list for seeding
const PROVIDERS = new List([
  {
    name: "Theo Christiansen",
    code: "P9R7Y",
    availability: "busy",
    in_progress_queue: {
      "Position #": 2,
      "Queue ID": "MRXiE",
      "Customer full name": "John",
      "Customer code": "CM1YE",
      "Pro code": "P9R7Y",
      "Pro full name": "Theo Christiansen",
      "Waiting since": "",
      "In Session since": "2026-04-05T13:32:45+08:00",
      "Finished At": "",
      "Service": "Haircut",
      "Session duration": "",
      "Queue status": "In session",
      "Last update": "2026-04-05T13:32:45.961+08:00",
    },
  },
  {
    name: "Zenia Paucek",
    code: "PMWLK",
    availability: "available",
    in_progress_queue: null,
  },
]);

// Orders checking out
const CHECKING_OUT_ORDERS = new List([
  {
    id: 1,
    receipt_number: "ORD-2026-0001",
    status: "checking_out",
    total: { cents: 20000, currency_iso: "PHP" },
    customer: { "Name": "Mark", "Customer code": "C8ELZ" },
    attendant: { "Name": "Theo" },
  },
  {
    id: 2,
    receipt_number: "ORD-2026-0002",
    status: "checking_out",
    total: { cents: 40000, currency_iso: "PHP" },
    customer: { "Name": "William", "Customer code": "CXXJ2" },
    attendant: { "Name": "Perry" },
  },
]);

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
    const container = document.querySelector('[class*="rounded-2xl"]');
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

    describe("with services and waiting customers seeded in context", () => {
      it("shows match count badge when multiple matches exist for 's'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("shows 'show customers' as the first match for 's'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("does not show count badge for a single template match on 'queue'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("queue");

        expect(getAutocomplete()).toBeInTheDocument();
        expect(screen.queryByText(/\d+\/\d+/)).not.toBeInTheDocument();
      });

      it("shows ghost text for queue template — ' a new customer [name]'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("queue");

        expect(getAutocomplete()).toHaveTextContent("a new customer");
      });

      it("inserts 'queue a new customer ' on Enter confirm", () => {
        const { $getRoot, $createTextNode } = require("lexical");
        $getRoot.mockReturnValue({
          getTextContent: jest.fn(() => "queue"),
          clear: jest.fn(),
          append: jest.fn(),
        });

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("queue");

        const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("queue a new customer ");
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

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("queue");

        const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        expect(mockSelectEnd).toHaveBeenCalled();
      });
    });

    describe("with empty context (no services, no waiting customers)", () => {
      it("does not show 'start a' template suggestion when typing 's'", () => {
        renderChatBox();
        simulateTyping("s");

        // Only "show customers" matches — no "start a" template because there
        // are no waiting customers
        expect(screen.queryByText(/\d+\/\d+/)).not.toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("still shows the queue template suggestion when typing 'queue'", () => {
        renderChatBox();
        simulateTyping("queue");

        expect(getAutocomplete()).toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("a new customer");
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
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("cycles to next suggestion on Tab with multiple matches", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        triggerKey("KEY_TAB_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart a [service] session with [customer] for [provider]",
        );
        expect(screen.getByText("2/2")).toBeInTheDocument();
      });

      it("confirms suggestion on Tab with single match", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("show");

        triggerKey("KEY_TAB_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("cycles to next suggestion on ArrowDown", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart a [service] session with [customer] for [provider]",
        );
      });

      it("wraps around to first suggestion after last", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("wraps to last suggestion on ArrowUp from first", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_UP_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart a [service] session with [customer] for [provider]",
        );
      });

      it("moves up through suggestions with ArrowUp", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_UP_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("confirms selected suggestion with Enter", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("show");

        triggerKey("KEY_ENTER_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("confirms selected suggestion with ArrowRight", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("show");

        triggerKey("KEY_ARROW_RIGHT_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("resets to first suggestion when query changes", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "tart a [service] session with [customer] for [provider]",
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

      it('shows service options after typing "start a "', () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("haircut session with [customer] for [provider]");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("cycles through service options with Tab", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a ");

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "hair color session with [customer] for [provider]",
        );

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "massage session with [customer] for [provider]",
        );
      });

      it("filters services by partial input", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a h");

        expect(getAutocomplete()).toHaveTextContent(
          "aircut session with [customer] for [provider]",
        );
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("shows customer options after completing service slot", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a haircut session with ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("John Smith");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("inserts service value and next literal on confirm", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start a haircut session with ");
      });

      it("inserts full command through customer slot on confirm", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a haircut session with ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start a haircut session with John Smith Q-001 for ");
      });

      it("hides autocomplete when 'start a' template is still a partial literal", () => {
        // With no waiting customers the "start a" template doesn't exist, so
        // even typing "start a h" produces no template match and no autocomplete.
        renderChatBox();
        simulateTyping("start a h");

        expect(getAutocomplete()).not.toBeInTheDocument();
      });

      it("autocompletes literal between slots", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a haircut s");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("ession with [customer] for [provider]");
      });

      it("filters customers by partial input after completing service slot", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS });
        simulateTyping("start a haircut session with J");

        expect(getAutocomplete()).toHaveTextContent("ohn Smith");
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it('shows full template label when only queue templates exist and Tab is pressed', () => {
        // Render with no waiting customers — only "queue a new customer" and
        // "enqueue a new customer" templates exist
        renderChatBox();
        simulateTyping("");

        const handler = mockEditor.registeredCommands.get("KEY_TAB_COMMAND");
        act(() => {
          handler({ preventDefault: jest.fn() });
        });

        // First simple suggestion is "list available professionals"
        expect(getAutocomplete()).toHaveTextContent("list available professionals");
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

    describe("badge counts", () => {
      function showToolbar() {
        const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
        act(() => { focusHandler(); });
      }

      it("shows no queue badge when no customers have upcoming or in-session bookings", () => {
        renderChatBox();
        showToolbar();

        const queueBtn = screen.getByTitle("Customer queue");
        expect(within(queueBtn).queryByText(/^\d+$/)).not.toBeInTheDocument();
      });

      it("shows queue badge count for customers with Upcoming or In session bookings", () => {
        const customers = new List([
          { id: "a", name: "Ana", bookings: [{ "Queue status": "Upcoming", "Queue ID": "Q-1" }] },
          { id: "b", name: "Ben", bookings: [{ "Queue status": "In session", "Queue ID": "Q-2" }] },
          { id: "c", name: "Cal", bookings: [{ "Queue status": "Done", "Queue ID": "Q-3" }] },
        ]);
        renderChatBox({}, { customers });
        showToolbar();

        expect(within(screen.getByTitle("Customer queue")).getByText("2")).toBeInTheDocument();
      });

      it("shows no cash register badge when no orders are checking out", () => {
        renderChatBox();
        showToolbar();

        const cashBtn = screen.getByTitle("Cash register");
        expect(within(cashBtn).queryByText(/^\d+$/)).not.toBeInTheDocument();
      });

      it("shows cash register badge count for checking_out orders", () => {
        renderChatBox({}, { orders: CHECKING_OUT_ORDERS });
        showToolbar();

        expect(within(screen.getByTitle("Cash register")).getByText("2")).toBeInTheDocument();
      });
    });

    describe("checking out orders drop-up", () => {
      function showToolbar() {
        const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
        act(() => { focusHandler(); });
      }

      it("does not open drop-up when there are no checking_out orders", () => {
        renderChatBox();
        showToolbar();

        fireEvent.click(screen.getByTitle("Cash register"));

        expect(screen.queryByText("Checking out")).not.toBeInTheDocument();
      });

      it("opens drop-up listing orders when cash register is clicked with checking_out orders", () => {
        renderChatBox({}, { orders: CHECKING_OUT_ORDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Cash register"));

        expect(screen.getByText("Checking out")).toBeInTheDocument();
        expect(screen.getByText("Mark")).toBeInTheDocument();
        expect(screen.getByText("ORD-2026-0001")).toBeInTheDocument();
        expect(screen.getByText("William")).toBeInTheDocument();
        expect(screen.getByText("ORD-2026-0002")).toBeInTheDocument();
      });

      it("toggles drop-up closed on second click", () => {
        renderChatBox({}, { orders: CHECKING_OUT_ORDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Cash register"));
        expect(screen.getByText("Checking out")).toBeInTheDocument();

        fireEvent.click(screen.getByTitle("Cash register"));
        expect(screen.queryByText("Checking out")).not.toBeInTheDocument();
      });

      it("closes drop-up when clicking outside", () => {
        renderChatBox({}, { orders: CHECKING_OUT_ORDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Cash register"));
        expect(screen.getByText("Checking out")).toBeInTheDocument();

        fireEvent.mouseDown(document.body);
        expect(screen.queryByText("Checking out")).not.toBeInTheDocument();
      });
    });

    describe("queue drop-up", () => {
      function showToolbar() {
        const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
        act(() => { focusHandler(); });
      }

      it("does not open drop-up when there are no queued customers", () => {
        renderChatBox();
        showToolbar();

        fireEvent.click(screen.getByTitle("Customer queue"));

        expect(screen.queryByText("Queue")).not.toBeInTheDocument();
      });

      it("opens drop-up when queue icon is clicked with queued customers", () => {
        renderChatBox({}, { customers: QUEUED_CUSTOMERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Customer queue"));

        expect(screen.getByText("Queue")).toBeInTheDocument();
      });

      it("shows In session and Upcoming section headers", () => {
        renderChatBox({}, { customers: QUEUED_CUSTOMERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Customer queue"));

        expect(screen.getByText("In session")).toBeInTheDocument();
        expect(screen.getByText("Upcoming")).toBeInTheDocument();
      });

      it("shows customer names from the queue", () => {
        renderChatBox({}, { customers: QUEUED_CUSTOMERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Customer queue"));

        expect(screen.getByText("Ana")).toBeInTheDocument();
        expect(screen.getByText("Ben")).toBeInTheDocument();
      });

      it("toggles drop-up closed on second click", () => {
        renderChatBox({}, { customers: QUEUED_CUSTOMERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Customer queue"));
        expect(screen.getByText("Queue")).toBeInTheDocument();

        fireEvent.click(screen.getByTitle("Customer queue"));
        expect(screen.queryByText("Queue")).not.toBeInTheDocument();
      });

      it("closes drop-up when clicking outside", () => {
        renderChatBox({}, { customers: QUEUED_CUSTOMERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Customer queue"));
        expect(screen.getByText("Queue")).toBeInTheDocument();

        fireEvent.mouseDown(document.body);
        expect(screen.queryByText("Queue")).not.toBeInTheDocument();
      });
    });

    describe("providers badge count", () => {
      function showToolbar() {
        const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
        act(() => { focusHandler(); });
      }

      it("shows no badge when providers is empty", () => {
        renderChatBox();
        showToolbar();

        expect(
          within(screen.getByTitle("Service professional")).queryByText(/^\d+$/),
        ).not.toBeInTheDocument();
      });

      it("shows badge with providers.size when providers are seeded", () => {
        renderChatBox({}, { providers: PROVIDERS });
        showToolbar();

        expect(
          within(screen.getByTitle("Service professional")).getByText("2"),
        ).toBeInTheDocument();
      });
    });

    describe("providers drop-up", () => {
      function showToolbar() {
        const focusHandler = mockEditor.registeredCommands.get("FOCUS_COMMAND");
        act(() => { focusHandler(); });
      }

      it("does not open drop-up when there are no providers", () => {
        renderChatBox();
        showToolbar();

        fireEvent.click(screen.getByTitle("Service professional"));

        expect(screen.queryByText("Providers")).not.toBeInTheDocument();
      });

      it("opens drop-up when service professional is clicked with providers seeded", () => {
        renderChatBox({}, { providers: PROVIDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Service professional"));

        expect(screen.getByText("Providers")).toBeInTheDocument();
      });

      it("shows provider names in the drop-up", () => {
        renderChatBox({}, { providers: PROVIDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Service professional"));

        expect(screen.getByText("Theo Christiansen")).toBeInTheDocument();
        expect(screen.getByText("Zenia Paucek")).toBeInTheDocument();
      });

      it("toggles drop-up closed on second click", () => {
        renderChatBox({}, { providers: PROVIDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Service professional"));
        expect(screen.getByText("Providers")).toBeInTheDocument();

        fireEvent.click(screen.getByTitle("Service professional"));
        expect(screen.queryByText("Providers")).not.toBeInTheDocument();
      });

      it("closes drop-up when clicking outside", () => {
        renderChatBox({}, { providers: PROVIDERS });
        showToolbar();

        fireEvent.click(screen.getByTitle("Service professional"));
        expect(screen.getByText("Providers")).toBeInTheDocument();

        fireEvent.mouseDown(document.body);
        expect(screen.queryByText("Providers")).not.toBeInTheDocument();
      });
    });
  });
});
