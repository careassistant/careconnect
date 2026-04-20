import { render, screen } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { QueuePanel } from "../index";

function ContextSeeder({ customers, children }) {
  const { setCustomers } = useCareApp();
  useEffect(() => {
    if (customers) setCustomers(customers);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderPanel(customers) {
  return render(
    <CareAppProvider>
      <ContextSeeder customers={customers}>
        <QueuePanel />
      </ContextSeeder>
    </CareAppProvider>,
  );
}

function customerWith(bookings) {
  return { id: Math.random(), name: "c", bookings };
}

describe("QueuePanel", () => {
  it("shows 'Queue' title in the header", () => {
    renderPanel();
    expect(screen.getByText("Queue")).toBeInTheDocument();
  });

  it("shows empty state when no customers have upcoming/in-session bookings", () => {
    renderPanel(new List([]));
    expect(screen.getByText(/no one in queue/i)).toBeInTheDocument();
  });

  it("renders bookings from customers with matching queue_status", () => {
    const customers = new List([
      customerWith([
        {
          queue_id: "Q-1",
          queue_status: "Upcoming",
          customer_full_name: "Ana",
          customer_code: "CM1",
          pro_full_name: "",
          waiting_since: "2026-04-05T12:25:00+08:00",
          in_session_since: "",
          service: "Haircut",
          position: 1,
        },
      ]),
    ]);
    renderPanel(customers);
    expect(screen.getByText("Ana")).toBeInTheDocument();
  });

  it("does not render a close button in the header", () => {
    renderPanel();
    expect(
      screen.queryByRole("button", { name: /close/i }),
    ).not.toBeInTheDocument();
  });
});
