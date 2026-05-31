import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CheckinModal } from "../CheckinModal";

function renderModal(props = {}) {
  const defaults = { open: true, currency: "PHP", onCheckin: jest.fn() };
  return render(<CheckinModal {...defaults} {...props} />);
}

describe("CheckinModal", () => {
  beforeEach(() => jest.clearAllMocks());

  it("renders a dialog with the start-your-day heading", () => {
    renderModal();
    expect(screen.getByRole("dialog")).toBeInTheDocument();
    expect(screen.getByText(/start your day/i)).toBeInTheDocument();
  });

  it("calls onCheckin with the opening float converted to cents", async () => {
    const onCheckin = jest.fn();
    const user = userEvent.setup();
    renderModal({ onCheckin });
    await user.type(screen.getByLabelText(/opening cash/i), "2000");
    await user.click(screen.getByRole("button", { name: /check in/i }));
    expect(onCheckin).toHaveBeenCalledWith(200000);
  });

  it("disables Check In when the float is empty", () => {
    renderModal();
    expect(screen.getByRole("button", { name: /check in/i })).toBeDisabled();
  });

  it("disables Check In for a negative float", async () => {
    const user = userEvent.setup();
    renderModal();
    await user.type(screen.getByLabelText(/opening cash/i), "-50");
    expect(screen.getByRole("button", { name: /check in/i })).toBeDisabled();
  });
});
