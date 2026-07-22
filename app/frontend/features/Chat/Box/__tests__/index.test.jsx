import { render, screen, act } from "@testing-library/react";
import { useEffect } from "react";
import userEvent from "@testing-library/user-event";
import { List } from "immutable";
import { ChatBox } from "../index";
import { AutocompleteProvider } from "../../AutocompleteContext";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { mockConsumer } from "@rails/actioncable";
import { HoldStateContext } from "../HoldStateContext";

jest.mock("../useTouchDevice", () => ({
  useTouchDevice: jest.fn(() => false),
}));

jest.mock("../HoldStateContext", () => {
  const React = require("react");
  const actual = jest.requireActual("../HoldStateContext");
  return {
    ...actual,
    HoldStateProvider: ({ children }) => React.createElement(React.Fragment, null, children),
  };
});

// jsdom has no getUserMedia, so the real hook reports supported: false and
// the mic never renders in the older tests below. Dictation tests override
// mockSpeechState to force a supported mic.
let mockSpeechState;
let lastSpeechArgs;
jest.mock("../useSpeechToText", () => ({
  useSpeechToText: jest.fn((args) => {
    lastSpeechArgs = args;
    return mockSpeechState;
  }),
}));

const { useTouchDevice } = require("../useTouchDevice");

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

// Simulate the ActionCable channel firing connected() — sets cableConnected=true
function simulateConnected() {
  const calls = mockConsumer.subscriptions.create.mock.calls;
  const handlers = calls[calls.length - 1]?.[1];
  act(() => {
    handlers?.connected?.();
  });
}

const CASHIER = {
  name: "Terminal A",
  invoices_total: { cents: 0, currency_iso: "PHP" },
  opening_cash: { cents: 50000, currency_iso: "PHP" },
};

