import { render, screen, act } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Chat } from "../index";
import { CareAppProvider, useCareApp } from "../CareAppContext";
import { mockConsumer, mockSubscription } from "@rails/actioncable";
import { mockEditor } from "@lexical/react/LexicalComposerContext";

// ContextSpy lives inside the outer CareAppProvider (not inside Chat's inner
// one) and captures the current context value via a ref so tests can assert
// on it after broadcasts fire.
function ContextSpy({ stateRef }) {
  const ctx = useCareApp();
  stateRef.current = ctx;
  return null;
}

// Chat calls useCareApp() at the top of its render — it must be wrapped in
// a CareAppProvider by the caller. Chat also renders its own inner
// CareAppProvider for its children, so the outer provider is only consumed
// by Chat's own hook calls (setServices, setCustomers, etc.).
// The ContextSpy reads from the outer provider to observe those updates.
function renderChat() {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  const stateRef = { current: null };
  const utils = render(
    <CareAppProvider>
      <ContextSpy stateRef={stateRef} />
      <QueryClientProvider client={queryClient}>
        <Chat />
      </QueryClientProvider>
    </CareAppProvider>,
  );
  return { ...utils, stateRef };
}

describe("Chat", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("renders the conversation area", () => {
    renderChat();
    expect(document.querySelector('[class*="flex"]')).toBeInTheDocument();
  });

  it("renders the chat box input", () => {
    renderChat();
    // CyclingPlaceholder shows a random message — assert on the accessible
    // aria-placeholder attribute which is always "Type a message..."
    expect(screen.getByRole("textbox")).toHaveAttribute(
      "aria-placeholder",
      "Type a message...",
    );
  });

  it("creates an ActionCable subscription on mount", () => {
    renderChat();
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
      "Assistant::ChatChannel",
      expect.any(Object),
    );
  });

  it("unsubscribes from ActionCable on unmount", () => {
    const { unmount } = renderChat();
    unmount();
    expect(mockSubscription.unsubscribe).toHaveBeenCalled();
  });

  it("renders the conversation component", () => {
    renderChat();
    expect(document.querySelector('[class*="mx-auto"]')).toBeInTheDocument();
  });

  describe("catalog_services broadcast", () => {
    function getCapturedHandler() {
      return mockConsumer.subscriptions.create.mock.calls[0][1];
    }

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

    it("does not show start template service options before any catalog_services broadcast", () => {
      renderChat();
      simulateTyping("start a h");
      expect(screen.queryByLabelText("autocomplete")).not.toBeInTheDocument();
    });

    it("updates context services when catalog_services broadcast is received", () => {
      const { stateRef } = renderChat();
      const handler = getCapturedHandler();

      act(() => {
        handler.received({
          catalog_services: [{ name: "haircut" }, { name: "massage" }],
        });
      });

      const serviceNames = stateRef.current.services.map((s) => s.name).toJS();
      expect(serviceNames).toEqual(["haircut", "massage"]);
    });

    it("updates context services when a new catalog_services broadcast replaces the previous one", () => {
      const { stateRef } = renderChat();
      const handler = getCapturedHandler();

      act(() => {
        handler.received({
          catalog_services: [{ name: "manicure" }, { name: "pedicure" }],
        });
      });

      const serviceNames = stateRef.current.services.map((s) => s.name).toJS();
      expect(serviceNames).toEqual(["manicure", "pedicure"]);
    });

    it("updates context providers when a providers broadcast is received", () => {
      const { stateRef } = renderChat();
      const handler = getCapturedHandler();

      act(() => {
        handler.received({
          providers: [{ name: "Dr. Smith", code: "P-001" }],
        });
      });

      const providerNames = stateRef.current.providers
        .map((p) => p.name)
        .toJS();
      expect(providerNames).toEqual(["Dr. Smith"]);
    });

    it("updates context customers when a customers broadcast is received", () => {
      const { stateRef } = renderChat();
      const handler = getCapturedHandler();

      act(() => {
        handler.received({
          customers: [
            {
              id: "c1",
              name: "Alice",
              bookings: [{ "Queue status": "Upcoming", "Queue ID": "Q-001" }],
            },
          ],
        });
      });

      const customerNames = stateRef.current.customers
        .map((c) => c.name)
        .toJS();
      expect(customerNames).toEqual(["Alice"]);
    });

    it("merges incoming customers with existing ones on subsequent broadcasts", () => {
      const { stateRef } = renderChat();
      const handler = getCapturedHandler();

      act(() => {
        handler.received({
          customers: [{ id: "c1", name: "Alice", bookings: [] }],
        });
      });

      act(() => {
        handler.received({
          customers: [{ id: "c2", name: "Bob", bookings: [] }],
        });
      });

      const customerNames = stateRef.current.customers
        .map((c) => c.name)
        .toJS();
      expect(customerNames).toContain("Alice");
      expect(customerNames).toContain("Bob");
    });

    it("updates an existing customer record in place on subsequent broadcast", () => {
      const { stateRef } = renderChat();
      const handler = getCapturedHandler();

      act(() => {
        handler.received({
          customers: [{ id: "c1", name: "Alice", bookings: [] }],
        });
      });

      act(() => {
        handler.received({
          customers: [{ id: "c1", name: "Alice Updated", bookings: [] }],
        });
      });

      const customerNames = stateRef.current.customers
        .map((c) => c.name)
        .toJS();
      expect(customerNames).toEqual(["Alice Updated"]);
    });
  });
});
