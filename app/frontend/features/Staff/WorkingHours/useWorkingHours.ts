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

export function useWorkingHours(staffId: number | string) {
  return useQuery<WorkingHour[]>({
    queryKey: ["staff", staffId, "working-hours"],
    queryFn: () => apiFetch(`/api/staff/${staffId}/working_hours`),
  });
}

export function useCreateWorkingHour(staffId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (data: Record<string, unknown>) =>
      apiFetch(`/api/staff/${staffId}/working_hours`, {
        method: "POST",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", staffId, "working-hours"] }),
  });
}

export function useUpdateWorkingHour(staffId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: ({ id, ...data }: { id: number } & Record<string, unknown>) =>
      apiFetch(`/api/staff/${staffId}/working_hours/${id}`, {
        method: "PATCH",
        body: JSON.stringify(data),
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", staffId, "working-hours"] }),
  });
}

export function useDeleteWorkingHour(staffId: number | string) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (id: number) =>
      apiFetch(`/api/staff/${staffId}/working_hours/${id}`, {
        method: "DELETE",
      }),
    onSuccess: () =>
      qc.invalidateQueries({ queryKey: ["staff", staffId, "working-hours"] }),
  });
}
