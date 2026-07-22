import { useMutation, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CreateManualCommissionInput = {
  amount_cents: number;
  earned_on: string;
  note: string;
};

export function useCreateManualCommission(id: number | string) {
  const queryClient = useQueryClient();

  return useMutation({
    mutationFn: ({
      amount_cents,
      earned_on,
      note,
    }: CreateManualCommissionInput) =>
      apiFetch(`/api/providers/${id}/commissions`, {
        method: "POST",
        body: JSON.stringify({ amount_cents, earned_on, note }),
      }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["provider", id, "payouts"] });
      queryClient.invalidateQueries({ queryKey: ["provider", id, "earnings"] });
    },
  });
}
