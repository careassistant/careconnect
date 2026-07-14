import { renderHook, act } from "@testing-library/react";
import { List } from "immutable";
import { mockConsumer } from "@rails/actioncable";
import { useCommandTemplates } from "../useCommandTemplates";
import { CareAppProvider, useCareApp } from "../../CareAppContext";

// Combined hook so tests can mutate context state and observe commandTemplates
// in a single renderHook call.
function useCombined() {
  return {
    cmd: useCommandTemplates(),
    ctx: useCareApp(),
  };
}

function makeCustomerWithBookings(name, queueStatus, bookingOverrides = {}) {
  return {
    id: name,
    name,
    bookings: [{ queue_status: queueStatus, queue_id: `Q-${name}`, ...bookingOverrides }],
  };
}

function makeAssignedCustomer(name, { queueId, proName, proCode }) {
  return makeCustomerWithBookings(name, "Upcoming", {
    queue_id: queueId,
    pro_code: proCode,
    pro_full_name: proName,
  });
}

const AVAILABLE_PROVIDER = { id: "P-001", name: "Dr. Smith", availability: "available" };
const UNAVAILABLE_PROVIDER = { id: "P-002", name: "Dr. Jones", availability: "unavailable" };

// Simulate the ActionCable channel delivering account + cashier to the CareAppProvider.
// Must be called after renderHook so that the subscription is registered.
function simulateCheckedInCashier() {
  const handler = mockConsumer.subscriptions.create.mock.calls[0][1];
  act(() => {
    handler.received({ account: { id: 1, name: "Test Cashier" } });
    handler.received({ cashier: { id: 1, name: "Cashier Terminal" } });
  });
}

// Find the unassigned "start" template — has a non-freeform "customer" slot.
function findUnassignedStartTemplate(templates) {
  return templates.find(
    (t) =>
      t.segments[0].text === "start " &&
      t.segments.some((s) => s.name === "customer" && !s.freeform),
  );
}

// Find an assigned "start" template — literal embeds the customer name.
function findAssignedStartTemplate(templates, customerDisplay) {
  return templates.find(
    (t) => t.segments[0].text === `start ${customerDisplay} `,
  );
}

