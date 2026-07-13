import { renderHook } from "@testing-library/react";
import { useAvailableSlots } from "../useAvailableSlots";

jest.mock("@tanstack/react-query", () => ({
  ...jest.requireActual("@tanstack/react-query"),
  useQuery: jest.fn(),
}));

jest.mock("@/lib/apiFetch", () => ({
  apiFetch: jest.fn().mockResolvedValue({ slots: [] }),
}));

const { useQuery } = require("@tanstack/react-query");
const { apiFetch } = require("@/lib/apiFetch");

describe("useAvailableSlots", () => {
  let capturedArgs;

  beforeEach(() => {
    jest.clearAllMocks();
    useQuery.mockImplementation((args) => {
      capturedArgs = args;
      return { data: undefined, isLoading: true };
    });
  });

  it("fetches the provider's available slots for the given date", async () => {
    renderHook(() => useAvailableSlots("PABC1", "2026-07-15"));
    await capturedArgs.queryFn();

    expect(apiFetch).toHaveBeenCalledWith("/api/providers/PABC1/available_slots?date=2026-07-15");
  });

  it("keys the query on provider code and date", () => {
    renderHook(() => useAvailableSlots("PABC1", "2026-07-15"));
    expect(capturedArgs.queryKey).toEqual(["provider", "PABC1", "available-slots", "2026-07-15"]);
  });

  it("is disabled when providerCode is missing", () => {
    renderHook(() => useAvailableSlots(null, "2026-07-15"));
    expect(capturedArgs.enabled).toBe(false);
  });

  it("is disabled when date is missing", () => {
    renderHook(() => useAvailableSlots("PABC1", null));
    expect(capturedArgs.enabled).toBe(false);
  });

  it("is enabled when both providerCode and date are present", () => {
    renderHook(() => useAvailableSlots("PABC1", "2026-07-15"));
    expect(capturedArgs.enabled).toBe(true);
  });
});
