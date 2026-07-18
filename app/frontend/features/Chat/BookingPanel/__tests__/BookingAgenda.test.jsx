import { render, screen } from "@testing-library/react";
import { List } from "immutable";
import { BookingAgenda } from "../BookingAgenda";

function booking(overrides = {}) {
  return {
    event_id: "Q1",
    starts_at: "2026-07-18T14:00:00+08:00",
    ends_at: "2026-07-18T15:00:00+08:00",
    status: "tentative",
    customer_full_name: "Jane Doe",
    pro_full_name: "Alice Cruz",
    pro_code: "PABC1",
    service: "Haircut",
    ...overrides,
  };
}

const currentDate = new Date("2026-07-18T00:00:00");

describe("BookingAgenda", () => {
  it("shows a day header and the booking under it", () => {
    render(<BookingAgenda bookings={new List([booking()])} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText("Sat, Jul 18")).toBeInTheDocument();
    expect(screen.getByText("Jane Doe")).toBeInTheDocument();
  });

  it("excludes a plain upcoming booking with no checkin_at", () => {
    const bookings = new List([
      booking({ event_id: "Q2", status: "upcoming", customer_full_name: "Walk In" }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.queryByText("Walk In")).not.toBeInTheDocument();
  });

  it("includes an upcoming booking that has been checked in", () => {
    const bookings = new List([
      booking({
        event_id: "Q3",
        status: "upcoming",
        checkin_at: "2026-07-18T09:05:00+08:00",
        customer_full_name: "Checked In",
      }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText("Checked In")).toBeInTheDocument();
  });

  it("excludes a booking outside the visible range", () => {
    const bookings = new List([
      booking({ event_id: "Q4", starts_at: "2026-08-01T10:00:00+08:00", customer_full_name: "Later" }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.queryByText("Later")).not.toBeInTheDocument();
  });

  it("shows an empty state when nothing is in range", () => {
    render(<BookingAgenda bookings={new List([])} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText(/no bookings scheduled/i)).toBeInTheDocument();
  });

  it("groups bookings on different days under separate headers", () => {
    const bookings = new List([
      booking({ event_id: "Q5", starts_at: "2026-07-18T10:00:00+08:00", customer_full_name: "Day One" }),
      booking({ event_id: "Q6", starts_at: "2026-07-20T10:00:00+08:00", customer_full_name: "Day Three" }),
    ]);
    render(<BookingAgenda bookings={bookings} viewMode="week" currentDate={currentDate} />);
    expect(screen.getByText("Sat, Jul 18")).toBeInTheDocument();
    expect(screen.getByText("Mon, Jul 20")).toBeInTheDocument();
  });
});