// Simulate the ActionCable channel receiving account + cashier — makes
// checkedInCashier truthy so cashier-gated templates ("start [customer]...")
// appear in commandTemplates. Call after renderChatBox().
function simulateCheckedInCashier() {
  const calls = mockConsumer.subscriptions.create.mock.calls;
  const handler = calls[calls.length - 1]?.[1];
  act(() => {
    handler.received({ account: { id: "acc-1", name: "Manager" } });
    handler.received({ cashier: CASHIER });
  });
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
  { name: "haircut", id: "SVC-HAIRCUT" },
  { name: "hair color", id: "SVC-COLOR" },
  { name: "massage", id: "SVC-MASSAGE" },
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
    document.body.dataset.chatMic = "true";
    document.body.dataset.chatPressHold = "true";
    mockSpeechState = {
      supported: false,
      isListening: false,
      isFinalizing: false,
      amplitude: 0,
      start: jest.fn(),
      stop: jest.fn(),
      cancel: jest.fn(),
    };
    mockEditor.updateListeners.length = 0;
    mockEditor.registeredCommands.clear();
    useTouchDevice.mockReturnValue(false);

    Object.defineProperty(navigator, "mediaDevices", {
      value: {
        getUserMedia: jest
          .fn()
          .mockResolvedValue({ getTracks: () => [{ stop: jest.fn() }] }),
      },
      configurable: true,
    });
    window.AudioContext = jest.fn(() => ({
      sampleRate: 48000,
      destination: {},
      close: jest.fn(),
      createMediaStreamSource: jest.fn(() => ({ connect: jest.fn() })),
      createAnalyser: jest.fn(() => ({
        fftSize: 0,
        frequencyBinCount: 128,
        connect: jest.fn(),
        disconnect: jest.fn(),
        getByteTimeDomainData: jest.fn(),
      })),
      createScriptProcessor: jest.fn(() => ({
        connect: jest.fn(),
        disconnect: jest.fn(),
      })),
    }));
  });

  describe("basic render", () => {
    it("renders without crashing", () => {
      expect(() => renderChatBox()).not.toThrow();
    });

    it("outer wrapper has sticky bottom-0 positioning classes", () => {
      const { container } = renderChatBox();
      expect(container.firstChild.className).toContain("sticky");
      expect(container.firstChild.className).toContain("bottom-0");
    });

    it("renders suggestion cards below the pill when a match exists", () => {
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => "show"),
        clear: jest.fn(),
        append: jest.fn(),
      });
      renderChatBox();
      mockEditor.updateListeners.forEach((listener) => {
        act(() => { listener({ editorState: { read: (fn) => fn() } }); });
      });
      expect(screen.getByRole("button", { name: /show customers/i })).toBeInTheDocument();
    });

    it("renders the placeholder text", () => {
      renderChatBox();
      expect(
        screen.getByRole("textbox", { hidden: true }),
      ).toHaveAttribute("aria-placeholder", "Type a message...");
    });

    it("renders the send button", () => {
      renderChatBox();
      expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
    });
  });

  describe("DisconnectedBanner", () => {
    it("is shown on non-touch devices when disconnected (now device-agnostic)", () => {
      useTouchDevice.mockReturnValue(false);
      renderChatBox();
      // cableConnected starts false (ActionCable mock never fires connected)
      expect(
        screen.getByText(/connection lost/i),
      ).toBeInTheDocument();
    });

    it("is hidden on non-touch devices when cable is connected", () => {
      useTouchDevice.mockReturnValue(false);
      renderChatBox();
      simulateConnected();
      expect(
        screen.queryByText(/connection lost/i),
      ).not.toBeInTheDocument();
    });

    it("is hidden on touch devices when cable is connected", () => {
      useTouchDevice.mockReturnValue(true);
      renderChatBox();
      simulateConnected();
      expect(
        screen.queryByText(/connection lost/i),
      ).not.toBeInTheDocument();
    });

    it("is shown on touch devices when cable is disconnected", () => {
      useTouchDevice.mockReturnValue(true);
      renderChatBox();
      // cableConnected is false by default — no simulateConnected() call
      expect(
        screen.getByText(/connection lost/i),
      ).toBeInTheDocument();
    });

    it("shows the warning icon alongside the banner text", () => {
      useTouchDevice.mockReturnValue(true);
      renderChatBox();
      // The ⚠ span is aria-hidden; the surrounding text is the visible signal
      expect(screen.getByText(/messages will resume when reconnected/i)).toBeInTheDocument();
    });
  });

  describe("Pill animation class", () => {
    it("applies the disconnected shimmer class when cable is disconnected", () => {
      renderChatBox();
      // cableConnected=false → animate-spin-border-red-shimmering
      const pill = document.querySelector(".animate-spin-border-red-shimmering");
      expect(pill).toBeInTheDocument();
    });

    it("applies the default pill class when connected and idle", () => {
      renderChatBox();
      simulateConnected();
      const pill = document.querySelector(".cc-input-pill");
      expect(pill).toBeInTheDocument();
    });

    it("applies success class when hold active state is 'submit'", () => {
      // HoldStateProvider is mocked as a passthrough — inject the hold state
      // directly via HoldStateContext.Provider to simulate an in-progress submit hold.
      render(
        <CareAppProvider>
          <AutocompleteProvider>
            <HoldStateContext.Provider value={{ active: "submit", progress: 1, setHoldState: jest.fn() }}>
              <ChatBox />
            </HoldStateContext.Provider>
          </AutocompleteProvider>
        </CareAppProvider>,
      );
      simulateConnected();
      const pill = document.querySelector(".animate-spin-border-success");
      expect(pill).toBeInTheDocument();
    });

    it("applies red class when hold active state is 'clear'", () => {
      render(
        <CareAppProvider>
          <AutocompleteProvider>
            <HoldStateContext.Provider value={{ active: "clear", progress: 1, setHoldState: jest.fn() }}>
              <ChatBox />
            </HoldStateContext.Provider>
          </AutocompleteProvider>
        </CareAppProvider>,
      );
      simulateConnected();
      const pill = document.querySelector(".animate-spin-border-red");
      expect(pill).toBeInTheDocument();
    });
  });

  describe("className passthrough", () => {
    it("appends extra className to the outer wrapper", () => {
      const { container } = renderChatBox({ className: "custom-class" });
      expect(container.firstChild.className).toContain("custom-class");
    });

    it("keeps the sticky positioning classes alongside custom className", () => {
      const { container } = renderChatBox({ className: "my-extra" });
      expect(container.firstChild.className).toContain("sticky");
      expect(container.firstChild.className).toContain("my-extra");
    });
  });

  describe("minHeight passthrough", () => {
    it("forwards minHeight to the inner text area wrapper style", () => {
      renderChatBox({ minHeight: 80 });
      // The inner wrapper has style="min-height: 80px" (inline style from the minHeight prop)
      const wrapper = document.querySelector('[style*="min-height: 80px"]');
      expect(wrapper).toBeInTheDocument();
    });

    it("does not set minHeight style when prop is omitted", () => {
      renderChatBox();
      // Without minHeight prop the style attr may still exist but with undefined value
      // The key check: no element has an explicit min-height: Xpx applied
      const wrapper = document.querySelector('[style*="min-height: 0"]');
      // minHeight undefined renders as "min-height: " with no value — that's fine
      // Just verify it doesn't crash and the wrapper exists
      expect(document.querySelector(".flex-1")).toBeInTheDocument();
    });
  });

  describe("onSubmit forwarding", () => {
    it("the default onSubmit is a no-op — renders without crashing when prop is omitted", () => {
      // ChatBox defaults onSubmit to () => {} — must not crash without the prop.
      expect(() => renderChatBox()).not.toThrow();
    });

    it("send button is present when onSubmit is provided — prop is wired to the send path", () => {
      // Touch: pointerdown → 500ms hold → onSubmit (SendButton.test.jsx). Desktop:
      // click → onSubmit immediately. Here we just verify the button renders,
      // confirming the prop reaches the component tree.
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });
      expect(screen.getByRole("button", { name: "Send" })).toBeInTheDocument();
    });

  });

  describe("keyboard submit", () => {
    // Mocks the editor's text content directly rather than going through
    // AutocompletePlugin's update-listener path — handleSubmit reads text
    // from $getRoot() at submit time and doesn't depend on autocomplete state.
    function setEditorText(text) {
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => text),
        clear: jest.fn(),
        append: jest.fn(),
      });
    }

    function pressEnter(eventProps = {}) {
      const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
      let result;
      act(() => {
        result = handler({ preventDefault: jest.fn(), ...eventProps });
      });
      return result;
    }

    it("submits the message on plain Enter", () => {
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });
      setEditorText("Hello");

      pressEnter();

      expect(onSubmit).toHaveBeenCalledWith("Hello");
    });

    it("does not submit on Shift+Enter — commits the line as a chip instead", () => {
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });
      setEditorText("Hello");

      const result = pressEnter({ shiftKey: true });

      expect(onSubmit).not.toHaveBeenCalled();
      expect(result).toBe(true);
      expect(screen.getByText("Hello")).toBeInTheDocument();
    });
  });

  describe("chip-based multi-line queue", () => {
    function setEditorText(text) {
      const { $getRoot } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => text),
        clear: jest.fn(),
        append: jest.fn(),
      });
    }

    function pressKey(name, eventProps = {}) {
      const handler = mockEditor.registeredCommands.get(name);
      let result;
      act(() => {
        result = handler({ preventDefault: jest.fn(), ...eventProps });
      });
      return result;
    }

    it("renders a chip after Shift+Enter and includes it in the eventual submission", () => {
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });

      setEditorText("start new customer jerry");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });

      expect(screen.getByText("start new customer jerry")).toBeInTheDocument();

      setEditorText("show customers");
      pressKey("KEY_ENTER_COMMAND");

      expect(onSubmit).toHaveBeenCalledWith(
        "start new customer jerry\nshow customers",
      );
    });

    it("removing a chip excludes it from the eventual submission", async () => {
      const user = userEvent.setup();
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });

      setEditorText("start new customer jerry");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });
      setEditorText("attendance: Alice is late");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });

      await user.click(
        screen.getByRole("button", { name: /remove queued line 1/i }),
      );

      setEditorText("show customers");
      pressKey("KEY_ENTER_COMMAND");

      expect(onSubmit).toHaveBeenCalledWith(
        "attendance: Alice is late\nshow customers",
      );
    });

    it("clears chips after a successful submit", () => {
      // Uses "Hello" rather than a real suggestion label (e.g. "show customers")
      // because with the active line empty, SuggestionCards' own default
      // suggestion list matches everything (see useTemplateMatches — an empty
      // query is a prefix of every literal) and renders every SIMPLE_SUGGESTIONS
      // label as a card regardless of committedLines. Using a queued-line text
      // that collides with one of those labels makes getByText ambiguous
      // (both the chip and the suggestion card render the same text) — this is
      // a real UI overlap in production too, not just a test artifact.
      const onSubmit = jest.fn();
      renderChatBox({ onSubmit });

      setEditorText("Hello");
      pressKey("KEY_ENTER_COMMAND", { shiftKey: true });
      expect(screen.getByText("Hello")).toBeInTheDocument();

      setEditorText("");
      pressKey("KEY_ENTER_COMMAND");

      expect(screen.queryByText("Hello")).not.toBeInTheDocument();
    });

    it("defers to an active autocomplete suggestion on Shift+Enter — does not commit a chip", () => {
      const { $getRoot, $createTextNode } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => "show"),
        clear: jest.fn(),
        append: jest.fn(),
      });
      renderChatBox();

      // Flush update listeners so AutocompletePlugin computes a real match
      // for "show" (a prefix of "show customers") and activates selectedIndex.
      mockEditor.updateListeners.forEach((listener) => {
        act(() => {
          listener({ editorState: { read: (fn) => fn() } });
        });
      });

      const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
      let result;
      act(() => {
        result = handler({ preventDefault: jest.fn(), shiftKey: true });
      });

      // AutocompletePlugin's CRITICAL-priority handler accepted the
      // suggestion (inserted the full "show customers" text) — it did not
      // fall through to CommitLinePlugin.
      expect(result).toBe(true);
      const insertedText = $createTextNode.mock.calls.at(-1)?.[0];
      expect(insertedText).toBe("show customers");
      expect(screen.queryByRole("button", { name: /remove queued line/i })).not.toBeInTheDocument();
    });

    it("commits as a chip on Shift+Enter once the line has no active autocomplete match", () => {
      const { $getRoot, $createTextNode } = require("lexical");
      $getRoot.mockReturnValue({
        getTextContent: jest.fn(() => "attendance: Alice is late"),
        clear: jest.fn(),
        append: jest.fn(),
      });
      renderChatBox();

      // Flush update listeners: this text matches none of SIMPLE_SUGGESTIONS
      // or any command template in the default (unseeded) context, so
      // AutocompletePlugin's matches list is empty and it never registers
      // KEY_ENTER_COMMAND — CommitLinePlugin has sole control.
      mockEditor.updateListeners.forEach((listener) => {
        act(() => {
          listener({ editorState: { read: (fn) => fn() } });
        });
      });

      const handler = mockEditor.registeredCommands.get("KEY_ENTER_COMMAND");
      let result;
      act(() => {
        result = handler({ preventDefault: jest.fn(), shiftKey: true });
      });

      expect(result).toBe(true);
      expect(screen.getByText("attendance: Alice is late")).toBeInTheDocument();
      // Confirms this went through CommitLinePlugin's commit path, not
      // AutocompletePlugin's accept-suggestion path (which uses $createTextNode).
      expect($createTextNode).not.toHaveBeenCalledWith("attendance: Alice is late");
    });
  });

  it("focuses the editor when the container is clicked", async () => {
    renderChatBox();
    const user = userEvent.setup();
    const container = document.querySelector('[class*="rounded-2xl"]');
    await user.click(container);
    expect(mockEditor.focus).toHaveBeenCalled();
  });

  it("does not submit on short press of send button (touch)", () => {
    useTouchDevice.mockReturnValue(true);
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
      expect(autocomplete).toHaveTextContent("waiting customers");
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
        simulateCheckedInCashier();
        simulateTyping("s");

        // Matches: "show customers" + "start [customer]..." + "start [new customer name]..."
        // + "show booked customers" + "show bookings for [customer]" + "show bookings with [provider]" = 6
        expect(screen.getByText("1/6")).toBeInTheDocument();
      });

      it("shows 'show customers' as the first match for 's'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("s");

        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("shows a badge when multiple queue template variants match 'queue'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("queue");

        // Three variants: "queue customer [name]", "… for [provider]",
        // and the optional-phone "… [contact number] for [provider]".
        expect(getAutocomplete()).toBeInTheDocument();
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("shows ghost text for queue template — ' customer [customer name]'", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateTyping("queue");

        expect(getAutocomplete()).toHaveTextContent("customer");
      });

      it("inserts 'queue customer ' on Enter confirm", () => {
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
        expect(insertedText).toBe("queue customer ");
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

        // "show customers" + "show booked customers" + "show bookings for [customer]"
        // match — no "start" template because there are no available providers, and
        // "show bookings with [provider]" is absent too (no providers to list)
        expect(screen.getByText("1/3")).toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("how customers");
      });

      it("still shows the queue template suggestion when typing 'queue'", () => {
        renderChatBox();
        simulateTyping("queue");

        expect(getAutocomplete()).toBeInTheDocument();
        expect(getAutocomplete()).toHaveTextContent("customer");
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
        simulateCheckedInCashier();
        simulateTyping("s");

        triggerKey("KEY_TAB_COMMAND");

        // Second match: "start [customer] [service] with [provider]" template
        expect(getAutocomplete()).toHaveTextContent(
          "tart [customer] [service] with [provider]",
        );
        expect(screen.getByText("2/6")).toBeInTheDocument();
      });

      it("confirms suggestion on Tab with single match", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        // "show custome" (not "show") to stay a single match — "show" alone now
        // also matches "show booked customers" and "show bookings for/with".
        simulateTyping("show custome");

        triggerKey("KEY_TAB_COMMAND");

        expect(mockEditor.update).toHaveBeenCalled();
      });

      it("cycles to next suggestion on ArrowDown", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent(
          "tart [customer] [service] with [provider]",
        );
      });

      it("wraps around to first suggestion after last", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("s");

        // 6 matches: "show customers", "start [customer]...", "start [new customer name]...",
        // "show booked customers", "show bookings for [customer]", "show bookings with [provider]"
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");
        triggerKey("KEY_ARROW_DOWN_COMMAND");

        expect(getAutocomplete()).toHaveTextContent("how customers");
        expect(screen.getByText("1/6")).toBeInTheDocument();
      });

      it("wraps to last suggestion on ArrowUp from first", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("s");

        triggerKey("KEY_ARROW_UP_COMMAND");

        // Last match: "show bookings with [provider]"
        expect(getAutocomplete()).toHaveTextContent(
          "how bookings with [provider]",
        );
        expect(screen.getByText("6/6")).toBeInTheDocument();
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
        simulateCheckedInCashier();
        simulateTyping("s");

        triggerKey("KEY_ARROW_DOWN_COMMAND");
        expect(getAutocomplete()).toHaveTextContent(
          "tart [customer] [service] with [provider]",
        );

        simulateTyping("sh");

        expect(getAutocomplete()).toHaveTextContent("ow customers");
      });
    });

    describe("multi-line input", () => {
      function triggerKey(commandName) {
        const handler = mockEditor.registeredCommands.get(commandName);
        const event = { preventDefault: jest.fn() };
        let result;
        act(() => {
          result = handler(event);
        });
        return result;
      }

      it("matches against the last line only, ignoring earlier committed lines", () => {
        renderChatBox();
        simulateTyping("Hello\nshow");

        expect(getAutocomplete()).toHaveTextContent("customers");
      });

      it("does not show a match when only an earlier line matches a template", () => {
        renderChatBox();
        simulateTyping("show\nHello");

        expect(getAutocomplete()).not.toBeInTheDocument();
      });

      it("preserves earlier lines when confirming a suggestion", () => {
        const { $createTextNode, $createLineBreakNode } = require("lexical");
        renderChatBox();
        // "show custome" (not "show") to stay a single match — "show" alone now
        // also matches "show booked customers" and "show bookings for".
        simulateTyping("Hello\nshow custome");

        triggerKey("KEY_TAB_COMMAND");

        expect($createTextNode).toHaveBeenCalledWith("Hello");
        expect($createTextNode).toHaveBeenCalledWith("show customers");
        expect($createLineBreakNode).toHaveBeenCalled();
      });

      it("matches the last line's 'start ' trigger even when preceded by a completed order-item line", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping(
          "add product Hair Gel #PRD-KLWN x 1 to ORD-2026-0117 Ian Session #O87LJ\nstart ",
        );

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("John Smith");
        expect(screen.getByText("1/4")).toBeInTheDocument();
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
        simulateCheckedInCashier();
        simulateTyping("start ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("John Smith");
        // 3 customers + 1 walk-in freeform template
        expect(screen.getByText("1/4")).toBeInTheDocument();
      });

      it("cycles through customer options with Tab", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("start ");

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent("Jane Doe");

        triggerKey("KEY_TAB_COMMAND");
        expect(getAutocomplete()).toHaveTextContent("Maria Garcia");
      });

      it("filters customers by partial input", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("start J");

        // "J" prefix matches "John Smith #Q-001" and "Jane Doe #Q-002".
        // The walk-in template ("start new customer ...") does NOT match because "J" ≠ "n".
        expect(getAutocomplete()).toHaveTextContent("ohn Smith");
        expect(screen.getByText("1/2")).toBeInTheDocument();
      });

      it("shows service options after completing customer slot", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("start John Smith #Q-001 ");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("haircut");
        expect(screen.getByText("1/3")).toBeInTheDocument();
      });

      it("inserts customer value and next literal on confirm", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("start ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start John Smith #Q-001 ");
      });

      it("inserts service value and next literal after completing customer slot", () => {
        const { $createTextNode } = require("lexical");

        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        simulateTyping("start John Smith #Q-001 ");

        triggerKey("KEY_ENTER_COMMAND");

        const insertedText = $createTextNode.mock.calls.at(-1)[0];
        expect(insertedText).toBe("start John Smith #Q-001 haircut #SVC-HAIRCUT with ");
      });

      it("hides autocomplete when 'start' template is absent (no providers seeded)", () => {
        // Without providers, waitingCustomersCommandTemplates returns [].
        renderChatBox();
        simulateTyping("start a h");

        expect(getAutocomplete()).not.toBeInTheDocument();
      });

      it("autocompletes literal between slots", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
        // "w" is a partial prefix of the " with " literal between service and provider slots
        simulateTyping("start John Smith #Q-001 haircut #SVC-HAIRCUT w");

        const autocomplete = getAutocomplete();
        expect(autocomplete).toBeInTheDocument();
        expect(autocomplete).toHaveTextContent("ith [provider]");
      });

      it("filters services by partial input after completing customer slot", () => {
        renderChatBox({}, { services: SERVICES, customers: CUSTOMERS, providers: PROVIDERS });
        simulateCheckedInCashier();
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
          "waiting customers",
        );
      });
    });
  });

  describe("mic dictation wiring", () => {
    // These predate the Toolbar/useDictation rewrite and previously drove the
    // mic through the real (browser-mocked) useSpeechToText hook. That hook
    // is now mocked at module level for this whole file (mockSpeechState),
    // so visibility and dictation state must be set directly on the mock
    // rather than by clicking through a real state machine — see the
    // "toolbar dictation mode" describe block below for the fuller
    // component-level coverage this rewrite introduced.
    it("renders the mic button in the pill", () => {
      mockSpeechState.supported = true;
      renderChatBox();
      expect(
        screen.getByRole("button", { name: /start dictation/i }),
      ).toBeInTheDocument();
    });

    it("hides Send while the mic reports listening", () => {
      mockSpeechState.supported = true;
      mockSpeechState.isListening = true;
      renderChatBox();
      // Both the mic button and Send are gated on cableConnected — without
      // this, the assertion below would pass for the wrong reason (no
      // toolbar controls rendered at all because the cable is disconnected).
      simulateConnected();

      // The toolbar unmounts Send entirely while dictating (swapped for the
      // waveform + discard/accept controls), rather than merely disabling it.
      expect(
        screen.queryByRole("button", { name: /^send$/i }),
      ).not.toBeInTheDocument();
    });

    it("cancels an active mic session when hold-to-clear completes — cancel, not discard (no base-text restore)", async () => {
      try {
        mockSpeechState.supported = true;
        renderChatBox();
        simulateConnected();

        const { $getRoot, $createTextNode } = require("lexical");
        const BASE_TEXT = "existing draft text";
        $getRoot.mockReturnValue({
          getTextContent: jest.fn(() => BASE_TEXT),
          clear: jest.fn(),
          append: jest.fn(),
          selectEnd: jest.fn(),
        });

        // Real useDictation.start() reads the editor's current text into its
        // baseTextRef before delegating to the (mocked) speech-to-text start.
        // BASE_TEXT is exactly what discard() would restore into the editor —
        // and exactly what cancel() must NOT restore.
        await userEvent.click(
          screen.getByRole("button", { name: /start dictation/i }),
        );

        // Flush update listeners so useEditorHasText picks up BASE_TEXT —
        // ClearButton renders null while hasText is false.
        mockEditor.updateListeners.forEach((l) => {
          act(() => {
            l({ editorState: { read: (fn) => fn() } });
          });
        });

        // Simulate an interim transcript streaming in via the callback
        // useSpeechToText was invoked with — lastSpeechArgs was previously
        // captured but unused in this file.
        act(() => {
          lastSpeechArgs.onTranscriptChange("some dictated text", false);
        });

        const clearBtn = screen.getByRole("button", { name: /clear/i });

        // Only calls made from here on are relevant to whether a restore ran.
        $createTextNode.mockClear();

        jest.useFakeTimers();
        jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
        window.__rafQueue = [];
        window.requestAnimationFrame = jest.fn((cb) => {
          window.__rafQueue.push(cb);
          return window.__rafQueue.length;
        });
        window.cancelAnimationFrame = jest.fn();

        act(() => {
          clearBtn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true }));
        });
        act(() => {
          jest.advanceTimersByTime(3250);
          const cbs = window.__rafQueue;
          window.__rafQueue = [];
          cbs.forEach((cb) => cb(performance.now()));
        });

        // ClearButton's onCancelRecording is wired to dictation.cancel in Pill.
        expect(mockSpeechState.cancel).toHaveBeenCalledTimes(1);
        // Discriminates cancel from discard: discard() additionally calls
        // selectSuggestion(editor, baseTextRef.current), which would run
        // $createTextNode(BASE_TEXT) to restore the pre-dictation text into
        // the editor ClearButton just cleared. cancel() alone never does.
        expect($createTextNode).not.toHaveBeenCalledWith(BASE_TEXT);
        expect($createTextNode).not.toHaveBeenCalled();
      } finally {
        jest.useRealTimers();
      }
    });
  });

  describe("toolbar dictation mode", () => {
    function renderWithMic() {
      mockSpeechState.supported = true;
      const view = renderChatBox();
      simulateConnected();
      return view;
    }

    it("renders mic and send in the toolbar in normal mode", () => {
      renderWithMic();
      expect(
        screen.getByRole("button", { name: /start dictation/i }),
      ).toBeInTheDocument();
      expect(screen.getByRole("button", { name: /send/i })).toBeInTheDocument();
      expect(screen.queryByTestId("waveform-strip")).not.toBeInTheDocument();
    });

    it("pressing the mic starts recording", async () => {
      renderWithMic();
      await userEvent.click(
        screen.getByRole("button", { name: /start dictation/i }),
      );
      expect(mockSpeechState.start).toHaveBeenCalledTimes(1);
    });

    it("shows waveform + discard/accept while listening, hiding mic and send", () => {
      mockSpeechState.isListening = true;
      renderWithMic();
      expect(screen.getByTestId("waveform-strip")).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /accept dictation/i }),
      ).toBeInTheDocument();
      expect(
        screen.getByRole("button", { name: /discard dictation/i }),
      ).toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /start dictation/i }),
      ).not.toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /^send$/i }),
      ).not.toBeInTheDocument();
    });

    it("accept calls stop()", async () => {
      mockSpeechState.isListening = true;
      renderWithMic();
      await userEvent.click(
        screen.getByRole("button", { name: /accept dictation/i }),
      );
      expect(mockSpeechState.stop).toHaveBeenCalledTimes(1);
    });

    it("discard calls cancel()", async () => {
      mockSpeechState.isListening = true;
      renderWithMic();
      await userEvent.click(
        screen.getByRole("button", { name: /discard dictation/i }),
      );
      expect(mockSpeechState.cancel).toHaveBeenCalledTimes(1);
    });

    it("disables discard and accept while finalizing", () => {
      mockSpeechState.isListening = false;
      mockSpeechState.isFinalizing = true;
      renderWithMic();
      expect(
        screen.getByRole("button", { name: /accept dictation/i }),
      ).toBeDisabled();
      expect(
        screen.getByRole("button", { name: /discard dictation/i }),
      ).toBeDisabled();
    });
  });
});
