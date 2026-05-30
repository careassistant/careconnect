import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type ProviderProfile = {
  id: number;
  code: string;
  name: string;
  status: "active" | "inactive" | null;
  locale?: string;
  timezone?: string;
  commission_modifier?: number;
  email?: string | null;
  phone?: string | null;
  address?: string | null;
};

export function useProviderList(q?: string) {
  return useQuery<ProviderProfile[]>({
    queryKey: ["staff", "list", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/providers?${params}`);
    },
  });
}

export function useProviderProfile(id: number | string) {
  return useQuery<ProviderProfile>({
    queryKey: ["staff", id],
    queryFn: () => apiFetch(`/api/providers/${id}`),
    enabled: Boolean(id),
  });
}

export function useCreateProvider() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/providers", { method: "POST", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}

export function useUpdateProvider(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/providers/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}

export function useDeleteProvider() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/providers/${id}`, { method: "DELETE" }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}
