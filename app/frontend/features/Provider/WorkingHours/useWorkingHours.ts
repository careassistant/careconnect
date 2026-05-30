import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type WorkingHour = {
  id: number;
  wday: number;
  opening: number;
  closing: number;
  slots: number;
  timezone: string;
};

export function useWorkingHours(providerId: number | string) {
  return useQuery<WorkingHour[]>({
    queryKey: ["staff", providerId, "working-hours"],
    queryFn: () => apiFetch(`/api/providers/${providerId}/working_hours`),
  });
}

export function useCreateWorkingHour(providerId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/providers/${providerId}/working_hours`, {
        method: "POST",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", providerId, "working-hours"] }),
  });
}

export function useUpdateWorkingHour(providerId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...data }: { id: number } & Record<string, unknown>) =>
      apiFetch(`/api/providers/${providerId}/working_hours/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", providerId, "working-hours"] }),
  });
}

export function useDeleteWorkingHour(providerId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number) =>
      apiFetch(`/api/providers/${providerId}/working_hours/${id}`, {
        method: "DELETE",
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", providerId, "working-hours"] }),
  });
}
