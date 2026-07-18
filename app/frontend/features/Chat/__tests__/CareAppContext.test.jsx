import { renderHook, act } from "@testing-library/react";
import { List } from "immutable";
import { mockConsumer } from "@rails/actioncable";
import {
  CareAppProvider,
  useCareApp,
  updateCollection,
  filterCustomersByBookings,
  filterOrdersByStatus,
  filterProvidersByAvailability,
} from "../CareAppContext";

// ── Pure utility functions ────────────────────────────────────────────────────

describe("updateCollection", () => {
  it("updates an existing item matched by id", () => {
    const existing = new List([
      { id: "1", name: "Alice" },
      { id: "2", name: "Bob" },
    ]);
    const incoming = [{ id: "2", name: "Bob Updated" }];
    const result = updateCollection(incoming)(existing);
    expect(result.find((o) => o.id === "2").name).toBe("Bob Updated");
  });

  it("appends items whose id is not in the existing list", () => {
    const existing = new List([{ id: "1", name: "Alice" }]);
    const incoming = [{ id: "2", name: "Carol" }];
    const result = updateCollection(incoming)(existing);
    expect(result.size).toBe(2);
    expect(result.find((o) => o.id === "2").name).toBe("Carol");
  });

  it("does not modify items absent from the incoming collection", () => {
    const existing = new List([
      { id: "1", name: "Alice" },
      { id: "2", name: "Bob" },
    ]);
    const incoming = [{ id: "2", name: "Bob Updated" }];
    const result = updateCollection(incoming)(existing);
    expect(result.find((o) => o.id === "1").name).toBe("Alice");
  });

  it("merges and dedupes using a custom idKey instead of 'id'", () => {
    const existing = new List([
      { event_id: "E1", status: "tentative" },
      { event_id: "E2", status: "tentative" },
    ]);
    const incoming = [{ event_id: "E2", status: "confirmed" }];
    const result = updateCollection(incoming, "event_id")(existing);

    expect(result.size).toBe(2);
    expect(result.find((b) => b.event_id === "E1").status).toBe("tentative");
    expect(result.find((b) => b.event_id === "E2").status).toBe("confirmed");
  });
});

describe("filterCustomersByBookings", () => {
  const customers = new List([
    {
      id: "1",
      name: "Alice",
      bookings: [
        { queue_status: "Upcoming", "Queue ID": "Q-A1" },
        { queue_status: "Done", "Queue ID": "Q-A2" },
      ],
    },
    {
      id: "2",
      name: "Bob",
      bookings: [{ queue_status: "In session", "Queue ID": "Q-B1" }],
    },
    {
      id: "3",
      name: "Carol",
      bookings: [],
    },
  ]);

  it("returns entries for bookings matching a single queue_status string", () => {
    const result = filterCustomersByBookings(customers, "Upcoming");
    expect(result.size).toBe(1);
  });

  it("includes entries for each matching booking (multiple bookings per customer)", () => {
    // Alice has one Upcoming booking + one Done. Bob has In session.
    const upcoming = filterCustomersByBookings(customers, "Upcoming");
    const inSession = filterCustomersByBookings(customers, "In session");
    expect(upcoming.size).toBe(1);
    expect(inSession.size).toBe(1);
  });

  it("accepts an array of statuses and returns matches for any", () => {
    const result = filterCustomersByBookings(customers, [
      "Upcoming",
      "In session",
    ]);
    expect(result.size).toBe(2);
  });

  it("returns an empty list when no bookings match the status", () => {
    const result = filterCustomersByBookings(customers, "Cancelled");
    expect(result.size).toBe(0);
  });

  it("returns an empty list when no customers have bookings", () => {
    const result = filterCustomersByBookings(
      new List([{ id: "3", name: "Carol", bookings: [] }]),
      "Upcoming",
    );
    expect(result.size).toBe(0);
  });

  it("does not throw when a customer has null bookings", () => {
    const result = filterCustomersByBookings(
      new List([{ id: "4", name: "Dave", bookings: null }]),
      "Upcoming",
    );
    expect(result.size).toBe(0);
  });

  it("does not throw when a customer has undefined bookings", () => {
    const result = filterCustomersByBookings(
      new List([{ id: "5", name: "Eve" }]),
      "Upcoming",
    );
    expect(result.size).toBe(0);
  });

  it("uses the default map function which produces 'name #Queue_ID' strings", () => {
    const result = filterCustomersByBookings(
      new List([
        {
          id: "1",
          name: "Alice",
          bookings: [{ queue_status: "Upcoming", queue_id: "Q-001" }],
        },
      ]),
      "Upcoming",
    );
    expect(result.get(0)).toBe("Alice #Q-001");
  });

  it("accepts a custom map function", () => {
    const result = filterCustomersByBookings(
      new List([
        {
          id: "1",
          name: "Alice",
          bookings: [{ queue_status: "Upcoming", "Queue ID": "Q-001" }],
        },
      ]),
      "Upcoming",
      (_booking, customer) => customer.name,
    );
    expect(result.get(0)).toBe("Alice");
  });
});

