import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type MoneyValue = { cents: number; currency_iso: string };

export type ProviderEarnings = {
  sessions: { count: number; avg_duration_seconds: number | null };
  orders: { count: number; total: MoneyValue; avg: MoneyValue };
  invoices: { count: number; total: MoneyValue; avg: MoneyValue };
  commissions: { count: number; total: MoneyValue; avg: MoneyValue };
  daily: Array<{
    date: string;
    sessions: number;
    orders: number;
    commission_cents: number;
  }>;
};

export type EarningsPeriod = "today" | "week" | "month";

export function useProviderEarnings(id: number | string, period: EarningsPeriod) {
  return useQuery<ProviderEarnings>({
    queryKey: ["provider", id, "earnings", period],
    queryFn: () => apiFetch(`/api/providers/${id}/earnings?period=${period}`),
    enabled: Boolean(id),
  });
}
