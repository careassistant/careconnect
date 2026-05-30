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

function makeCustomerWithBookings(name, queueStatus) {
  return {
    id: name,
    name,
    bookings: [{ queue_status: queueStatus, queue_id: `Q-${name}` }],
  };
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
      const startTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" && t.segments[0].text === "start a ",
      );
      expect(startTemplate).toBeUndefined();
    });

    it("always includes the queue a new customer template", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const queueTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "queue a new customer ",
      );
      expect(queueTemplate).toBeDefined();
    });

    it("always includes the enqueue a new customer template", () => {
      const { result } = renderHook(() => useCommandTemplates(), {
        wrapper: CareAppProvider,
      });
      const enqueueTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "enqueue a new customer ",
      );
      expect(enqueueTemplate).toBeDefined();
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

  describe("when services are set in context", () => {
    it("service slot in start template reflects services from context", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
        result.current.ctx.setServices(
          new List([{ name: "haircut" }, { name: "massage" }]),
        );
      });

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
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
      });

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual([]);
    });
  });

  describe("start template — conditional on waiting customers", () => {
    it("appears when there is at least one waiting customer", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
      });

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
      );
      expect(startTemplate).toBeDefined();
    });

    it("is absent when all customers have non-Upcoming bookings", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "In session")]),
        );
      });

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
      );
      expect(startTemplate).toBeUndefined();
    });

    it("has six segments: literal, service, literal, customer, literal, provider", () => {
      const { result } = renderHook(() => useCombined(), {
        wrapper: CareAppProvider,
      });

      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
      });

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
      );
      expect(startTemplate.segments).toHaveLength(6);
      expect(startTemplate.segments[0]).toMatchObject({
        type: "literal",
        text: "start a ",
      });
      expect(startTemplate.segments[1]).toMatchObject({
        type: "slot",
        name: "service",
      });
      expect(startTemplate.segments[2]).toMatchObject({
        type: "literal",
        text: " session with ",
      });
      expect(startTemplate.segments[3]).toMatchObject({
        type: "slot",
        name: "customer",
      });
      expect(startTemplate.segments[4]).toMatchObject({
        type: "literal",
        text: " for ",
      });
      expect(startTemplate.segments[5]).toMatchObject({
        type: "slot",
        name: "provider",
      });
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
      });

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
      );
      const customerSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "customer",
      );
      expect(customerSlot.options).toEqual(["Alice #Q-Alice", "Bob #Q-Bob"]);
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
    it("provider slot in start template reflects providers from context", () => {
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

      const startTemplate = result.current.cmd.commandTemplates.find(
        (t) => t.segments[0].text === "start a ",
      );
      const providerSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "provider",
      );
      expect(providerSlot.options).toEqual([
        "Dr. Smith #P-001",
        "Dr. Jones #P-002",
      ]);
    });

    it("enqueue template provider slot reflects providers from context", () => {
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
          t.segments[0].text === "enqueue a new customer " &&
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

      // Seed a waiting customer first so the start template exists
      act(() => {
        result.current.ctx.setCustomers(
          new List([makeCustomerWithBookings("Alice", "Upcoming")]),
        );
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
