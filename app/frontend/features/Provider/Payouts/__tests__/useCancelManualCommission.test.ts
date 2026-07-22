import { renderHook } from "@testing-library/react";
import { useCancelManualCommission } from "@/features/Provider/Payouts/useCancelManualCommission";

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

describe("useCancelManualCommission", () => {
  let mutationFn: (input: { commission_id: string }) => Promise<unknown>;

  beforeEach(() => {
    jest.clearAllMocks();
    useMutation.mockImplementation(({ mutationFn: fn }: any) => {
      mutationFn = fn;
      return { mutate: jest.fn(), isPending: false };
    });
  });

  it("DELETEs the commission for the provider", async () => {
    renderHook(() => useCancelManualCommission("P9N1Q"));
    await mutationFn({ commission_id: "42" });

    expect(apiFetch).toHaveBeenCalledWith(
      "/api/providers/P9N1Q/commissions/42",
      {
        method: "DELETE",
      },
    );
  });

  it("invalidates the payouts query on success", () => {
    const invalidateQueries = jest.fn();
    const { useQueryClient } = require("@tanstack/react-query");
    useQueryClient.mockReturnValue({ invalidateQueries });

    let onSuccess: () => void;
    useMutation.mockImplementation(({ onSuccess: fn }: any) => {
      onSuccess = fn!;
      return { mutate: jest.fn(), isPending: false };
    });

    renderHook(() => useCancelManualCommission("P9N1Q"));
    onSuccess!();

    expect(invalidateQueries).toHaveBeenCalledWith({
      queryKey: ["provider", "P9N1Q", "payouts"],
    });
  });
});
