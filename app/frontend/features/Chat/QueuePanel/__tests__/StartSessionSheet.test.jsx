import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { StartSessionSheet } from "../StartSessionSheet";

const SERVICES = [
  { id: "SVC-1", name: "Haircut", price: { cents: 15000, currency_iso: "PHP" } },
  { id: "SVC-2", name: "Massage", price: { cents: 50000, currency_iso: "PHP" } },
];

const PROVIDERS = [
  { id: "P-001", code: "PRO-1", name: "Dr. Santos", availability: "available" },
  { id: "P-002", code: "PRO-2", name: "Dr. Cruz", availability: "available" },
];

const BOOKING_WITH_PRO = {
  queue_id: "Q-1",
  customer_full_name: "Ana",
  customer_code: "C-001",
  pro_code: "PRO-1",
};

const BOOKING_UNASSIGNED = {
  queue_id: "Q-2",
  customer_full_name: "Ben",
  customer_code: "C-002",
  pro_code: null,
};

function renderSheet(props = {}) {
  const defaults = {
    booking: BOOKING_WITH_PRO,
    services: SERVICES,
    providers: PROVIDERS,
    onTransfer: jest.fn(),
    onConfirm: jest.fn(),
    onDismiss: jest.fn(),
  };
  const merged = { ...defaults, ...props };
  return { ...render(<StartSessionSheet {...merged} />), props: merged };
}

describe("StartSessionSheet — assigned provider", () => {
  it("shows the customer name and available services", () => {
    renderSheet();
    expect(screen.getByText("Ana")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /haircut/i })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /massage/i })).toBeInTheDocument();
  });

  it("disables Start until at least one service is selected", () => {
    renderSheet();
    expect(screen.getByRole("button", { name: /^start$/i })).toBeDisabled();
  });

  it("enables Start once a service is selected", async () => {
    const user = userEvent.setup();
    renderSheet();
    await user.click(screen.getByRole("button", { name: /haircut/i }));
    expect(screen.getByRole("button", { name: /^start$/i })).toBeEnabled();
  });

  it("confirms with selected service codes and the booking's provider code", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet();
    await user.click(screen.getByRole("button", { name: /haircut/i }));
    await user.click(screen.getByRole("button", { name: /massage/i }));
    await user.click(screen.getByRole("button", { name: /^start$/i }));
    expect(props.onConfirm).toHaveBeenCalledWith(["SVC-1", "SVC-2"], "PRO-1");
  });

  it("deselects a service when tapped again", async () => {
    const user = userEvent.setup();
    renderSheet();
    await user.click(screen.getByRole("button", { name: /haircut/i }));
    await user.click(screen.getByRole("button", { name: /haircut/i }));
    expect(screen.getByRole("button", { name: /^start$/i })).toBeDisabled();
  });

  it("dismisses when Cancel is pressed", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet();
    await user.click(screen.getByRole("button", { name: /^cancel$/i }));
    expect(props.onDismiss).toHaveBeenCalled();
  });
});

describe("StartSessionSheet — unassigned booking", () => {
  it("shows the provider list first", () => {
    renderSheet({ booking: BOOKING_UNASSIGNED });
    expect(screen.getByText("Ben")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /dr\. santos/i })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /dr\. cruz/i })).toBeInTheDocument();
  });

  it("does not show the service list on the first step", () => {
    renderSheet({ booking: BOOKING_UNASSIGNED });
    expect(screen.queryByRole("button", { name: /haircut/i })).not.toBeInTheDocument();
  });

  it("calls onTransfer with provider id and advances to services when a provider is selected", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet({ booking: BOOKING_UNASSIGNED });
    await user.click(screen.getByRole("button", { name: /dr\. santos/i }));
    expect(props.onTransfer).toHaveBeenCalledWith("P-001");
    expect(screen.getByRole("button", { name: /haircut/i })).toBeInTheDocument();
  });

  it("can navigate back to the provider list from the services step", async () => {
    const user = userEvent.setup();
    renderSheet({ booking: BOOKING_UNASSIGNED });
    await user.click(screen.getByRole("button", { name: /dr\. santos/i }));
    await user.click(screen.getByRole("button", { name: /← back/i }));
    expect(screen.getByRole("button", { name: /dr\. santos/i })).toBeInTheDocument();
  });

  it("confirms with selected services and the chosen provider code", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet({ booking: BOOKING_UNASSIGNED });
    await user.click(screen.getByRole("button", { name: /dr\. santos/i }));
    await user.click(screen.getByRole("button", { name: /haircut/i }));
    await user.click(screen.getByRole("button", { name: /^start$/i }));
    expect(props.onConfirm).toHaveBeenCalledWith(["SVC-1"], "PRO-1");
  });

  it("dismisses when Cancel is pressed on the provider step", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet({ booking: BOOKING_UNASSIGNED });
    await user.click(screen.getByRole("button", { name: /^cancel$/i }));
    expect(props.onDismiss).toHaveBeenCalled();
  });
});

describe("StartSessionSheet — transfer-only mode (canStart=false)", () => {
  it("shows 'Transfer' as the eyebrow title", () => {
    renderSheet({ booking: BOOKING_UNASSIGNED, canStart: false });
    expect(screen.getByText("Transfer")).toBeInTheDocument();
  });

  it("shows the transfer subtitle text", () => {
    renderSheet({ booking: BOOKING_UNASSIGNED, canStart: false });
    expect(screen.getByText(/transfer to a different provider/i)).toBeInTheDocument();
  });

  it("calls onTransfer with provider id and dismisses (no services step) when a provider is selected", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet({ booking: BOOKING_UNASSIGNED, canStart: false });
    await user.click(screen.getByRole("button", { name: /dr\. santos/i }));
    expect(props.onTransfer).toHaveBeenCalledWith("P-001");
    expect(props.onDismiss).toHaveBeenCalled();
    expect(screen.queryByRole("button", { name: /haircut/i })).not.toBeInTheDocument();
  });
});

describe("StartSessionSheet — provider availability filter", () => {
  it("only shows providers with availability=available", () => {
    const providers = [
      { code: "PRO-1", name: "Dr. Santos", availability: "available" },
      { code: "PRO-3", name: "Dr. Unavailable", availability: "busy" },
    ];
    renderSheet({ booking: BOOKING_UNASSIGNED, providers });
    expect(screen.getByRole("button", { name: /dr\. santos/i })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /dr\. unavailable/i })).not.toBeInTheDocument();
  });

  it("shows empty state when no providers are available", () => {
    const providers = [{ code: "PRO-3", name: "Dr. Busy", availability: "busy" }];
    renderSheet({ booking: BOOKING_UNASSIGNED, providers });
    expect(screen.getByText(/no providers available/i)).toBeInTheDocument();
  });
});
