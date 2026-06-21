import { render, screen, act } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useEffect } from "react";
import { List } from "immutable";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { mockConsumer, mockSubscription } from "@rails/actioncable";
import { QueuePanel } from "../index";

// ── Helpers ───────────────────────────────────────────────────────────────────

function ContextSeeder({ customers, children }) {
  const { setCustomers } = useCareApp();
  useEffect(() => {
    if (customers) setCustomers(customers);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

// Registers a spy as the chat editor callback so setChatInput calls are
// observable in tests without needing a real Lexical editor.
function RegisterSpy({ spy }) {
  const { registerChatEditor } = useCareApp();
  useEffect(() => {
    registerChatEditor(spy);
    return () => registerChatEditor(null);
  }, [registerChatEditor, spy]);
  return null;
}

function renderPanel(customers) {
  return render(
    <CareAppProvider>
      <ContextSeeder customers={customers}>
        <QueuePanel />
      </ContextSeeder>
    </CareAppProvider>,
  );
}

function renderPanelWithSpy(spy) {
  return render(
    <CareAppProvider>
      <RegisterSpy spy={spy} />
      <QueuePanel />
    </CareAppProvider>,
  );
}

// Returns the ActionCable subscription handler captured when CareAppProvider
// mounted. Must be called after renderPanel().
function capturedHandler() {
  return mockConsumer.subscriptions.create.mock.calls[0][1];
}

function broadcastAccount(account = { id: 1, name: "Receptionist" }) {
  act(() => capturedHandler().received({ account }));
}

function broadcastCashier(cashier = { id: 1, name: "Terminal A" }) {
  act(() => capturedHandler().received({ cashier }));
}

function customerWith(bookings) {
  return { id: Math.random(), name: "c", bookings };
}

// No waiting_since so waitingMinutes() returns 0 — avoids the warning/urgent
// badge rendering a competing digit in the DOM.
const UPCOMING_BOOKING = {
  queue_id: "Q-1",
  queue_status: "Upcoming",
  customer_full_name: "Ana",
  customer_code: "CM1",
  pro_full_name: "",
  waiting_since: "",
  in_session_since: "",
  service: "Haircut",
  position: 1,
};

// ── Tests ─────────────────────────────────────────────────────────────────────

describe("QueuePanel", () => {
  beforeEach(() => {
    mockSubscription.perform = jest.fn();
    jest.clearAllMocks();
  });

  // ── PanelShell title (always rendered) ──────────────────────────────────────

  it("shows 'Queue' title in the header", () => {
    renderPanel();
    expect(screen.getByText("Queue")).toBeInTheDocument();
  });

  it("does not render a close button in the header", () => {
    renderPanel();
    expect(
      screen.queryByRole("button", { name: /close/i }),
    ).not.toBeInTheDocument();
  });

  // ── PanelShell count badge ───────────────────────────────────────────────────

  it("passes count to PanelShell when bookings are present", () => {
    // 2 customers × 1 booking each → total count = 2 in the PanelShell badge.
    // Each provider group shows count = 1 in its SectionHeader, so the only
    // element with "2" is the PanelShell badge.
    const customers = new List([
      customerWith([{ ...UPCOMING_BOOKING, queue_id: "Q-A", pro_code: "P-1", pro_full_name: "Alice" }]),
      customerWith([{ ...UPCOMING_BOOKING, queue_id: "Q-B", pro_code: "P-2", pro_full_name: "Bob" }]),
    ]);
    renderPanel(customers);
    expect(screen.getByText("2")).toBeInTheDocument();
  });

  it("passes undefined count (no badge) when no matching bookings", () => {
    renderPanel(new List([]));
    // The count is undefined — PanelShell should not render any digit badge.
    // "Queue" itself is text, so we verify no standalone digit appears.
    expect(screen.queryByText("0")).not.toBeInTheDocument();
    expect(screen.queryByText(/^\d+$/)).not.toBeInTheDocument();
  });

  // ── account falsy → QueueList, no CheckinCard ───────────────────────────────

  describe("when account is not yet received (falsy)", () => {
    it("renders QueueList, not CheckinCard", () => {
      renderPanel(new List([]));
      // QueueList renders an empty-state message; CheckinCard renders an
      // "Open register" button.
      expect(screen.getByText(/no one in queue/i)).toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /open register/i }),
      ).not.toBeInTheDocument();
    });
  });

  // ── account present, cashier falsy → CheckinCard ────────────────────────────

  describe("when account is received and cashier is falsy", () => {
    it("renders CheckinCard, not QueueList", () => {
      renderPanel(new List([]));
      broadcastAccount();
      // CheckinCard is present
      expect(
        screen.getByRole("button", { name: /open register/i }),
      ).toBeInTheDocument();
      // QueueList empty-state is gone
      expect(screen.queryByText(/no one in queue/i)).not.toBeInTheDocument();
    });
  });

  // ── account present, cashier truthy → QueueList ─────────────────────────────

  describe("when account and cashier are both received", () => {
    it("renders QueueList, not CheckinCard", () => {
      renderPanel(new List([]));
      broadcastAccount();
      broadcastCashier();
      // Cashier received — switch back to QueueList
      expect(screen.getByText(/no one in queue/i)).toBeInTheDocument();
      expect(
        screen.queryByRole("button", { name: /open register/i }),
      ).not.toBeInTheDocument();
    });

    it("renders booking rows inside QueueList", () => {
      const customers = new List([customerWith([UPCOMING_BOOKING])]);
      renderPanel(customers);
      broadcastAccount();
      broadcastCashier();
      expect(screen.getByText("Ana")).toBeInTheDocument();
    });
  });

  // ── onCheckin → perform("checkin", { opening_cash_cents }) ──────────────────

  describe("CheckinCard onCheckin callback", () => {
    it("calls perform('checkin', { opening_cash_cents }) with the value from CheckinCard", async () => {
      const user = userEvent.setup();
      renderPanel(new List([]));
      broadcastAccount(); // showCheckin becomes true

      // Type a valid opening float in the CheckinCard input
      await user.type(screen.getByRole("spinbutton"), "500");
      await user.click(
        screen.getByRole("button", { name: /open register/i }),
      );

      // perform is wired to channelRef.current?.perform — the ActionCable
      // subscription mock exposes a `perform` spy via mockSubscription.
      // We verify the channel received the correct action by checking what
      // perform was called with on the subscription.
      expect(mockSubscription.perform).toHaveBeenCalledWith("checkin", {
        opening_cash_cents: 50000,
      });
    });
  });

  // ── AddToQueue footer button ─────────────────────────────────────────────────

  describe("AddToQueue", () => {
    it("renders a 'Queue Customer' button in the panel footer", () => {
      renderPanel();
      expect(
        screen.getByRole("button", { name: /queue customer/i }),
      ).toBeInTheDocument();
    });

    it("calls setChatInput with 'queue customer ' when the button is clicked", async () => {
      const user = userEvent.setup();
      const spy = jest.fn();
      renderPanelWithSpy(spy);

      await user.click(screen.getByRole("button", { name: /queue customer/i }));

      expect(spy).toHaveBeenCalledTimes(1);
      expect(spy).toHaveBeenCalledWith("queue customer ");
    });
  });

  // ── booking count from filterCustomersByBookings ("Upcoming" + "In session") ─

  it("only counts Upcoming and In session bookings in the badge", () => {
    // Spread matching bookings across 3 different providers so each SectionHeader
    // shows count=1, while the PanelShell badge shows the total (3).
    // Done and Cancelled bookings are excluded by filterCustomersByBookings.
    const b = (id, status, proCode, proName) => ({
      ...UPCOMING_BOOKING,
      queue_id: `Q-${id}`,
      queue_status: status,
      pro_code: proCode,
      pro_full_name: proName,
    });
    const customers = new List([
      customerWith([b(1, "Upcoming", "P-1", "Alice"), b(5, "Done", "P-1", "Alice")]),
      customerWith([b(2, "In session", "P-2", "Bob")]),
      customerWith([b(3, "Upcoming", "P-3", "Carol"), b(6, "Cancelled", "P-3", "Carol")]),
    ]);
    renderPanel(customers);
    // 3 bookings match (Upcoming×2 + In session×1); Done/Cancelled excluded
    // PanelShell badge = "3"; each SectionHeader shows "1" → no collision
    expect(screen.getByText("3")).toBeInTheDocument();
  });
});
