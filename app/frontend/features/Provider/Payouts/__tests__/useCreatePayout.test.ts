import { renderHook } from "@testing-library/react";
import { useCreatePayout } from "@/features/Provider/Payouts/useCreatePayout";

jest.mock("@tanstack/react-query", () => ({
  ...jest.requireActual("@tanstack/react-query"),
  useMutation: jest.fn(),
  useQueryClient: jest.fn(() => ({ invalidateQueries: jest.fn() })),
}));

jest.mock("@/lib/apiFetch", () => ({ apiFetch: jest.fn().mockResolvedValue({}) }));

const { useMutation } = require("@tanstack/react-query");
const { apiFetch } = require("@/lib/apiFetch");

describe("useCreatePayout", () => {
  let mutationFn: (input: { amount_cents: number; method: string }) => Promise<unknown>;

  beforeEach(() => {
    jest.clearAllMocks();
    useMutation.mockImplementation(({ mutationFn: fn }: any) => {
      mutationFn = fn;
      return { mutate: jest.fn(), isPending: false };
    });
  });

  it("POSTs amount and payment method to the provider payouts endpoint", async () => {
    renderHook(() => useCreatePayout(7));
    await mutationFn({ amount_cents: 70000, method: "cash" });

    expect(apiFetch).toHaveBeenCalledWith("/api/providers/7/payouts", {
      method: "POST",
      body: JSON.stringify({ amount_cents: 70000, payment: { method: "cash" } }),
    });
  });

  it("invalidates payouts and earnings queries on success", () => {
    const invalidateQueries = jest.fn();
    const { useQueryClient } = require("@tanstack/react-query");
    useQueryClient.mockReturnValue({ invalidateQueries });

    let onSuccess: () => void;
    useMutation.mockImplementation(({ onSuccess: fn }: any) => {
      onSuccess = fn!;
      return { mutate: jest.fn(), isPending: false };
    });

    renderHook(() => useCreatePayout(7));
    onSuccess!();

    expect(invalidateQueries).toHaveBeenCalledWith({ queryKey: ["provider", 7, "payouts"] });
    expect(invalidateQueries).toHaveBeenCalledWith({ queryKey: ["provider", 7, "earnings"] });
  });
});
