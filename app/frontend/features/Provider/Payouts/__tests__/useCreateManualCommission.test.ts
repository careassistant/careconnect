import { renderHook } from "@testing-library/react";
import { useCreateManualCommission } from "@/features/Provider/Payouts/useCreateManualCommission";

jest.mock("@tanstack/react-query", () => ({
  ...jest.requireActual("@tanstack/react-query"),
  useMutation: jest.fn(),
  useQueryClient: jest.fn(() => ({ invalidateQueries: jest.fn() })),
}));

jest.mock("@/lib/apiFetch", () => ({
  apiFetch: jest.fn().mockResolvedValue({}),
}));

const { useMutation } = require("@tanstack/react-query");
const { apiFetch } = require("@/lib/apiFetch");

describe("useCreateManualCommission", () => {
  let mutationFn: (input: {
    amount_cents: number;
    earned_on: string;
    note: string;
  }) => Promise<unknown>;

  beforeEach(() => {
    jest.clearAllMocks();
    useMutation.mockImplementation(({ mutationFn: fn }: any) => {
      mutationFn = fn;
      return { mutate: jest.fn(), isPending: false };
    });
  });

  it("POSTs amount, earned_on and note to the provider commissions endpoint", async () => {
    renderHook(() => useCreateManualCommission("P9N1Q"));
    await mutationFn({
      amount_cents: 1840000,
      earned_on: "2026-05-31",
      note: "May ledger",
    });

    expect(apiFetch).toHaveBeenCalledWith("/api/providers/P9N1Q/commissions", {
      method: "POST",
      body: JSON.stringify({
        amount_cents: 1840000,
        earned_on: "2026-05-31",
        note: "May ledger",
      }),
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

    renderHook(() => useCreateManualCommission("P9N1Q"));
    onSuccess!();

    expect(invalidateQueries).toHaveBeenCalledWith({
      queryKey: ["provider", "P9N1Q", "payouts"],
    });
    expect(invalidateQueries).toHaveBeenCalledWith({
      queryKey: ["provider", "P9N1Q", "earnings"],
    });
  });
});
