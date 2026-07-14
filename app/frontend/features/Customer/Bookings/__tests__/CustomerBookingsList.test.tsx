import { render, screen } from "@testing-library/react";
import { CustomerBookingsList } from "../CustomerBookingsList";

describe("CustomerBookingsList", () => {
  it("shows an empty state with no bookings", () => {
    render(<CustomerBookingsList bookings={[]} isLoading={false} />);
    expect(screen.getByText(/no upcoming bookings/i)).toBeInTheDocument();
  });

  it("lists each booking with its provider name", () => {
    render(
      <CustomerBookingsList
        bookings={[
          {
            id: "Q-1",
            title: "Appointment",
            starts_at: "2026-08-01T14:00:00Z",
            ends_at: null,
            provider_name: "Dr. Santos",
            status: "tentative",
          },
        ]}
        isLoading={false}
      />,
    );
    expect(screen.getByText(/Dr. Santos/)).toBeInTheDocument();
  });
});
