import dayjs from "dayjs";
import type { CustomerBooking } from "./useCustomerBookings";

type Props = {
  bookings: CustomerBooking[] | undefined;
  isLoading: boolean;
};

export function CustomerBookingsList({ bookings, isLoading }: Props) {
  if (isLoading) {
    return <p className="text-sm text-zinc-500 py-4">Loading…</p>;
  }

  if (!bookings || bookings.length === 0) {
    return <p className="text-sm text-zinc-500 py-4">No upcoming bookings.</p>;
  }

  return (
    <ul className="space-y-2">
      {bookings.map((booking) => (
        <li key={booking.id} className="text-sm">
          <span className="font-medium">
            {dayjs(booking.starts_at).format("MMM D, h:mm A")}
          </span>
          {booking.provider_name && <span> — {booking.provider_name}</span>}
        </li>
      ))}
    </ul>
  );
}
