import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export function useAvailableSlots(providerCode, date) {
  return useQuery({
    queryKey: ["provider", providerCode, "available-slots", date],
    queryFn: () =>
      apiFetch(`/api/providers/${providerCode}/available_slots?date=${date}`),
    enabled: Boolean(providerCode && date),
  });
}
