import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";
import type { MoneyValue } from "./useProviderPayouts";

export type SettledCommission = {
  commission_code: string;
  date: string;
  earned: MoneyValue;
  allocated: MoneyValue;
  coverage: "full" | "partial";
};

export type PayoutDetail = {
  receipt: string;
  hashid: string;
  date: string;
  amount: MoneyValue;
  method: string | null;
  status: string;
  provider: { code: string; name: string };
  settled: SettledCommission[];
};

export function usePayoutDetail(id: number | string, receipt: string) {
  return useQuery<PayoutDetail>({
    queryKey: ["provider", id, "payout", receipt],
    queryFn: () => apiFetch(`/api/providers/${id}/payouts/${receipt}`),
    enabled: Boolean(id) && Boolean(receipt),
  });
}