describe("filterOrdersByStatus", () => {
  const orders = new List([
    { id: 1, status: "checking_out" },
    { id: 2, status: "checking_out" },
    { id: 3, status: "draft" },
    { id: 4, status: "paid" },
  ]);

  it("returns only orders matching the given status", () => {
    const result = filterOrdersByStatus(orders, "checking_out");
    expect(result.size).toBe(2);
  });

  it("returns an empty list when no orders match", () => {
    const result = filterOrdersByStatus(orders, "cancelled");
    expect(result.size).toBe(0);
  });

  it("returns a single order when only one matches", () => {
    const result = filterOrdersByStatus(orders, "paid");
    expect(result.size).toBe(1);
    expect(result.get(0).id).toBe(4);
  });
});

describe("filterProvidersByAvailability", () => {
  const providers = new List([
    { name: "Alice", availability: "available" },
    { name: "Bob", availability: "busy" },
    { name: "Carol", availability: "available" },
  ]);

  it("returns providers matching the given availability status", () => {
    const result = filterProvidersByAvailability(providers, "available");
    expect(result.size).toBe(2);
  });

  it("returns an empty list when no providers match", () => {
    const result = filterProvidersByAvailability(providers, "offline");
    expect(result.size).toBe(0);
  });

  it("returns only busy providers when filtering by 'busy'", () => {
    const result = filterProvidersByAvailability(providers, "busy");
    expect(result.size).toBe(1);
    expect(result.get(0).name).toBe("Bob");
  });
});

// ── CareAppProvider + useCareApp hook ────────────────────────────────────────

