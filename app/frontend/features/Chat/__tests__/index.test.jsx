import { render, screen, act } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Chat } from "../index";
import { CareAppProvider, useCareApp } from "../CareAppContext";
import { mockConsumer, mockSubscription } from "@rails/actioncable";
import { mockEditor } from "@lexical/react/LexicalComposerContext";

// CareAppProvider owns the ActionCable subscription and all shared state.
// ContextSpy captures the current context value so tests can assert on it
// after broadcasts fire.
function ContextSpy({ stateRef }) {
  const ctx = useCareApp();
  stateRef.current = ctx;
  return null;
}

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

// Returns the ActionCable handler object captured when the subscription was created.
// Calling handler.received(data) simulates a server broadcast to all listeners.
function getCapturedHandler() {
  return mockConsumer.subscriptions.create.mock.calls[0][1];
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
    expect(screen.getByRole("textbox")).toHaveAttribute(
      "aria-placeholder",
      "Type a message...",
    );
  });

  it("creates an ActionCable subscription via CareAppProvider on mount", () => {
    renderChat();
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
      { channel: "Assistant::ChatChannel" },
      expect.any(Object),
    );
  });

  it("unsubscribes from ActionCable when the tree unmounts", () => {
    const { unmount } = renderChat();
    unmount();
    expect(mockSubscription.unsubscribe).toHaveBeenCalled();
  });

  it("renders the conversation component", () => {
    renderChat();
    expect(document.querySelector('[class*="mx-auto"]')).toBeInTheDocument();
  });

  describe("shared-state broadcasts (handled by CareAppProvider)", () => {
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
      act(() => {
        getCapturedHandler().received({
          catalog_services: [{ name: "haircut" }, { name: "massage" }],
        });
      });
      expect(stateRef.current.services.map((s) => s.name).toJS()).toEqual([
        "haircut",
        "massage",
      ]);
    });

    it("replaces services on subsequent catalog_services broadcast", () => {
      const { stateRef } = renderChat();
      act(() => {
        getCapturedHandler().received({
          catalog_services: [{ name: "manicure" }, { name: "pedicure" }],
        });
      });
      expect(stateRef.current.services.map((s) => s.name).toJS()).toEqual([
        "manicure",
        "pedicure",
      ]);
    });

    it("updates context providers when a providers broadcast is received", () => {
      const { stateRef } = renderChat();
      act(() => {
        getCapturedHandler().received({
          providers: [{ name: "Dr. Smith", code: "P-001" }],
        });
      });
      expect(stateRef.current.providers.map((p) => p.name).toJS()).toEqual([
        "Dr. Smith",
      ]);
    });

    it("updates context customers when a customers broadcast is received", () => {
      const { stateRef } = renderChat();
      act(() => {
        getCapturedHandler().received({
          customers: [
            {
              id: "c1",
              name: "Alice",
              bookings: [{ "Queue status": "Upcoming", "Queue ID": "Q-001" }],
            },
          ],
        });
      });
      expect(stateRef.current.customers.map((c) => c.name).toJS()).toEqual([
        "Alice",
      ]);
    });

    it("merges incoming customers with existing ones on subsequent broadcasts", () => {
      const { stateRef } = renderChat();
      act(() => {
        getCapturedHandler().received({
          customers: [{ id: "c1", name: "Alice", bookings: [] }],
        });
      });
      act(() => {
        getCapturedHandler().received({
          customers: [{ id: "c2", name: "Bob", bookings: [] }],
        });
      });
      const names = stateRef.current.customers.map((c) => c.name).toJS();
      expect(names).toContain("Alice");
      expect(names).toContain("Bob");
    });

    it("updates an existing customer record in place on subsequent broadcast", () => {
      const { stateRef } = renderChat();
      act(() => {
        getCapturedHandler().received({
          customers: [{ id: "c1", name: "Alice", bookings: [] }],
        });
      });
      act(() => {
        getCapturedHandler().received({
          customers: [{ id: "c1", name: "Alice Updated", bookings: [] }],
        });
      });
      expect(stateRef.current.customers.map((c) => c.name).toJS()).toEqual([
        "Alice Updated",
      ]);
    });
  });

  describe("component-local broadcasts (handled by Chat via addBroadcastListener)", () => {
    it("shows thinking indicator when thinking broadcast is true", () => {
      renderChat();
      act(() => {
        getCapturedHandler().received({ thinking: true });
      });
      expect(document.querySelectorAll(".animate-bounce")).toHaveLength(3);
    });

    it("hides thinking indicator when thinking broadcast is false", () => {
      renderChat();
      act(() => {
        getCapturedHandler().received({ thinking: true });
      });
      act(() => {
        getCapturedHandler().received({ thinking: false });
      });
      expect(document.querySelectorAll(".animate-bounce")).toHaveLength(0);
    });
  });
});
