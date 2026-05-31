import { render, screen, act } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Chat } from "../index";
import { CareAppProvider, useCareApp } from "../CareAppContext";
import { mockConsumer, mockSubscription } from "@rails/actioncable";
import { mockEditor } from "@lexical/react/LexicalComposerContext";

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

// Returns the ActionCable handler captured when the subscription was created.
function getCapturedHandler() {
  return mockConsumer.subscriptions.create.mock.calls[0][1];
}

const defaultAccount = { id: 1, name: "Test User" };
const defaultCashier = {
  id: 1,
  name: "Jane",
  opening_cash: { cents: 100000, currency_iso: "PHP" },
  invoices_total: { cents: 0, currency_iso: "PHP" },
};

// Broadcasts account + cashier to bring the component to the full chat state.
function simulateChatReady(
  account = defaultAccount,
  cashier = defaultCashier,
) {
  act(() => getCapturedHandler().received({ account }));
  act(() => getCapturedHandler().received({ cashier }));
}

describe("Chat", () => {
  beforeEach(() => {
    jest.clearAllMocks();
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

  describe("connecting state (account not yet received)", () => {
    it("shows the Connecting… dialog", () => {
      renderChat();
      expect(screen.getByText("Connecting…")).toBeInTheDocument();
    });

    it("shows a loading spinner", () => {
      renderChat();
      expect(document.querySelector(".animate-spin")).toBeInTheDocument();
    });

    it("does not render the chat input", () => {
      renderChat();
      expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
    });
  });

  describe("check-in state (account received, no cashier yet)", () => {
    it("shows the opening cash check-in form", () => {
      renderChat();
      act(() => getCapturedHandler().received({ account: defaultAccount }));
      expect(
        screen.getByLabelText(/opening cash float/i),
      ).toBeInTheDocument();
    });

    it("does not show the chat input", () => {
      renderChat();
      act(() => getCapturedHandler().received({ account: defaultAccount }));
      expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
    });
  });

  describe("full chat state (account and cashier received)", () => {
    it("shows the cashier bar with the cashier name", () => {
      renderChat();
      simulateChatReady();
      expect(screen.getByText("Jane")).toBeInTheDocument();
    });

    it("shows the chat box input", () => {
      renderChat();
      simulateChatReady();
      expect(screen.getByRole("textbox")).toHaveAttribute(
        "aria-placeholder",
        "Type a message...",
      );
    });

    it("shows the conversation area", () => {
      renderChat();
      simulateChatReady();
      expect(document.querySelector('[class*="mx-auto"]')).toBeInTheDocument();
    });

    it("shows a Check Out button in the cashier bar", () => {
      renderChat();
      simulateChatReady();
      expect(
        screen.getByRole("button", { name: /check out/i }),
      ).toBeInTheDocument();
    });

    describe("checkout flow", () => {
      it("opens the checkout modal when Check Out is clicked", async () => {
        const user = userEvent.setup();
        renderChat();
        simulateChatReady();
        await user.click(screen.getByRole("button", { name: /check out/i }));
        expect(screen.getByText("Close your day")).toBeInTheDocument();
      });
    });

    describe("thinking broadcasts", () => {
      it("shows thinking indicator when thinking broadcast is true", () => {
        renderChat();
        simulateChatReady();
        act(() => getCapturedHandler().received({ thinking: true }));
        expect(document.querySelectorAll(".animate-bounce")).toHaveLength(3);
      });

      it("hides thinking indicator when thinking broadcast goes false", () => {
        renderChat();
        simulateChatReady();
        act(() => getCapturedHandler().received({ thinking: true }));
        act(() => getCapturedHandler().received({ thinking: false }));
        expect(document.querySelectorAll(".animate-bounce")).toHaveLength(0);
      });
    });

    describe("autocomplete", () => {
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

      it("does not show autocomplete before any catalog_services broadcast", () => {
        renderChat();
        simulateChatReady();
        simulateTyping("start a h");
        expect(
          screen.queryByLabelText("autocomplete"),
        ).not.toBeInTheDocument();
      });
    });
  });

  describe("shared-state broadcasts (handled by CareAppProvider)", () => {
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
});
