import { act, renderHook } from "@testing-library/react";
import { useHoldGesture } from "../useHoldGesture";

function fireRAF() {
  const callbacks = window.__rafQueue || [];
  window.__rafQueue = [];
  callbacks.forEach((cb) => cb(performance.now()));
}

describe("useHoldGesture", () => {
  beforeEach(() => {
    jest.useFakeTimers();
    jest.setSystemTime(new Date("2026-04-20T10:00:00Z"));
    window.__rafQueue = [];
    window.requestAnimationFrame = jest.fn((cb) => {
      window.__rafQueue.push(cb);
      return window.__rafQueue.length;
    });
    window.cancelAnimationFrame = jest.fn();
  });

  afterEach(() => {
    jest.useRealTimers();
    delete window.__rafQueue;
  });

  it("starts with progress 0 and action 'idle'", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );
    expect(result.current.progress).toBe(0);
    expect(result.current.action).toBe("idle");
  });

  it("advances progress on RAF while held", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(650); // 150ms startDelay + 500ms elapsed → p ≈ 0.5
      fireRAF();
    });

    expect(result.current.progress).toBeGreaterThan(0.4);
    expect(result.current.progress).toBeLessThanOrEqual(0.6);
    expect(result.current.action).toBe("holding");
    expect(onComplete).not.toHaveBeenCalled();
  });

  it("fires onComplete once when duration elapses", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(1151); // 150ms startDelay + 1001ms duration
      fireRAF();
    });

    expect(onComplete).toHaveBeenCalledTimes(1);
    expect(result.current.progress).toBe(0);
    expect(result.current.action).toBe("idle");
  });

  it("cancels and resets progress on pointer up before completion", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(400);
      fireRAF();
    });
    act(() => {
      result.current.handlers.onPointerUp({ preventDefault: jest.fn() });
    });

    expect(onComplete).not.toHaveBeenCalled();
    expect(result.current.progress).toBe(0);
    expect(result.current.action).toBe("idle");
  });

  it("cancels on pointer leave", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(300);
      fireRAF();
    });
    act(() => {
      result.current.handlers.onPointerLeave({ preventDefault: jest.fn() });
    });

    expect(onComplete).not.toHaveBeenCalled();
    expect(result.current.progress).toBe(0);
  });

  it("cancels on pointer cancel", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(300);
      fireRAF();
    });
    act(() => {
      result.current.handlers.onPointerCancel({ preventDefault: jest.fn() });
    });

    expect(onComplete).not.toHaveBeenCalled();
    expect(result.current.progress).toBe(0);
  });

  it("exposes cancel() which stops the RAF loop and resets to idle mid-hold", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(400);
      fireRAF();
    });

    expect(result.current.action).toBe("holding");

    act(() => {
      result.current.cancel();
    });

    expect(result.current.progress).toBe(0);
    expect(result.current.action).toBe("idle");
    expect(onComplete).not.toHaveBeenCalled();
  });

  it("disabled=true is a no-op on pointer down", () => {
    const onComplete = jest.fn();
    const { result } = renderHook(() =>
      useHoldGesture({ duration: 1000, onComplete, disabled: true }),
    );

    act(() => {
      result.current.handlers.onPointerDown({ preventDefault: jest.fn() });
    });
    act(() => {
      jest.advanceTimersByTime(1200);
      fireRAF();
    });

    expect(onComplete).not.toHaveBeenCalled();
    expect(result.current.progress).toBe(0);
    expect(result.current.action).toBe("idle");
  });
});
