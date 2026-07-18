import { useEffect } from "react";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { List } from "immutable";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { BookingPanel } from "../index";

function Seeder({ bookings, children }) {
  const { setBookings } = useCareApp();
  useEffect(() => {
    if (bookings) setBookings(bookings);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderPanel({ bookings } = {}) {
  return render(
    <CareAppProvider>
      <Seeder bookings={bookings}>
        <BookingPanel />
      </Seeder>
    </CareAppProvider>,
  );
}

describe("BookingPanel", () => {
  it("shows the panel title", () => {
    renderPanel();
    expect(screen.getByText("Bookings")).toBeInTheDocument();
  });

  it("defaults to week view", () => {
    renderPanel();
    expect(screen.getByRole("tab", { name: "week" })).toHaveAttribute(
      "aria-selected",
      "true",
    );
  });

  it("switches to day view when the Day tab is clicked", async () => {
    const user = userEvent.setup();
    renderPanel();
    await user.click(screen.getByRole("tab", { name: "day" }));
    expect(screen.getByRole("tab", { name: "day" })).toHaveAttribute(
      "aria-selected",
      "true",
    );
    expect(screen.getByRole("tab", { name: "week" })).toHaveAttribute(
      "aria-selected",
      "false",
    );
  });

  it("shows a booking within the default week range", () => {
    const bookings = new List([
      {
        event_id: "Q1",
        starts_at: new Date().toISOString(),
        ends_at: new Date(Date.now() + 3600000).toISOString(),
        status: "tentative",
        customer_full_name: "Jane Doe",
        pro_code: "PABC1",
        pro_full_name: "Alice Cruz",
        service: "Haircut",
      },
    ]);
    renderPanel({ bookings });
    expect(screen.getByText("Jane Doe")).toBeInTheDocument();
  });

  it("moves the range forward when Next is clicked", async () => {
    const user = userEvent.setup();
    renderPanel();
    const before = screen.getByLabelText("Current range").textContent;
    await user.click(screen.getByRole("button", { name: /next/i }));
    const after = screen.getByLabelText("Current range").textContent;
    expect(after).not.toBe(before);
  });
});
