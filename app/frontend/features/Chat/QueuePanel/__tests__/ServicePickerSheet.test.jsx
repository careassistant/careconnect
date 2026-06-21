import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { ServicePickerSheet } from "../ServicePickerSheet";

const SERVICES = [
  {
    id: "SVC-1",
    name: "Haircut",
    price: { cents: 15000, currency_iso: "PHP" },
  },
  {
    id: "SVC-2",
    name: "Massage",
    price: { cents: 50000, currency_iso: "PHP" },
  },
];

function renderSheet(props = {}) {
  const defaults = {
    services: SERVICES,
    customerName: "Ana",
    onConfirm: jest.fn(),
    onDismiss: jest.fn(),
  };
  const merged = { ...defaults, ...props };
  return { ...render(<ServicePickerSheet {...merged} />), props: merged };
}

describe("ServicePickerSheet", () => {
  it("shows the customer name and the available services", () => {
    renderSheet();
    expect(screen.getByText("Ana")).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /haircut/i }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: /massage/i }),
    ).toBeInTheDocument();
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

  it("confirms with the selected service codes", async () => {
    const user = userEvent.setup();
    const { props } = renderSheet();

    await user.click(screen.getByRole("button", { name: /haircut/i }));
    await user.click(screen.getByRole("button", { name: /massage/i }));
    await user.click(screen.getByRole("button", { name: /^start$/i }));

    expect(props.onConfirm).toHaveBeenCalledWith(["SVC-1", "SVC-2"]);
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