describe("useCommandTemplates", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe("initial state", () => {
    it("returns commandTemplates as an array", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      expect(Array.isArray(result.current.commandTemplates)).toBe(true);
    });

    it("only returns commandTemplates — no setters or raw state", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      expect(Object.keys(result.current)).toEqual(["commandTemplates"]);
    });
  });

  describe("commandTemplates shape with empty context state", () => {
    it("does not include the start template when there are no waiting customers", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const startTemplate = findUnassignedStartTemplate(
        result.current.commandTemplates,
      );
      expect(startTemplate).toBeUndefined();
    });

    it("always includes the queue customer template (no cashier required)", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const queueTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "queue customer ",
      );
      expect(queueTemplate).toBeDefined();
    });

    it("does not include the finish session template when there are no in-session customers", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const finishTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "finish the session for ",
      );
      expect(finishTemplate).toBeUndefined();
    });

    it("always includes the attendance template (no cashier required)", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const attendanceTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "attendance: ",
      );
      expect(attendanceTemplate).toBeDefined();
    });
  });

  describe("non-cashier commandTemplates (always present)", () => {
    it("contains queue and attendance templates even when no cashier is set", () => {
      // These four template families must be present without a logged-in cashier:
      // cancel, transfer, queue, attendance
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const templates = result.current.cmd.commandTemplates;

      // cancel queued
      expect(templates.find((t) => t.segments[0].text === "cancel queued ")).toBeDefined();
      // transfer
      expect(templates.find((t) => t.segments[0].text === "transfer ")).toBeDefined();
      // queue customer
      expect(templates.find((t) => t.segments[0].text === "queue customer ")).toBeDefined();
      // attendance
      expect(templates.find((t) => t.segments[0].text === "attendance: ")).toBeDefined();
    });

    it("does not include cashier-gated templates (start/finish/orders) when no cashier", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([
            makeCustomerWithBookings("Alice", "Upcoming"),
            makeCustomerWithBookings("Bob", "In session"),
          ]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setOrders(
          new List([{ id: 1, receipt_number: "ORD-001", customer: { name: "Alice" }, status: "checking_out" }]),
        );
      });

      const templates = result.current.cmd.commandTemplates;

      expect(findUnassignedStartTemplate(templates)).toBeUndefined();
      expect(templates.find((t) => t.segments[0].text === "finish the session for ")).toBeUndefined();
      expect(templates.find((t) => t.segments[0].text === "add product ")).toBeUndefined();
    });
  });

  describe("available_providers filter", () => {
    it("start template provider slot excludes unavailable providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(
          new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]),
        );
      });

      const startTemplate = findUnassignedStartTemplate(result.current.cmd.commandTemplates);
      const providerSlot = startTemplate.segments.find((s) => s.name === "provider");
      // Dr. Jones (unavailable) must not appear
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001"]);
      expect(providerSlot.options).not.toContain("Dr. Jones #P-002");
    });

    it("transfer template provider slot excludes unavailable providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(
          new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]),
        );
      });

      const transferTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "transfer ",
      );
      const providerSlot = transferTemplate.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001"]);
    });

    it("enqueue template provider slot includes ALL providers regardless of availability", () => {
      // queue customer uses all_providers (not filtered by availability)
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setProviders(
          new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]),
        );
      });

      const enqueueTemplate = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "queue customer " &&
          t.segments.some((s) => s.type === "slot" && s.name === "provider"),
      );
      const providerSlot = enqueueTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "provider",
      );
      // Both available and unavailable providers appear in enqueue
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001", "Dr. Jones #P-002"]);
    });

    it("offers an optional-phone enqueue variant with a contact number slot before the provider", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const phoneVariant = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "queue customer " &&
          t.segments.some((s) => s.type === "slot" && s.name === "contact number") &&
          t.segments.some((s) => s.type === "slot" && s.name === "provider"),
      );

      expect(phoneVariant).toBeDefined();
      expect(phoneVariant.segments.map((s) => s.name ?? s.text)).toEqual([
        "queue customer ",
        "customer name",
        " ",
        "contact number",
        " for ",
        "provider",
      ]);
      const contactSlot = phoneVariant.segments.find((s) => s.name === "contact number");
      expect(contactSlot).toMatchObject({ type: "slot", freeform: true, options: [] });
    });

    it("keeps a no-phone enqueue variant (phone stays optional)", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const noPhoneVariant = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "queue customer " &&
          t.segments.some((s) => s.type === "slot" && s.name === "provider") &&
          t.segments.every((s) => s.name !== "contact number"),
      );

      expect(noPhoneVariant).toBeDefined();
    });

    it("attendance template provider slot includes ALL providers regardless of availability", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setProviders(
          new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]),
        );
      });

      const attendanceTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "attendance: ",
      );
      const providerSlot = attendanceTemplate.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001", "Dr. Jones #P-002"]);
    });
  });

  describe("unassigned start template (customers without pro_code)", () => {
    it("appears for customers whose bookings have no pro_code", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeDefined();
    });

    it("excludes customers whose bookings have a pro_code", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([
            makeAssignedCustomer("Alice", {
              queueId: "Q-001",
              proName: "Dr. Smith",
              proCode: "P-001",
            }),
          ]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      // Alice has a pro_code so she should NOT appear in the unassigned template
      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("is absent when there are no available providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
      });

      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("has six segments: literal start, customer, literal space, service, literal with, provider", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const startTemplate = findUnassignedStartTemplate(
        result.current.cmd.commandTemplates,
      );
      expect(startTemplate.segments).toHaveLength(6);
      expect(startTemplate.segments[0]).toMatchObject({ type: "literal", text: "start " });
      expect(startTemplate.segments[1]).toMatchObject({ type: "slot", name: "customer" });
      expect(startTemplate.segments[2]).toMatchObject({ type: "literal", text: " " });
      expect(startTemplate.segments[3]).toMatchObject({ type: "slot", name: "service" });
      expect(startTemplate.segments[4]).toMatchObject({ type: "literal", text: " with " });
      expect(startTemplate.segments[5]).toMatchObject({ type: "slot", name: "provider" });
    });

    it("customer slot contains formatted name + queue ID for Upcoming bookings", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([
            makeCustomerWithBookings("Alice", "Upcoming"),
            makeCustomerWithBookings("Bob", "Upcoming"),
          ]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const startTemplate = findUnassignedStartTemplate(
        result.current.cmd.commandTemplates,
      );
      const customerSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "customer",
      );
      expect(customerSlot.options).toEqual(["Alice #Q-Alice", "Bob #Q-Bob"]);
    });

    it("service slot reflects services from context", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setServices(
          new List([
            { name: "haircut", id: "SVC-1" },
            { name: "massage", id: "SVC-2" },
          ]),
        );
      });

      const startTemplate = findUnassignedStartTemplate(
        result.current.cmd.commandTemplates,
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual(["haircut #SVC-1", "massage #SVC-2"]);
    });

    it("service slot starts empty when services context is an empty List", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const startTemplate = findUnassignedStartTemplate(
        result.current.cmd.commandTemplates,
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual([]);
    });
  });

  describe("assigned start templates (customers with pro_code)", () => {
    const ASSIGNED = makeAssignedCustomer("John Smith", {
      queueId: "Q-001",
      proName: "Dr. Smith",
      proCode: "P-001",
    });

    it("generates one template per assigned waiting customer", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });
      const second = makeAssignedCustomer("Jane Doe", {
        queueId: "Q-002",
        proName: "Dr. Jones",
        proCode: "P-002",
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(new List([ASSIGNED, second]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(findAssignedStartTemplate(result.current.cmd.commandTemplates, "John Smith #Q-001")).toBeDefined();
      expect(findAssignedStartTemplate(result.current.cmd.commandTemplates, "Jane Doe #Q-002")).toBeDefined();
    });

    it("embeds the customer + queue id in the opening literal", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(new List([ASSIGNED]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = findAssignedStartTemplate(
        result.current.cmd.commandTemplates,
        "John Smith #Q-001",
      );
      expect(template.segments[0].text).toBe("start John Smith #Q-001 ");
    });

    it("embeds the provider name + code in the closing literal", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(new List([ASSIGNED]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = findAssignedStartTemplate(
        result.current.cmd.commandTemplates,
        "John Smith #Q-001",
      );
      expect(template.segments[2].text).toBe(" with Dr. Smith #P-001");
    });

    it("has a service slot in the middle", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(new List([ASSIGNED]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setServices(new List([{ name: "haircut", id: "SVC-1" }]));
      });

      const template = findAssignedStartTemplate(
        result.current.cmd.commandTemplates,
        "John Smith #Q-001",
      );
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "service" });
      expect(template.segments[1].options).toEqual(["haircut #SVC-1"]);
    });

    it("returns no assigned templates when there are no available providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(new List([ASSIGNED]));
        // no providers set
      });

      expect(findAssignedStartTemplate(result.current.cmd.commandTemplates, "John Smith #Q-001")).toBeUndefined();
    });

    it("returns no assigned templates when there are no assigned customers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      // Alice has no pro_code so no assigned template should exist
      const assignedTemplates = result.current.cmd.commandTemplates.filter(
        (t) => t.segments[0].text?.startsWith("start ") && t.segments.length === 3,
      );
      expect(assignedTemplates).toHaveLength(0);
    });
  });

  describe("cancel queued template", () => {
    it("appears for any waiting customer regardless of pro_code", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
      });

      const cancelTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "cancel queued ",
      );
      expect(cancelTemplate).toBeDefined();
    });

    it("is absent when there are no waiting customers", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const cancelTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "cancel queued ",
      );
      expect(cancelTemplate).toBeUndefined();
    });

    it("customer slot contains ALL waiting customers (assigned and unassigned)", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([
            makeCustomerWithBookings("Alice", "Upcoming"),
            makeAssignedCustomer("Bob", { queueId: "Q-Bob", proName: "Dr. Smith", proCode: "P-001" }),
          ]),
        );
      });

      const cancelTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "cancel queued ",
      );
      const customerSlot = cancelTemplate.segments.find((s) => s.name === "customer");
      expect(customerSlot.options).toEqual(
        expect.arrayContaining(["Alice #Q-Alice", "Bob #Q-Bob"]),
      );
    });
  });

  describe("transfer template", () => {
    it("appears when there are waiting customers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
      });

      const transferTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "transfer ",
      );
      expect(transferTemplate).toBeDefined();
    });

    it("is absent when there are no waiting customers", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const transferTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "transfer ",
      );
      expect(transferTemplate).toBeUndefined();
    });

    it("has the correct structure: transfer, customer, to, provider", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "transfer ",
      );
      expect(template.segments).toHaveLength(4);
      expect(template.segments[0]).toMatchObject({ type: "literal", text: "transfer " });
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "customer" });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " to " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "provider" });
    });

    it("provider slot uses available providers only", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "transfer ",
      );
      const providerSlot = template.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001"]);
    });
  });

  describe("finish template — conditional on in-session customers", () => {
    it("appears when there is at least one in-session customer", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "In session")]),
        );
      });

      const finishTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "finish the session for ",
      );
      expect(finishTemplate).toBeDefined();
    });

    it("customer slot contains formatted name + queue ID for In session bookings", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Carol", "In session")]),
        );
      });

      const finishTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "finish the session for ",
      );
      const customerSlot = finishTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "customer",
      );
      expect(customerSlot.options).toEqual(["Carol #Q-Carol"]);
    });
  });

  describe("provider slot — reflects providers from context", () => {
    it("provider slot in start template reflects available providers from context", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(
          new List([
            { id: "P-001", name: "Dr. Smith", availability: "available" },
            { id: "P-002", name: "Dr. Jones", availability: "available" },
          ]),
        );
      });

      const startTemplate = findUnassignedStartTemplate(
        result.current.cmd.commandTemplates,
      );
      const providerSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "provider",
      );
      expect(providerSlot.options).toEqual([
        "Dr. Smith #P-001",
        "Dr. Jones #P-002",
      ]);
    });

    it("enqueue template provider slot reflects all providers from context", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setProviders(
          new List([{ id: "P-001", name: "Dr. Smith" }]),
        );
      });

      const enqueueTemplate = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "queue customer " &&
          t.segments.some((s) => s.type === "slot" && s.name === "provider"),
      );
      const providerSlot = enqueueTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "provider",
      );
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001"]);
    });
  });

  describe("memoization", () => {
    it("returns the same commandTemplates reference when context state has not changed", () => {
      const { result, rerender } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const first = result.current.commandTemplates;
      rerender();
      expect(result.current.commandTemplates).toEqual(first);
    });

    it("returns a new commandTemplates reference after services are updated", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });
      const first = result.current.cmd.commandTemplates;

      act(() => {
        result.current.ctx.setServices(new List([{ name: "haircut" }]));
      });

      expect(result.current.cmd.commandTemplates).not.toBe(first);
    });

    it("returns a new commandTemplates reference after customers are updated", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });
      const first = result.current.cmd.commandTemplates;

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
      });

      expect(result.current.cmd.commandTemplates).not.toBe(first);
    });
  });

  describe("orders templates — qty slot freeform flag", () => {
    function seedOrders(ctx) {
      ctx.setOrders(
        new List([
          {
            id: 1,
            receipt_number: "ORD-2026-0001",
            customer: { name: "John Smith" },
            total: { cents: 50000, currency_iso: "PHP" },
            status: "checking_out",
          },
        ]),
      );
    }

    it("add product template qty slot has freeform: true", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        seedOrders(result.current.ctx);
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "add product ",
      );
      expect(template).toBeDefined();
      const qtySlot = template.segments.find(
        (s) => s.type === "slot" && s.name === "qty",
      );
      expect(qtySlot).toBeDefined();
      expect(qtySlot.freeform).toBe(true);
    });

    it("add product template qty slot has options ['1', '2', '3']", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        seedOrders(result.current.ctx);
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add product ",
      );
      const qtySlot = template.segments.find(
        (s) => s.type === "slot" && s.name === "qty",
      );
      expect(qtySlot.options).toEqual(["1", "2", "3"]);
    });

    it("add service template qty slot has freeform: true", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        seedOrders(result.current.ctx);
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "add service ",
      );
      expect(template).toBeDefined();
      const qtySlot = template.segments.find(
        (s) => s.type === "slot" && s.name === "qty",
      );
      expect(qtySlot).toBeDefined();
      expect(qtySlot.freeform).toBe(true);
    });

    it("add service template qty slot has options ['1', '2', '3']", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        seedOrders(result.current.ctx);
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add service ",
      );
      const qtySlot = template.segments.find(
        (s) => s.type === "slot" && s.name === "qty",
      );
      expect(qtySlot.options).toEqual(["1", "2", "3"]);
    });

    it("no orders templates are included when orders list is empty", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const addProductTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "add product ",
      );
      const addServiceTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "add service ",
      );
      expect(addProductTemplate).toBeUndefined();
      expect(addServiceTemplate).toBeUndefined();
    });
  });

  describe("orders templates — order slot format (#id suffix)", () => {
    // order option format: "<receipt_number> <customer.name> #<id>"
    // e.g. "ORD-2026-0001 John Smith #1"

    function findOrderSlot(template) {
      return template.segments.find((s) => s.type === "slot" && s.name === "order");
    }

    it("add product order slot includes receipt_number, customer name and #id", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([{ id: 42, receipt_number: "ORD-2026-0042", customer: { name: "Alice" }, status: "checking_out" }]),
        );
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add product ",
      );
      expect(findOrderSlot(template).options).toEqual(["ORD-2026-0042 Alice #42"]);
    });

    it("add service order slot includes #id", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([{ id: 7, receipt_number: "ORD-2026-0007", customer: { name: "Bob" }, status: "checking_out" }]),
        );
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add service ",
      );
      expect(findOrderSlot(template).options).toEqual(["ORD-2026-0007 Bob #7"]);
    });

    it("add line item (tax/discount/voucher) order slot includes #id", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([{ id: 5, receipt_number: "ORD-2026-0005", customer: { name: "Carol" }, status: "checking_out" }]),
        );
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add " && t.segments.some((s) => s.name === "line item"),
      );
      expect(template).toBeDefined();
      expect(findOrderSlot(template).options).toEqual(["ORD-2026-0005 Carol #5"]);
    });

    it("add item (fee/penalty/surcharge/tip) order slot includes #id", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([{ id: 9, receipt_number: "ORD-2026-0009", customer: { name: "Dave" }, status: "checking_out" }]),
        );
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add " && t.segments.some((s) => s.name === "item"),
      );
      expect(template).toBeDefined();
      expect(findOrderSlot(template).options).toEqual(["ORD-2026-0009 Dave #9"]);
    });

    it("multiple orders produce one option per order each with their own #id", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([
            { id: 1, receipt_number: "ORD-2026-0001", customer: { name: "John Smith" }, status: "checking_out" },
            { id: 2, receipt_number: "ORD-2026-0002", customer: { name: "Jane Doe" }, status: "checking_out" },
          ]),
        );
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "add product ",
      );
      expect(findOrderSlot(template).options).toEqual([
        "ORD-2026-0001 John Smith #1",
        "ORD-2026-0002 Jane Doe #2",
      ]);
    });
  });

  describe("orders templates — checking_out status filter", () => {
    function findAddProduct(templates) {
      return templates.find((t) => t.segments[0].text === "add product ");
    }

    function orderSlotOptions(template) {
      return template.segments.find((s) => s.name === "order").options;
    }

    it("excludes orders whose status is not checking_out", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([
            { id: 1, receipt_number: "ORD-2026-0001", customer: { name: "Alice" }, status: "in_progress" },
          ]),
        );
      });

      expect(findAddProduct(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("excludes orders with no status", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([
            { id: 2, receipt_number: "ORD-2026-0002", customer: { name: "Bob" } },
          ]),
        );
      });

      expect(findAddProduct(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("includes only checking_out orders when statuses are mixed", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setOrders(
          new List([
            { id: 1, receipt_number: "ORD-2026-0001", customer: { name: "Alice" }, status: "checking_out" },
            { id: 2, receipt_number: "ORD-2026-0002", customer: { name: "Bob" }, status: "in_progress" },
            { id: 3, receipt_number: "ORD-2026-0003", customer: { name: "Carol" }, status: "checking_out" },
          ]),
        );
      });

      const template = findAddProduct(result.current.cmd.commandTemplates);
      expect(template).toBeDefined();
      expect(orderSlotOptions(template)).toEqual([
        "ORD-2026-0001 Alice #1",
        "ORD-2026-0003 Carol #3",
      ]);
    });
  });

  describe("cashier gate — templates absent without account + cashier", () => {
    it("start template is absent even with waiting customers and available providers when no cashier", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      // no simulateCheckedInCashier — account and cashier remain null
      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("finish template is absent even with in-session customers when no cashier", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      // no simulateCheckedInCashier
      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "In session")]),
        );
      });

      const finishTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "finish the session for ",
      );
      expect(finishTemplate).toBeUndefined();
    });

    it("add product and add service templates are absent even with orders when no cashier", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      // no simulateCheckedInCashier
      act(() => {
        result.current.ctx.setOrders(
          new List([
            {
              id: 1,
              receipt_number: "ORD-2026-0001",
              customer: { name: "John Smith" },
              total: { cents: 50000, currency_iso: "PHP" },
              status: "checking_out",
            },
          ]),
        );
      });

      expect(
        result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "add product "),
      ).toBeUndefined();
      expect(
        result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "add service "),
      ).toBeUndefined();
    });
  });

  describe("cashier gate — cashier-gated templates appear when account + cashier are set", () => {
    it("start template appears after account and cashier are received from the channel", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      // template absent before cashier
      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeUndefined();

      simulateCheckedInCashier();

      // template present after cashier
      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeDefined();
    });
  });

  describe("markProviderAttendance template", () => {
    it("is always present even when context has no customers, services, or cashier", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const attendanceTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "attendance: ",
      );
      expect(attendanceTemplate).toBeDefined();
    });

    it("provider slot contains all providers, not just available ones", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setProviders(
          new List([
            { id: "P-001", name: "Dr. Smith", availability: "available" },
            { id: "P-002", name: "Dr. Jones", availability: "unavailable" },
          ]),
        );
      });

      const attendanceTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "attendance: ",
      );
      const providerSlot = attendanceTemplate.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001", "Dr. Jones #P-002"]);
    });

    it("has the correct structure: attendance, provider, is, reason", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const attendanceTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "attendance: ",
      );
      expect(attendanceTemplate.segments).toHaveLength(4);
      expect(attendanceTemplate.segments[0]).toMatchObject({ type: "literal", text: "attendance: " });
      expect(attendanceTemplate.segments[1]).toMatchObject({ type: "slot", name: "provider" });
      expect(attendanceTemplate.segments[2]).toMatchObject({ type: "literal", text: " is " });
      expect(attendanceTemplate.segments[3]).toMatchObject({
        type: "slot",
        name: "reason",
        options: ["late", "absent", "sick", "emergency leave"],
      });
    });
  });

  describe("walk-in freeform template (no waiting customers, available providers, cashier active)", () => {
    // The walk-in template opens with the literal "start new customer " (all in one segment).
    function findWalkInTemplate(templates) {
      return templates.find(
        (t) =>
          t.segments[0].text === "start new customer " &&
          t.segments.some((s) => s.name === "new customer name" && s.freeform === true),
      );
    }

    it("appears when there are no waiting customers but there are available providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(findWalkInTemplate(result.current.cmd.commandTemplates)).toBeDefined();
    });

    it("has a freeform new-customer-name slot with empty options", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = findWalkInTemplate(result.current.cmd.commandTemplates);
      const nameSlot = template.segments.find((s) => s.name === "new customer name");
      expect(nameSlot.freeform).toBe(true);
      expect(nameSlot.options).toEqual([]);
    });

    it("has the correct six-segment structure", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setServices(new List([{ name: "haircut" }]));
      });

      const template = findWalkInTemplate(result.current.cmd.commandTemplates);
      expect(template.segments).toHaveLength(6);
      expect(template.segments[0]).toMatchObject({ type: "literal", text: "start new customer " });
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "new customer name", freeform: true, options: [] });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "service" });
      expect(template.segments[4]).toMatchObject({ type: "literal", text: " with " });
      expect(template.segments[5]).toMatchObject({ type: "slot", name: "provider" });
    });

    it("service slot reflects current services", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setServices(
          new List([
            { name: "haircut", id: "SVC-1" },
            { name: "massage", id: "SVC-2" },
          ]),
        );
      });

      const template = findWalkInTemplate(result.current.cmd.commandTemplates);
      const serviceSlot = template.segments.find((s) => s.name === "service");
      expect(serviceSlot.options).toEqual(["haircut #SVC-1", "massage #SVC-2"]);
    });

    it("provider slot contains only available providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]));
      });

      const template = findWalkInTemplate(result.current.cmd.commandTemplates);
      const providerSlot = template.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001"]);
    });

    it("is absent when there are no available providers even with cashier", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      // no providers set
      expect(findWalkInTemplate(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("is absent without a checked-in cashier even when providers are available", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      // no simulateCheckedInCashier
      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(findWalkInTemplate(result.current.cmd.commandTemplates)).toBeUndefined();
    });

    it("coexists alongside the queued-customer start template when unassigned waiting customers exist", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      simulateCheckedInCashier();

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(findUnassignedStartTemplate(result.current.cmd.commandTemplates)).toBeDefined();
      expect(findWalkInTemplate(result.current.cmd.commandTemplates)).toBeDefined();
    });
  });

  describe("customerUtilsTemplates — new customer with contact number", () => {
    it("is always present regardless of cashier or context state", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const template = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "new customer ",
      );
      expect(template).toBeDefined();
    });

    it("has four segments: literal, freeform name slot, literal space, freeform contact slot", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const template = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "new customer ",
      );
      expect(template.segments).toHaveLength(4);
      expect(template.segments[0]).toMatchObject({ type: "literal", text: "new customer " });
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "first name last name", freeform: true, options: [] });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "contact number", freeform: true, options: [] });
    });
  });

  describe("standalone queue customer template (name-only, no provider slot)", () => {
    it("is always the first template in the list", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const first = result.current.commandTemplates[0];
      expect(first.segments[0]).toMatchObject({ type: "literal", text: "queue customer " });
      expect(first.segments).toHaveLength(2);
    });

    it("has a freeform customer name slot with no provider slot", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const template = result.current.commandTemplates[0];
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "customer name", freeform: true, options: [] });
      expect(template.segments.every((s) => s.name !== "provider")).toBe(true);
    });
  });

  describe("book_appointment template", () => {
    it("appears when there are customers and available providers", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      expect(template).toBeDefined();
    });

    it("has the correct structure: book, customer, with, provider, for, date & time", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      expect(template.segments).toHaveLength(6);
      expect(template.segments[0]).toMatchObject({ type: "literal", text: "book " });
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "customer" });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " with " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "provider" });
      expect(template.segments[4]).toMatchObject({ type: "literal", text: " for " });
      expect(template.segments[5]).toMatchObject({ type: "slot", name: "date & time", freeform: true, options: [] });
    });

    it("customer slot is freeform with no autocomplete options — any name can be typed", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      const customerSlot = template.segments.find((s) => s.name === "customer");
      expect(customerSlot).toMatchObject({ type: "slot", freeform: true, options: [] });
    });

    it("provider slot includes all providers regardless of availability", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ");
      const providerSlot = template.segments.find((s) => s.name === "provider");
      expect(providerSlot.options).toEqual(["Dr. Smith #P-001", "Dr. Jones #P-002"]);
    });

    it("is absent when there are no customers", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ")).toBeUndefined();
    });

    it("is absent when there are no providers", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ")).toBeUndefined();
    });

    it("is available without a checked-in cashier", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      // no simulateCheckedInCashier
      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "book ")).toBeDefined();
    });

    it("customer slot is freeform, so a brand-new name (not just existing customers) can be typed", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const noPhoneVariant = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "book " &&
          t.segments.every((s) => s.name !== "contact number"),
      );
      const customerSlot = noPhoneVariant.segments.find((s) => s.name === "customer");
      expect(customerSlot).toMatchObject({ type: "slot", freeform: true, options: [] });
    });

    it("offers an optional-phone book variant with a contact number slot before the provider", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const phoneVariant = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "book " &&
          t.segments.some((s) => s.type === "slot" && s.name === "contact number"),
      );

      expect(phoneVariant).toBeDefined();
      expect(phoneVariant.segments.map((s) => s.name ?? s.text)).toEqual([
        "book ",
        "customer",
        " ",
        "contact number",
        " with ",
        "provider",
        " for ",
        "date & time",
      ]);
      const contactSlot = phoneVariant.segments.find((s) => s.name === "contact number");
      expect(contactSlot).toMatchObject({ type: "slot", freeform: true, options: [] });
    });

    it("keeps a no-phone book variant (phone stays optional)", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      const noPhoneVariant = result.current.cmd.commandTemplates.find(
        (t) =>
          t.segments[0].text === "book " &&
          t.segments.every((s) => s.name !== "contact number"),
      );

      expect(noPhoneVariant).toBeDefined();
    });
  });

  describe("cancel_booking / reschedule_booking / check_in_booking templates", () => {
    const TENTATIVE = makeCustomerWithBookings("Carl Booking", "Tentative", {
      queue_id: "Q-001",
      schedule: "Jul 15, 2026 10:00 AM - 11:00 AM",
    });

    it("cancel booking template appears for a tentative booking and has the right structure", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([TENTATIVE]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "cancel booking ");
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(2);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "booking" });
      expect(template.segments[1].options).toEqual(["Carl Booking #Q-001 (Jul 15, 2026 10:00 AM - 11:00 AM)"]);
    });

    it("reschedule booking template has the right structure", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([TENTATIVE]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "reschedule booking ");
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(4);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "booking" });
      expect(template.segments[2]).toMatchObject({ type: "literal", text: " to " });
      expect(template.segments[3]).toMatchObject({ type: "slot", name: "new date & time", freeform: true, options: [] });
    });

    it("check in booking template has the right structure", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([TENTATIVE]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "check in booking ");
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(2);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "booking" });
    });

    it("all three are absent when there are no tentative bookings", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([makeCustomerWithBookings("Alice", "Upcoming")]));
      });

      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "cancel booking ")).toBeUndefined();
      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "reschedule booking ")).toBeUndefined();
      expect(result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "check in booking ")).toBeUndefined();
    });

    it("booking slot excludes non-tentative bookings for the same customer", () => {
      const multi = {
        id: "Carl",
        name: "Carl Booking",
        bookings: [
          { queue_status: "Tentative", queue_id: "Q-001", schedule: "Jul 15, 2026 10:00 AM - 11:00 AM" },
          { queue_status: "Cancelled", queue_id: "Q-002", schedule: "Jul 10, 2026 9:00 AM - 10:00 AM" },
        ],
      };
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setCustomers(new List([multi]));
      });

      const template = result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "cancel booking ");
      const bookingSlot = template.segments.find((s) => s.name === "booking");
      expect(bookingSlot.options).toEqual(["Carl Booking #Q-001 (Jul 15, 2026 10:00 AM - 11:00 AM)"]);
    });
  });

  describe("show booked customers / show bookings for <customer> / show bookings with <provider> templates", () => {
    it("show booked customers is always present regardless of context", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });

      const template = result.current.commandTemplates.find(
        (t) => t.segments.length === 1 && t.segments[0].text === "show booked customers",
      );
      expect(template).toBeDefined();
    });

    it("show bookings for <customer> has a freeform customer name slot with no autocomplete options", () => {
      const { result } = renderHook(() => useCommandTemplates(), { wrapper: CareAppProvider });

      const template = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "show bookings for ",
      );
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(2);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "customer", freeform: true, options: [] });
    });

    it("show bookings for <customer> is always present regardless of context", () => {
      const { result } = renderHook(() => useCommandTemplates(), { wrapper: CareAppProvider });

      expect(
        result.current.commandTemplates.find((t) => t.segments[0].text === "show bookings for "),
      ).toBeDefined();
    });

    it("show bookings with <provider> appears when there are providers, with a provider slot", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      act(() => {
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER, UNAVAILABLE_PROVIDER]));
      });

      const template = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "show bookings with ",
      );
      expect(template).toBeDefined();
      expect(template.segments).toHaveLength(2);
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "provider" });
      // uses all_providers, not available_providers — unavailable providers can still be looked up
      expect(template.segments[1].options).toEqual(["Dr. Smith #P-001", "Dr. Jones #P-002"]);
    });

    it("show bookings with <provider> is absent when there are no providers", () => {
      const { result } = renderHook(() => useCommandTemplates(), { wrapper: CareAppProvider });

      expect(
        result.current.commandTemplates.find((t) => t.segments[0].text === "show bookings with "),
      ).toBeUndefined();
    });

    it("show bookings templates are available without a checked-in cashier", () => {
      const { result } = renderHook(() => useCombined(), { wrapper: CareAppProvider });

      // no simulateCheckedInCashier
      act(() => {
        result.current.ctx.setCustomers(new List([{ id: "C-001", name: "Carl Booking" }]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
      });

      expect(
        result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "show bookings for "),
      ).toBeDefined();
      expect(
        result.current.cmd.commandTemplates.find((t) => t.segments[0].text === "show bookings with "),
      ).toBeDefined();
    });
  });

  describe("DATE_TIME_TEMPLATES export", () => {
    it("describes the book_appointment and reschedule_booking date/time slots", () => {
      const { DATE_TIME_TEMPLATES } = require("../useCommandTemplates");
      expect(DATE_TIME_TEMPLATES).toHaveLength(2);
      expect("book with alice for ".match(DATE_TIME_TEMPLATES[0].prefixPattern)).toBeNull();
      expect("book Carl #C1 with Alice #P1 for ".match(DATE_TIME_TEMPLATES[0].prefixPattern)[0]).toBe(
        "book Carl #C1 with Alice #P1 for ",
      );
      expect("reschedule booking Carl #Q1 to ".match(DATE_TIME_TEMPLATES[1].prefixPattern)[0]).toBe(
        "reschedule booking Carl #Q1 to ",
      );
    });
  });
});
