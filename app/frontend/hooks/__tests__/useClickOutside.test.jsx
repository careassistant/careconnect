import { renderHook, act } from "@testing-library/react";
import { useRef } from "react";
import { fireEvent } from "@testing-library/react";
import { useClickOutside } from "../useClickOutside";

// Helper: renders the hook with a real DOM element attached to the ref so the
// contains() check in the hook behaves as it would in a real component.
function setup({ enabled = true } = {}) {
  const handler = jest.fn();

  // Create a real DOM node and attach it to the document so contains() works.
  const element = document.createElement("div");
  document.body.appendChild(element);

  const { rerender, unmount } = renderHook(
    ({ enabled: e, handler: h }) => {
      const ref = useRef(element);
      useClickOutside(ref, h, { enabled: e });
      return ref;
    },
    { initialProps: { enabled, handler } },
  );

  function clickInside() {
    fireEvent.mouseDown(element);
  }

  function clickOutside() {
    fireEvent.mouseDown(document.body);
  }

  function cleanup() {
    unmount();
    document.body.removeChild(element);
  }

  return { handler, rerender, unmount, cleanup, clickInside, clickOutside };
}

describe("useClickOutside", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe("when enabled (default)", () => {
    it("does not call handler when clicking inside the ref element", () => {
      const { handler, clickInside, cleanup } = setup();
      clickInside();
      expect(handler).not.toHaveBeenCalled();
      cleanup();
    });

    it("calls handler when clicking outside the ref element", () => {
      const { handler, clickOutside, cleanup } = setup();
      clickOutside();
      expect(handler).toHaveBeenCalledTimes(1);
      cleanup();
    });

    it("passes the mousedown event to the handler", () => {
      const { handler, clickOutside, cleanup } = setup();
      clickOutside();
      expect(handler).toHaveBeenCalledWith(expect.any(MouseEvent));
      cleanup();
    });
  });

  describe("when disabled", () => {
    it("does not attach a listener and never calls handler on outside click", () => {
      const { handler, clickOutside, cleanup } = setup({ enabled: false });
      clickOutside();
      expect(handler).not.toHaveBeenCalled();
      cleanup();
    });
  });

  describe("toggling enabled", () => {
    it("calls handler on outside click after being re-enabled", () => {
      const handler = jest.fn();
      const element = document.createElement("div");
      document.body.appendChild(element);

      const { rerender, unmount } = renderHook(
        ({ enabled }) => {
          const ref = useRef(element);
          useClickOutside(ref, handler, { enabled });
        },
        { initialProps: { enabled: false } },
      );

      fireEvent.mouseDown(document.body);
      expect(handler).not.toHaveBeenCalled();

      act(() => {
        rerender({ enabled: true });
      });

      fireEvent.mouseDown(document.body);
      expect(handler).toHaveBeenCalledTimes(1);

      unmount();
      document.body.removeChild(element);
    });

    it("detaches listener when enabled switches from true to false", () => {
      const handler = jest.fn();
      const element = document.createElement("div");
      document.body.appendChild(element);

      const { rerender, unmount } = renderHook(
        ({ enabled }) => {
          const ref = useRef(element);
          useClickOutside(ref, handler, { enabled });
        },
        { initialProps: { enabled: true } },
      );

      act(() => {
        rerender({ enabled: false });
      });

      fireEvent.mouseDown(document.body);
      expect(handler).not.toHaveBeenCalled();

      unmount();
      document.body.removeChild(element);
    });
  });

  describe("handler ref pattern (stable closure)", () => {
    it("calls the latest handler when handler function is replaced between renders", () => {
      const element = document.createElement("div");
      document.body.appendChild(element);

      const firstHandler = jest.fn();
      const secondHandler = jest.fn();

      const { rerender, unmount } = renderHook(
        ({ handler }) => {
          const ref = useRef(element);
          useClickOutside(ref, handler, { enabled: true });
        },
        { initialProps: { handler: firstHandler } },
      );

      // Replace the handler — listener should not be re-attached, but the new
      // handler reference should be called via the ref pattern.
      act(() => {
        rerender({ handler: secondHandler });
      });

      fireEvent.mouseDown(document.body);

      expect(secondHandler).toHaveBeenCalledTimes(1);
      expect(firstHandler).not.toHaveBeenCalled();

      unmount();
      document.body.removeChild(element);
    });
  });

  describe("cleanup on unmount", () => {
    it("stops calling handler after the hook is unmounted", () => {
      const { handler, unmount, clickOutside } = setup();

      unmount();
      clickOutside();
      expect(handler).not.toHaveBeenCalled();

      // Remove element manually since cleanup() would call unmount again.
      const element = document.querySelector("div");
      if (element && document.body.contains(element)) {
        document.body.removeChild(element);
      }
    });
  });
});
