import { renderHook, act } from "@testing-library/react";
import { List } from "immutable";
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

    it("always includes the queue new customer template", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const queueTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "queue new customer ",
      );
      expect(queueTemplate).toBeDefined();
    });

    it("always includes the queue customer template", () => {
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
  });

  describe("unassigned start template (customers without pro_code)", () => {
    it("appears for customers whose bookings have no pro_code", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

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

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setServices(
          new List([{ name: "haircut" }, { name: "massage" }]),
        );
      });

      const startTemplate = findUnassignedStartTemplate(
        result.current.cmd.commandTemplates,
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual(["haircut", "massage"]);
    });

    it("service slot starts empty when services context is an empty List", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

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

      act(() => {
        result.current.ctx.setCustomers(new List([ASSIGNED]));
        result.current.ctx.setProviders(new List([AVAILABLE_PROVIDER]));
        result.current.ctx.setServices(new List([{ name: "haircut" }]));
      });

      const template = findAssignedStartTemplate(
        result.current.cmd.commandTemplates,
        "John Smith #Q-001",
      );
      expect(template.segments[1]).toMatchObject({ type: "slot", name: "service" });
      expect(template.segments[1].options).toEqual(["haircut"]);
    });

    it("returns no assigned templates when there are no available providers", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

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

    it("provider slot uses available providers", () => {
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
          t.segments[0].text === "queue new customer " &&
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
      expect(result.current.commandTemplates).toBe(first);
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
          },
        ]),
      );
    }

    it("add product template qty slot has freeform: true", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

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
});
