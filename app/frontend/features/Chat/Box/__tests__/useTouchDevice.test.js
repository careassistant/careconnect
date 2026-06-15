import { act, renderHook } from "@testing-library/react";
import { useTouchDevice } from "../useTouchDevice";

function makeMockMQ(matches) {
  const listeners = [];
  return {
    matches,
    addEventListener: jest.fn((_, cb) => listeners.push(cb)),
    removeEventListener: jest.fn((_, cb) => {
      const i = listeners.indexOf(cb);
      if (i >= 0) listeners.splice(i, 1);
    }),
    _fire: (newMatches) => listeners.forEach((cb) => cb({ matches: newMatches })),
  };
}

describe("useTouchDevice", () => {
  let mockMQ;
  const originalMatchMedia = window.matchMedia;

  beforeEach(() => {
    mockMQ = makeMockMQ(false);
    window.matchMedia = jest.fn(() => mockMQ);
  });

  afterEach(() => {
    window.matchMedia = originalMatchMedia;
  });

  it("returns false when pointer: coarse does not match", () => {
    const { result } = renderHook(() => useTouchDevice());
    expect(result.current).toBe(false);
  });

  it("returns true when pointer: coarse matches", () => {
    mockMQ = makeMockMQ(true);
    window.matchMedia = jest.fn(() => mockMQ);
    const { result } = renderHook(() => useTouchDevice());
    expect(result.current).toBe(true);
  });

  it("passes '(pointer: coarse)' to matchMedia", () => {
    renderHook(() => useTouchDevice());
    expect(window.matchMedia).toHaveBeenCalledWith("(pointer: coarse)");
  });

  it("updates to true when media query fires a coarse change", () => {
    const { result } = renderHook(() => useTouchDevice());
    expect(result.current).toBe(false);
    act(() => mockMQ._fire(true));
    expect(result.current).toBe(true);
  });

  it("updates to false when media query fires a non-coarse change", () => {
    mockMQ = makeMockMQ(true);
    window.matchMedia = jest.fn(() => mockMQ);
    const { result } = renderHook(() => useTouchDevice());
    expect(result.current).toBe(true);
    act(() => mockMQ._fire(false));
    expect(result.current).toBe(false);
  });

  it("removes the event listener on unmount", () => {
    const { unmount } = renderHook(() => useTouchDevice());
    unmount();
    expect(mockMQ.removeEventListener).toHaveBeenCalled();
  });
});
