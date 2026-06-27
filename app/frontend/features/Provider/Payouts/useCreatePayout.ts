import { useMutation, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CreatePayoutInput = { amount_cents: number; method: string };

export function useCreatePayout(id: number | string) {
  const queryClient = useQueryClient();

  return useMutation({
    mutationFn: ({ amount_cents, method }: CreatePayoutInput) =>
      apiFetch(`/api/providers/${id}/payouts`, {
        method: "POST",
        body: JSON.stringify({ amount_cents, payment: { method } }),
      }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["provider", id, "payouts"] });
      queryClient.invalidateQueries({ queryKey: ["provider", id, "earnings"] });
    },
  });
}
