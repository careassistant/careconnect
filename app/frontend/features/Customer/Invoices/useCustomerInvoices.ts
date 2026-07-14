import { useInfiniteQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";
import type { MoneyValue } from "@/features/Provider/Earnings/useProviderEarnings";

export type CustomerInvoice = {
  id: string;
  receipt_number: string;
  status: string;
  total: MoneyValue;
  created_at: string;
};

export function useCustomerInvoices(id: string) {
  return useInfiniteQuery<CustomerInvoice[]>({
    queryKey: ["customers", id, "invoices"],
    queryFn: ({ pageParam }) => {
      const params = new URLSearchParams({ per_page: "10" });
      if (pageParam) params.set("before", pageParam as string);
      return apiFetch(`/api/customers/${id}/invoices?${params}`);
    },
    initialPageParam: undefined as string | undefined,
    getNextPageParam: (lastPage) =>
      lastPage.length > 0
        ? lastPage[lastPage.length - 1].created_at
        : undefined,
    enabled: Boolean(id),
  });
}
