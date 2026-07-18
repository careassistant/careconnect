import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import dayjs from "dayjs";
import { AgendaRow, colorForProvider } from "../AgendaRow";

const booking = {
  event_id: "Qabc123",
  starts_at: "2026-07-18T14:00:00+08:00",
  ends_at: "2026-07-18T15:00:00+08:00",
  status: "tentative",
  customer_full_name: "Jane Doe",
  pro_full_name: "Alice Cruz",
  pro_code: "PABC1",
  service: "Haircut",
};

describe("AgendaRow", () => {
  it("shows the customer name and start time", () => {
    render(<AgendaRow booking={booking} />);
    expect(screen.getByText("Jane Doe")).toBeInTheDocument();
    expect(screen.getByText(dayjs(booking.starts_at).format("h:mm A"))).toBeInTheDocument();
  });

  it("does not show provider detail until expanded", () => {
    render(<AgendaRow booking={booking} />);
    expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
  });

  it("expands to show provider, service, and duration on click", async () => {
    const user = userEvent.setup();
    render(<AgendaRow booking={booking} />);
    await user.click(screen.getByRole("button"));
    expect(screen.getByText("Alice Cruz")).toBeInTheDocument();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.getByText(/60 min/)).toBeInTheDocument();
    expect(screen.getByText(/Qabc123/)).toBeInTheDocument();
  });

  it("collapses again on a second click", async () => {
    const user = userEvent.setup();
    render(<AgendaRow booking={booking} />);
    const button = screen.getByRole("button");
    await user.click(button);
    await user.click(button);
    expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
  });
});

describe("colorForProvider", () => {
  it("returns a stable color for the same provider code", () => {
    expect(colorForProvider("PABC1")).toBe(colorForProvider("PABC1"));
  });

  it("returns a fallback color when no provider code is given", () => {
    expect(colorForProvider(null)).toBe("#a1a1aa");
  });
});
