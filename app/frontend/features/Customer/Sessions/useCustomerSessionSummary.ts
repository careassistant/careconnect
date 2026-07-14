import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type SessionWeek = { week_start: string; count: number };
export type CustomerSessionSummary = { weeks: SessionWeek[] };

export function useCustomerSessionSummary(id: string) {
  return useQuery<CustomerSessionSummary>({
    queryKey: ["customers", id, "session_summary"],
    queryFn: () => apiFetch(`/api/customers/${id}/session_summary`),
    enabled: Boolean(id),
  });
}
