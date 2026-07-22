import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";
import type { MoneyValue } from "@/features/Provider/Earnings/useProviderEarnings";

export type { MoneyValue };

export type PayoutSummary = {
  total_earned: MoneyValue;
  paid_out: MoneyValue;
  outstanding: MoneyValue;
  commissions_count: number;
  payouts_count: number;
  unpaid_count: number;
  oldest_unpaid_date: string | null;
};

export type UnpaidCommission = {
  code: string;
  date: string;
  remaining: MoneyValue;
  manual: boolean;
  note: string | null;
};

export type PayoutRow = {
  receipt: string;
  hashid: string;
  date: string;
  amount: MoneyValue;
  settled_count: number;
  status: string;
};

export type ProviderPayouts = {
  summary: PayoutSummary;
  unpaid_commissions: UnpaidCommission[];
  payouts: PayoutRow[];
};

export function useProviderPayouts(id: number | string) {
  return useQuery<ProviderPayouts>({
    queryKey: ["provider", id, "payouts"],
    queryFn: () => apiFetch(`/api/providers/${id}/payouts`),
    enabled: Boolean(id),
  });
}
