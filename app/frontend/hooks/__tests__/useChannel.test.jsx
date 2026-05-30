import { renderHook, act } from "@testing-library/react";
import { useChannel } from "../useChannel";
import { mockConsumer, mockSubscription } from "@rails/actioncable";

describe("useChannel", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  it("subscribes to the given channel on mount", () => {
    renderHook(() => useChannel("TestChannel"));
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
      { channel: "TestChannel" },
      expect.any(Object),
    );
  });

  it("passes extra params in the subscription identifier", () => {
    renderHook(() => useChannel("RoomChannel", { room_id: 7 }));
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledWith(
      { channel: "RoomChannel", room_id: 7 },
      expect.any(Object),
    );
  });

  it("unsubscribes on unmount", () => {
    const { unmount } = renderHook(() => useChannel("TestChannel"));
    unmount();
    expect(mockSubscription.unsubscribe).toHaveBeenCalled();
  });

  it("returns a ref whose .current holds the subscription", () => {
    const { result } = renderHook(() => useChannel("TestChannel"));
    expect(result.current.ref.current).toBe(mockSubscription);
  });

  it("calls received handler when data arrives", () => {
    const received = jest.fn();
    renderHook(() => useChannel("TestChannel", {}, { received }));

    const [, handlers] = mockConsumer.subscriptions.create.mock.calls[0];
    act(() => handlers.received({ foo: "bar" }));

    expect(received).toHaveBeenCalledWith({ foo: "bar" });
  });

  it("calls connected handler on connection", () => {
    const connected = jest.fn();
    renderHook(() => useChannel("TestChannel", {}, { connected }));

    const [, handlers] = mockConsumer.subscriptions.create.mock.calls[0];
    act(() => handlers.connected());

    expect(connected).toHaveBeenCalled();
  });

  it("calls disconnected handler on disconnection", () => {
    const disconnected = jest.fn();
    renderHook(() => useChannel("TestChannel", {}, { disconnected }));

    const [, handlers] = mockConsumer.subscriptions.create.mock.calls[0];
    act(() => handlers.disconnected());

    expect(disconnected).toHaveBeenCalled();
  });

  it("resubscribes when params change", () => {
    const { rerender } = renderHook(
      ({ roomId }) => useChannel("RoomChannel", { room_id: roomId }),
      { initialProps: { roomId: 1 } },
    );

    rerender({ roomId: 2 });

    expect(mockSubscription.unsubscribe).toHaveBeenCalledTimes(1);
    expect(mockConsumer.subscriptions.create).toHaveBeenCalledTimes(2);
    expect(mockConsumer.subscriptions.create).toHaveBeenLastCalledWith(
      { channel: "RoomChannel", room_id: 2 },
      expect.any(Object),
    );
  });

  it("does not resubscribe when only handlers change", () => {
    const { rerender } = renderHook(
      ({ onReceived }) =>
        useChannel("TestChannel", {}, { received: onReceived }),
      { initialProps: { onReceived: jest.fn() } },
    );

    rerender({ onReceived: jest.fn() });

    expect(mockConsumer.subscriptions.create).toHaveBeenCalledTimes(1);
  });

  it("always uses the latest handler without resubscribing", () => {
    const first = jest.fn();
    const second = jest.fn();

    const { rerender } = renderHook(
      ({ onReceived }) =>
        useChannel("TestChannel", {}, { received: onReceived }),
      { initialProps: { onReceived: first } },
    );

    rerender({ onReceived: second });

    const [, handlers] = mockConsumer.subscriptions.create.mock.calls[0];
    act(() => handlers.received({ x: 1 }));

    expect(second).toHaveBeenCalledWith({ x: 1 });
    expect(first).not.toHaveBeenCalled();
  });
});