describe("CareAppProvider / useCareApp", () => {
  function wrapper({ children }) {
    return <CareAppProvider>{children}</CareAppProvider>;
  }

  it("provides initial empty Immutable Lists for all state slices", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(List.isList(result.current.products)).toBe(true);
    expect(List.isList(result.current.orders)).toBe(true);
    expect(List.isList(result.current.invoices)).toBe(true);
    expect(List.isList(result.current.services)).toBe(true);
    expect(List.isList(result.current.customers)).toBe(true);
    expect(List.isList(result.current.providers)).toBe(true);
  });

  it("exposes setter functions for every state slice", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(typeof result.current.setProducts).toBe("function");
    expect(typeof result.current.setOrders).toBe("function");
    expect(typeof result.current.setInvoices).toBe("function");
    expect(typeof result.current.setServices).toBe("function");
    expect(typeof result.current.setCustomers).toBe("function");
    expect(typeof result.current.setProviders).toBe("function");
  });

  it("updates customers when setCustomers is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newCustomers = new List([{ id: "1", name: "Alice" }]);

    act(() => {
      result.current.setCustomers(newCustomers);
    });

    expect(result.current.customers).toBe(newCustomers);
    expect(result.current.customers.size).toBe(1);
  });

  it("updates orders when setOrders is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newOrders = new List([{ id: 1, status: "checking_out" }]);

    act(() => {
      result.current.setOrders(newOrders);
    });

    expect(result.current.orders.size).toBe(1);
  });

  it("updates services when setServices is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newServices = new List([{ name: "Haircut" }, { name: "Massage" }]);

    act(() => {
      result.current.setServices(newServices);
    });

    expect(result.current.services.size).toBe(2);
  });

  it("updates providers when setProviders is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newProviders = new List([
      { name: "Dr. Smith", availability: "available" },
    ]);

    act(() => {
      result.current.setProviders(newProviders);
    });

    expect(result.current.providers.size).toBe(1);
  });

  it("updates products when setProducts is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newProducts = new List([{ id: 1, name: "Shampoo" }]);

    act(() => {
      result.current.setProducts(newProducts);
    });

    expect(result.current.products.size).toBe(1);
  });

  it("updates invoices when setInvoices is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newInvoices = new List([{ id: 1 }]);

    act(() => {
      result.current.setInvoices(newInvoices);
    });

    expect(result.current.invoices.size).toBe(1);
  });

  it("state slices are independent — updating one does not reset others", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });

    act(() => {
      result.current.setCustomers(new List([{ id: "1", name: "Alice" }]));
    });

    act(() => {
      result.current.setServices(new List([{ name: "Haircut" }]));
    });

    // customers should still be set after services update
    expect(result.current.customers.size).toBe(1);
    expect(result.current.services.size).toBe(1);
  });

  it("returns null from useCareApp when used outside of CareAppProvider", () => {
    // React will throw if context is null and destructuring is attempted, but
    // the raw return value from the hook is null in that case.
    const { result } = renderHook(() => useCareApp());
    expect(result.current).toBeNull();
  });

  it("defaults cashier to null and currency to PHP", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(result.current.cashier).toBeNull();
    expect(result.current.currency).toBe("PHP");
    expect(result.current.cashierError).toBeNull();
  });

  it("exposes setters for cashier, currency and cashierError", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(typeof result.current.setCashier).toBe("function");
    expect(typeof result.current.setCurrency).toBe("function");
    expect(typeof result.current.setCashierError).toBe("function");
  });

  it("updates cashier when setCashier is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    act(() => {
      result.current.setCashier({ hashid: "T-ABC", state: "open" });
    });
    expect(result.current.cashier).toEqual({ hashid: "T-ABC", state: "open" });
  });

  it("provides an initial empty Immutable List for bookings", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(List.isList(result.current.bookings)).toBe(true);
    expect(result.current.bookings.size).toBe(0);
  });

  it("exposes a setter for bookings", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    expect(typeof result.current.setBookings).toBe("function");
  });

  it("updates bookings when setBookings is called", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper });
    const newBookings = new List([{ event_id: "Q1", status: "tentative" }]);

    act(() => {
      result.current.setBookings(newBookings);
    });

    expect(result.current.bookings.size).toBe(1);
  });
});

describe("CareAppProvider received()", () => {
  const handler = () => mockConsumer.subscriptions.create.mock.calls[0][1];

  beforeEach(() => jest.clearAllMocks());

  it("clears the ephemeral trace on a clear_trace message", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper: CareAppProvider });

    act(() =>
      handler().received({
        reply: {
          role: "assistant",
          content: { status: "ephemeral", steps: [{ type: "thought", text: "Working" }] },
        },
      }),
    );
    expect(result.current.ephemeralMsg).not.toBeNull();

    act(() => handler().received({ clear_trace: true }));
    expect(result.current.ephemeralMsg).toBeNull();
  });

  it("merges bookings from a received broadcast", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper: CareAppProvider });

    act(() =>
      handler().received({ bookings: [{ event_id: "Q1", status: "tentative" }] }),
    );

    expect(result.current.bookings.size).toBe(1);
    expect(result.current.bookings.get(0).event_id).toBe("Q1");
  });

  it("preserves prior bookings when a later broadcast delivers a new booking (seed then delta)", () => {
    const { result } = renderHook(() => useCareApp(), { wrapper: CareAppProvider });

    act(() =>
      handler().received({
        bookings: [
          { event_id: "Q1", status: "tentative" },
          { event_id: "Q2", status: "tentative" },
        ],
      }),
    );
    expect(result.current.bookings.size).toBe(2);

    act(() =>
      handler().received({ bookings: [{ event_id: "Q3", status: "tentative" }] }),
    );

    expect(result.current.bookings.size).toBe(3);
    expect(result.current.bookings.map((b) => b.event_id).toArray().sort()).toEqual([
      "Q1",
      "Q2",
      "Q3",
    ]);
  });
});
