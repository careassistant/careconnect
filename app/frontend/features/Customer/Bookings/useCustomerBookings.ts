import { useQuery } from "@tanstack/react-query";
import { apiFetch } from "@/lib/apiFetch";

export type CustomerBooking = {
  id: string;
  title: string;
  starts_at: string;
  ends_at: string | null;
  provider_name: string | null;
  status: string;
};

export function useCustomerBookings(id: string) {
  return useQuery<CustomerBooking[]>({
    queryKey: ["customers", id, "bookings"],
    queryFn: () => apiFetch(`/api/customers/${id}/bookings`),
    enabled: Boolean(id),
  });
}
