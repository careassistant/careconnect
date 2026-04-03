import { renderHook, act } from "@testing-library/react";
import { List } from "immutable";
import { useCommandTemplates } from "../useCommandTemplates";

const DEFAULT_CUSTOMERS = [
  "John Smith",
  "Jane Doe",
  "Maria Garcia",
  "David Kim",
  "Sarah Johnson",
  "Emily Chen",
  "Michael Brown",
  "Lisa Wang",
];

describe("useCommandTemplates", () => {
  describe("initial state", () => {
    it("initializes services as an empty Immutable List", () => {
      const { result } = renderHook(() => useCommandTemplates());
      expect(List.isList(result.current.services)).toBe(true);
      expect(result.current.services.size).toBe(0);
    });

    it("initializes customers with the default customer list", () => {
      const { result } = renderHook(() => useCommandTemplates());
      expect(result.current.customers).toEqual(DEFAULT_CUSTOMERS);
    });

    it("exposes setServices and setCustomers", () => {
      const { result } = renderHook(() => useCommandTemplates());
      expect(typeof result.current.setServices).toBe("function");
      expect(typeof result.current.setCustomers).toBe("function");
    });
  });

  describe("commandTemplates shape", () => {
    it("includes the start template when customers exist", () => {
      const { result } = renderHook(() => useCommandTemplates());
      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].type === "literal" && t.segments[0].text === "start ",
      );
      expect(startTemplate).toBeDefined();
    });

    it("always includes the queue new customer template", () => {
      const { result } = renderHook(() => useCommandTemplates());
      const queueTemplate = result.current.commandTemplates.find(
        (t) =>
          t.segments[0].type === "literal" &&
          t.segments[0].text === "queue new customer ",
      );
      expect(queueTemplate).toBeDefined();
    });

    it("start template service slot starts with no options when services is empty", () => {
      const { result } = renderHook(() => useCommandTemplates());
      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "start ",
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual([]);
    });

    it("start template has four segments: literal, service slot, literal, customer slot", () => {
      const { result } = renderHook(() => useCommandTemplates());
      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "start ",
      );
      expect(startTemplate.segments).toHaveLength(4);
      expect(startTemplate.segments[0]).toMatchObject({ type: "literal", text: "start " });
      expect(startTemplate.segments[1]).toMatchObject({ type: "slot", name: "service" });
      expect(startTemplate.segments[2]).toMatchObject({ type: "literal", text: " session " });
      expect(startTemplate.segments[3]).toMatchObject({ type: "slot", name: "customer" });
    });
  });

  describe("setServices", () => {
    it("updates service slot options when called with an Immutable List", () => {
      const { result } = renderHook(() => useCommandTemplates());

      act(() => {
        result.current.setServices(
          new List([{ name: "haircut" }, { name: "hair color" }, { name: "massage" }]),
        );
      });

      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "start ",
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual(["haircut", "hair color", "massage"]);
    });

    it("reflects updated services in state", () => {
      const { result } = renderHook(() => useCommandTemplates());
      const newServices = new List([{ name: "manicure" }, { name: "pedicure" }]);

      act(() => {
        result.current.setServices(newServices);
      });

      expect(result.current.services).toEqual(newServices);
    });

    it("clears service slot options when replaced with empty list", () => {
      const { result } = renderHook(() => useCommandTemplates());

      act(() => { result.current.setServices(new List([{ name: "haircut" }])); });
      act(() => { result.current.setServices(new List([])); });

      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "start ",
      );
      const serviceSlot = startTemplate.segments.find(
        (s) => s.type === "slot" && s.name === "service",
      );
      expect(serviceSlot.options).toEqual([]);
    });
  });

  describe("setCustomers", () => {
    it("excludes the start template when customers is set to empty", () => {
      const { result } = renderHook(() => useCommandTemplates());

      act(() => { result.current.setCustomers([]); });

      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "start ",
      );
      expect(startTemplate).toBeUndefined();
    });

    it("still includes the queue template when customers is empty", () => {
      const { result } = renderHook(() => useCommandTemplates());

      act(() => { result.current.setCustomers([]); });

      const queueTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "queue new customer ",
      );
      expect(queueTemplate).toBeDefined();
    });

    it("restores the start template when customers is set back to non-empty", () => {
      const { result } = renderHook(() => useCommandTemplates());

      act(() => { result.current.setCustomers([]); });
      act(() => { result.current.setCustomers(["Alice"]); });

      const startTemplate = result.current.commandTemplates.find(
        (t) => t.segments[0].text === "start ",
      );
      expect(startTemplate).toBeDefined();
    });
  });

  describe("memoization", () => {
    it("returns the same commandTemplates reference when state has not changed", () => {
      const { result, rerender } = renderHook(() => useCommandTemplates());
      const first = result.current.commandTemplates;
      rerender();
      expect(result.current.commandTemplates).toBe(first);
    });

    it("returns a new commandTemplates reference after setServices is called", () => {
      const { result } = renderHook(() => useCommandTemplates());
      const first = result.current.commandTemplates;

      act(() => {
        result.current.setServices(new List([{ name: "haircut" }]));
      });

      expect(result.current.commandTemplates).not.toBe(first);
    });
  });
});
