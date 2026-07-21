import { useMutation, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CancelManualCommissionInput = { commission_id: string };

export function useCancelManualCommission(id: number | string) {
  const queryClient = useQueryClient();

  return useMutation({
    mutationFn: ({ commission_id }: CancelManualCommissionInput) =>
      apiFetch(`/api/providers/${id}/commissions/${commission_id}`, {
        method: "DELETE",
      }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ["provider", id, "payouts"] });
    },
  });
}
