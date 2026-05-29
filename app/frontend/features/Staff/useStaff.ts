import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";

function csrfToken(): string {
  return (
    document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')
      ?.content ?? ""
  );
}

async function apiFetch(url: string, options: RequestInit = {}) {
  const res = await fetch(url, {
    ...options,
    headers: {
      Accept: "application/json",
      "Content-Type": "application/json",
      "X-CSRF-Token": csrfToken(),
      ...options.headers,
    },
    credentials: "same-origin",
  });
  if (!res.ok) {
    const body = await res.json().catch(() => ({}));
    throw Object.assign(new Error(`${res.status}`), { body });
  }
  return res.status === 204 ? null : res.json();
}

export type StaffMember = {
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

export function useStaffList(q?: string) {
  return useQuery<StaffMember[]>({
    queryKey: ["staff", "list", q],
    queryFn: () => {
      const params = new URLSearchParams();
      if (q) params.set("q", q);
      return apiFetch(`/api/staff?${params}`);
    },
  });
}

export function useStaffMember(id: number | string) {
  return useQuery<StaffMember>({
    queryKey: ["staff", id],
    queryFn: () => apiFetch(`/api/staff/${id}`),
    enabled: Boolean(id),
  });
}

export function useCreateStaff() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch("/api/staff", { method: "POST", body: JSON.stringify(data) }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}

export function useUpdateStaff(id: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/staff/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}

export function useDeleteStaff() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number | string) =>
      apiFetch(`/api/staff/${id}`, { method: "DELETE" }),
    onSuccess: () => qc.invalidateQueries({ queryKey: ["staff"] }),
  });
}
