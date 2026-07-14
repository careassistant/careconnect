import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CustomerSummary = {
  id: string;
  code: string;
  name: string;
  email: string | null;
  msisdn: string | null;
  identified: boolean;
};

export type CustomerProfile = CustomerSummary & {
  full_address: string | null;
  age: number | null;
  birth_date: string | null;
};

export type CustomerScope = "identified" | "anonymous" | "all";

export function useCustomerList(scope: CustomerScope, q?: string) {
  return useQuery<CustomerSummary[]>({
    queryKey: ["customers", "list", scope, q],
    queryFn: () => {
      const params = new URLSearchParams({ scope });
      if (q) params.set("q", q);
      return apiFetch(`/api/customers?${params}`);
    },
  });
}

export function useCustomerProfile(id: string) {
  return useQuery<CustomerProfile>({
    queryKey: ["customers", id],
    queryFn: () => apiFetch(`/api/customers/${id}`),
    enabled: Boolean(id),
  });
}

export function useCreateCustomer() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/customers", {
        method: "POST",
        body: JSON.stringify(data),
      }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["customers"] }),
  });
}

export function useUpdateCustomer(id: string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/customers/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["customers"] }),
  });
}
