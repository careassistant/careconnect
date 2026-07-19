import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CatalogService = {
  id: number;
  code: string;
  name: string;
  description: string | null;
  price_cents: number;
  status: "available" | "unavailable";
  commission_rate: number;
  max_commission_rate: number;
  max_commission_amount_cents: number;
  created_at: string;
  updated_at: string;
};

export type CatalogProduct = {
  id: number;
  code: string;
  sku: string;
  name: string;
  description: string | null;
  price_cents: number;
  status: "available" | "out_of_stock";
  commission_rate: number;
  max_commission_rate: number;
  max_commission_amount_cents: number;
  created_at: string;
  updated_at: string;
};

export type ReportDays = 7 | 30 | 90;

export type CatalogReport = {
  days: number;
  orders_count: number;
  revenue_cents: number;
  last_ordered_at: string | null;
  attendant_frequency: { name: string; count: number }[];
};

export type MeOrganization = {
  id: string;
  roles: string[];
  current: boolean;
  organization: string;
};

type CurrentUser = {
  id: number;
  name: string;
  organizations: MeOrganization[];
};

export function useCurrentUser() {
  return useQuery<CurrentUser>({
    queryKey: ["me"],
    queryFn: () => apiFetch("/api/me"),
    staleTime: 5 * 60 * 1000,
  });
}

export function useSwitchOrganization() {
  return useMutation({
    mutationFn: (id: string) =>
      apiFetch("/api/me", {
        method: "PATCH",
        body: JSON.stringify({ op: "switch", id }),
      }),
    onSuccess: () => window.location.reload(),
  });
}

export function useIsAdmin(): boolean {
  const { data } = useCurrentUser();
  const currentOrg = data?.organizations?.find((o) => o.current);
  return currentOrg?.roles.some((r) => r === "admin" || r === "owner") ?? false;
}

export function useCatalogServices(q?: string) {
  return useQuery<CatalogService[]>({
    queryKey: ["catalog", "services", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/catalog/services?${params}`);
    },
  });
}

export function useCatalogService(id: number | string) {
  return useQuery<CatalogService>({
    queryKey: ["catalog", "services", id],
    queryFn: () => apiFetch(`/api/catalog/services/${id}`),
    enabled: Boolean(id),
  });
}

export function useCatalogServiceReport(id: number | string, days: ReportDays) {
  return useQuery<CatalogReport>({
    queryKey: ["catalog", "services", id, "report", days],
    queryFn: () => apiFetch(`/api/catalog/services/${id}/report?days=${days}`),
    enabled: Boolean(id),
  });
}

export function useCreateService() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/catalog/services", {
        method: "POST",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["catalog", "services"] }),
  });
}

export function useUpdateService(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/catalog/services/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["catalog", "services"] }),
  });
}

export function useDeleteService() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/catalog/services/${id}`, { method: "DELETE" }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["catalog", "services"] }),
  });
}

export function useCatalogProducts(q?: string) {
  return useQuery<CatalogProduct[]>({
    queryKey: ["catalog", "products", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/catalog/products?${params}`);
    },
  });
}

export function useCatalogProduct(id: number | string) {
  return useQuery<CatalogProduct>({
    queryKey: ["catalog", "products", id],
    queryFn: () => apiFetch(`/api/catalog/products/${id}`),
    enabled: Boolean(id),
  });
}

export function useCatalogProductReport(id: number | string, days: ReportDays) {
  return useQuery<CatalogReport>({
    queryKey: ["catalog", "products", id, "report", days],
    queryFn: () => apiFetch(`/api/catalog/products/${id}/report?days=${days}`),
    enabled: Boolean(id),
  });
}

export function useCreateProduct() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/catalog/products", {
        method: "POST",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["catalog", "products"] }),
  });
}

export function useUpdateProduct(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/catalog/products/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["catalog", "products"] }),
  });
}

export function useDeleteProduct() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/catalog/products/${id}`, { method: "DELETE" }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["catalog", "products"] }),
  });
}
